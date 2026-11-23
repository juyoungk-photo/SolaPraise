//
//  BeatChords.swift
//  SolaPraise
//
//  The chords of a recording decided a beat at a time, the way a chart
//  is written: a chord holds until the music changes, changes land on a
//  bar line or the middle of a bar, and a song in A mostly plays A's
//  chords.
//
//  WHY: the first file analysis gave each bar the one chord that best
//  matched its whole chroma. On real recordings (Tools/bench-chord-audio)
//  that lost three things a chart has:
//
//    - two chords to a bar (A → E/G#) became one blend, often a third
//      chord that is in neither;
//    - the bass was never asked, so not one slash chord was saved;
//    - the richest template won — a sung melody over A reads as Amaj9 —
//      so a chart of triads came out in ninths.
//
//  So: chroma and bass are summed per beat, each beat scores every chord
//  (template fit × how common the quality is × whether it belongs to the
//  key), and a Viterbi pass over the beats pays for every change — less
//  on beat one and three, more between them. Pure functions over arrays;
//  Tools/check-beat-chords.swift drives it without audio.
//

import Foundation

enum BeatChords {

    /// One beat of evidence.
    struct Beat {
        let time: TimeInterval
        /// Summed chroma over the beat, any scale.
        let chroma: [Float]
        /// Summed bass strength per pitch class over the beat, any scale.
        let bass: [Float]
        /// 0 for the downbeat, 1…beatsPerBar-1 after it.
        let position: Int
    }

    /// A key and the time it starts: a song that steps up for its last
    /// chorus has two, and the chords after the step are the new key's.
    struct KeyFrom: Equatable {
        let time: TimeInterval
        let root: Int
        let isMajor: Bool
        var key: (root: Int, isMajor: Bool) { (root, isMajor) }
    }

    /// Chosen on six recorded songs against their charts (2026-11-03,
    /// Tools/bench-chord-audio.swift --tune): a change costs about 0.3 of
    /// template fit, a colour 0.12–0.24, an off-key chord 0.2.
    struct Tuning {
        /// How sharply the template fit is believed. Higher lets the
        /// observation outvote the change penalty sooner.
        var sharpness: Double = 8
        /// Cost of a change, by where in the bar it falls.
        var changeOnOne: Double = 2.4
        var changeOnThree: Double = 3.8
        var changeOffBeat: Double = 7.7
        /// Templates' prior, by how much colour a quality adds. A chart
        /// writes a triad unless the colour is the point.
        var tensionCost: [Int: Double] = [3: 0, 4: 0.12, 5: 0.24]
        /// Sus chords are colour too: an open voicing over a triad, or a
        /// melody on the ninth, reads as one before it reads as the triad.
        var susCost: Double = 0.16
        var rareQualityCost: Double = 0.14
        /// Key prior: off-key chords pay this, borrowed and secondary ones
        /// half of it.
        var offKeyCost: Double = 0.2
        /// Bass share of the beat's bass needed to call an inversion.
        var slashShare: Float = 0.45
    }

    /// Chords at beat times, a new entry only where the chord changes.
    static func decode(beats: [Beat],
                       space: [Chord],
                       key: (root: Int, isMajor: Bool)?,
                       tuning: Tuning = Tuning()) -> [SessionChord] {
        decode(beats: beats, space: space,
               keys: key.map { [KeyFrom(time: 0, root: $0.root, isMajor: $0.isMajor)] } ?? [],
               tuning: tuning)
    }

    /// The same, each beat judged against the key in force when it sounds;
    /// a beat before the first key takes the first.
    static func decode(beats: [Beat],
                       space: [Chord],
                       keys: [KeyFrom],
                       tuning: Tuning = Tuning()) -> [SessionChord] {
        guard !beats.isEmpty, !space.isEmpty else { return [] }
        let templates = space.map { template(for: $0) }
        let priors: [[Double]] = keys.isEmpty
            ? [space.map { priorCost(of: $0, key: nil, tuning: tuning) }]
            : keys.map { k in space.map { priorCost(of: $0, key: k.key, tuning: tuning) } }

        // Emission: log-likelihood up to a constant.
        var emissions: [[Double]] = []
        emissions.reserveCapacity(beats.count)
        var silent: [Bool] = []
        var k = 0
        for beat in beats {
            while k + 1 < keys.count, keys[k + 1].time <= beat.time { k += 1 }
            let prior = priors[k]
            let norm = sqrt(beat.chroma.reduce(0) { $0 + Double($1 * $1) })
            silent.append(norm <= 1e-9)
            emissions.append(templates.indices.map { j in
                guard norm > 1e-9 else { return 0 }
                var dot = 0.0
                for i in 0 ..< 12 { dot += Double(beat.chroma[i]) * templates[j][i] }
                return tuning.sharpness * (dot / norm - prior[j])
            })
        }

        // Viterbi. A change from i to j costs the same for every pair, so
        // the best "changed" predecessor is simply the best previous state:
        // O(T·N) rather than O(T·N²).
        let n = space.count
        var score = emissions[0]
        var back: [[Int32]] = [Array(repeating: -1, count: n)]
        for t in 1 ..< beats.count {
            let cost = changeCost(at: beats[t].position, tuning: tuning)
            var bestPrev = 0
            for i in 1 ..< n where score[i] > score[bestPrev] { bestPrev = i }
            let changed = score[bestPrev] - cost
            var next = [Double](repeating: 0, count: n)
            var from = [Int32](repeating: 0, count: n)
            for j in 0 ..< n {
                if score[j] >= changed {
                    next[j] = score[j] + emissions[t][j]; from[j] = Int32(j)
                } else {
                    next[j] = changed + emissions[t][j]; from[j] = Int32(bestPrev)
                }
            }
            score = next
            back.append(from)
        }
        var state = 0
        for j in 1 ..< n where score[j] > score[state] { state = j }
        var path = [Int](repeating: 0, count: beats.count)
        for t in stride(from: beats.count - 1, through: 0, by: -1) {
            path[t] = state
            if t > 0 { state = Int(back[t][state]) }
        }

        // Runs of one chord, the bass of the run asked once for the run.
        var out: [SessionChord] = []
        var start = 0
        while start < beats.count {
            var end = start
            while end + 1 < beats.count, path[end + 1] == path[start] { end += 1 }
            if !(start...end).allSatisfy({ silent[$0] }) {
                var chord = space[path[start]]
                chord.bass = inversion(of: chord, beats: beats[start...end], share: tuning.slashShare)
                if out.last?.asChord != chord {
                    out.append(SessionChord(chord: chord, timestamp: beats[start].time))
                }
            }
            start = end + 1
        }
        return out
    }

    // MARK: - Pieces

    static func template(for chord: Chord) -> [Double] {
        var v = [Double](repeating: 0, count: 12)
        for pc in chord.tones { v[pc] = 1 }
        let norm = sqrt(v.reduce(0, +))
        return v.map { $0 / norm }
    }

    static func changeCost(at position: Int, tuning: Tuning) -> Double {
        switch position {
        case 0: return tuning.changeOnOne
        case 2: return tuning.changeOnThree
        default: return tuning.changeOffBeat
        }
    }

    /// What a chord costs before any sound is heard: its colour, and
    /// whether the key has it.
    static func priorCost(of chord: Chord, key: (root: Int, isMajor: Bool)?, tuning: Tuning) -> Double {
        var cost = tuning.tensionCost[chord.quality.intervals.count] ?? 0.12
        if [.sus2, .sus4, .dominant7sus4].contains(chord.quality) { cost += tuning.susCost }
        if [.diminished, .augmented, .sixth, .minor6].contains(chord.quality) {
            cost += tuning.rareQualityCost
        }
        if let key {
            switch fit(of: chord, key: key) {
            case .diatonic: break
            case .borrowed: cost += tuning.offKeyCost / 2
            case .foreign: cost += tuning.offKeyCost
            }
        }
        return cost
    }

    enum KeyFit { case diatonic, borrowed, foreign }

    /// Where a chord stands in a key. Minor keys are read as their
    /// relative major, which is the same set of chords.
    static func fit(of chord: Chord, key: (root: Int, isMajor: Bool)) -> KeyFit {
        let tonic = key.isMajor ? key.root : (key.root + 3) % 12
        let degree = (chord.root - tonic + 12) % 12
        let minorish: Bool = {
            switch chord.quality {
            case .minor, .minor7, .minor9, .minor6, .diminished: return true
            default: return false
            }
        }()
        // Degrees whose triad is major in a major key, and minor.
        let majorDegrees: Set<Int> = [0, 5, 7]
        let minorDegrees: Set<Int> = [2, 4, 9]
        if chord.quality == .diminished { return degree == 11 ? .diatonic : .borrowed }
        if minorish && minorDegrees.contains(degree) { return .diatonic }
        if !minorish && majorDegrees.contains(degree) { return .diatonic }
        // Sus and power-ish chords on any scale degree read as diatonic.
        if [.sus2, .sus4, .dominant7sus4].contains(chord.quality),
           [0, 2, 4, 5, 7, 9].contains(degree) { return .diatonic }
        // Secondary dominants (II, III, VI, VII) and the borrowed iv, bVII,
        // bVI — the chords worship borrows all the time.
        if !minorish && [2, 4, 9, 11, 10, 8].contains(degree) { return .borrowed }
        if minorish && degree == 5 { return .borrowed }
        return .foreign
    }

    /// The bass under a run, when it is a tone of the chord other than its
    /// root and clearly the strongest low note.
    static func inversion(of chord: Chord, beats: ArraySlice<Beat>, share: Float) -> Int? {
        var total = [Float](repeating: 0, count: 12)
        for beat in beats { for i in 0 ..< 12 { total[i] += beat.bass[i] } }
        let sum = total.reduce(0, +)
        guard sum > 0, let best = total.indices.max(by: { total[$0] < total[$1] }) else { return nil }
        guard best != chord.root, chord.tones.contains(best), total[best] / sum >= share else { return nil }
        return best
    }
}
