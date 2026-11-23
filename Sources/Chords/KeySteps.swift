//
//  KeySteps.swift
//  SolaPraise
//
//  Where a song steps up a key — the last chorus a semitone or a tone
//  higher — heard from the recording itself, so the chords after the
//  step are judged in the new key (BeatChords.decode(keys:)).
//
//  WHY: worship songs step up all the time, and a song judged in the key
//  it started in reads the stepped-up part wrong: in G, the F#m of A
//  reads as Dmaj7/F#. Music Understanding's KeyResult would say where the
//  key changes, but it gave one key for the whole song on both step-ups
//  made from bench recordings (2026-11-22). Heard here, those songs'
//  chords after the step match the original's, raised, 92% and 80% of
//  the time — as much as when told where the step is — against 71% and
//  25% judged in one key.
//
//  HOW: a key is heard by the notes it leans on. A bar in G sounds G, D,
//  B more than the rest; the same bar a tone up sounds A, E, C#. So each
//  bar is weighed against every key (the Krumhansl–Kessler profile
//  KeyEstimator uses), and a step is called where, from some bar line
//  on, a key a step higher fits clearly better for long enough — a
//  stretch of at least eight bars that sounds like that key more than
//  any other, not a passing secondary dominant. Only steps up of a
//  semitone, a tone or a minor third are looked for: those are what a
//  song does for its last chorus, and anything else is the song's own
//  harmony more often than a key change. The song is split where the
//  step is clearest and each side looked at again, so a song that steps
//  up twice is heard twice. Pure functions over beats;
//  Tools/check-key-steps.swift drives it without audio, and
//  SolaPraise-testdata/work/stepup measures it on recordings.
//

import Foundation

enum KeySteps {

    struct Tuning {
        /// Steps looked for, in semitones up. A minor third is rare, but
        /// not looking for it is worse than finding it: a song a minor
        /// third up sounds a semitone above the old key, and was called
        /// that step, the wrong key, until it was looked for.
        var steps: [Int] = [1, 2, 3]
        /// Bars a key has to hold on each side of a step.
        var minBars = 8
        /// How much more a stretch, on average per bar, has to sound like
        /// the new key than the old one, by the size of the step: a
        /// semitone up changes five of the scale's seven notes, a tone two
        /// and a minor third three, so a real step leads by that much less.
        /// Set below the least a made step led by on the bench recordings
        /// (2026-11-23: 0.127, 0.073, 0.093 — 216 steps made from six songs)
        /// and above a four-bar tag a tone up at the very end (0.041).
        var margins: [Int: Double] = [1: 0.1, 2: 0.06, 3: 0.075]
        func margin(_ semitones: Int) -> Double { margins[semitones] ?? .infinity }
        /// Steps in one recording at most.
        var maxSteps = 2
        /// How much each degree counts toward a major key: Krumhansl and
        /// Kessler's profile, the one KeyEstimator reads the key by,
        /// scaled to 0…1. Weighing the tonic and fifth over the rest of
        /// the scale is what tells a tone apart: by the scale alone, a
        /// recording in A whose singers lean on C natural sat as near G as
        /// A (2026-11-23, river).
        var profile: [Double] = {
            let kk = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
            let lo = kk.min()!, hi = kk.max()!
            return kk.map { ($0 - lo) / (hi - lo) }
        }()
    }

    /// A step found, for the bench to read.
    struct Step {
        /// First bar in the new key.
        let bar: Int
        /// Semitones up.
        let semitones: Int
        /// The tonic (as a major scale) before and after.
        let from: Int
        let to: Int
        /// The new key's lead over the old, summed over the bars it
        /// changes, and its mean per bar that sounds.
        let gain: Double
        let mean: Double
    }

    /// The keys of a song heard as `key`, each from where it starts —
    /// `key` alone from 0 when no step is heard.
    static func keys(beats: [BeatChords.Beat],
                     key: (root: Int, isMajor: Bool),
                     tuning: Tuning = Tuning()) -> [BeatChords.KeyFrom] {
        let bars = self.bars(beats)
        // A minor key is heard as its relative major's scale, and keeps
        // its mode across a step.
        let offset = key.isMajor ? 0 : 3
        var out: [BeatChords.KeyFrom] = []
        for part in split(bars: bars, key: key, tuning: tuning).parts {
            let root = (part.tonic - offset + 12) % 12
            if let last = out.last, last.root == root { continue }
            out.append(BeatChords.KeyFrom(time: out.isEmpty ? 0 : bars[part.lo].time,
                                          root: root, isMajor: key.isMajor))
        }
        return out.isEmpty ? [BeatChords.KeyFrom(time: 0, root: key.root, isMajor: key.isMajor)] : out
    }

    /// One bar of sound: where it starts, and its chroma as shares of the
    /// bar (all zero when silent).
    struct Bar {
        let time: TimeInterval
        let share: [Double]
    }

    /// Beats summed into bars at each downbeat (position 0); beats before
    /// the first downbeat are a bar of their own.
    static func bars(_ beats: [BeatChords.Beat]) -> [Bar] {
        var out: [Bar] = []
        var sum = [Double](repeating: 0, count: 12)
        var start: TimeInterval?
        func close() {
            guard let s = start else { return }
            let total = sum.reduce(0, +)
            out.append(Bar(time: s, share: total > 1e-12 ? sum.map { $0 / total } : sum))
            sum = [Double](repeating: 0, count: 12)
            start = nil
        }
        for beat in beats {
            if beat.position == 0 { close() }
            if start == nil { start = beat.time }
            for i in 0 ..< 12 { sum[i] += Double(max(0, beat.chroma[i])) }
        }
        close()
        return out
    }

    /// How much a bar sounds like the major key on `tonic`: its shares
    /// weighed by the profile, degree by degree.
    static func fit(_ share: [Double], tonic: Int, profile: [Double]) -> Double {
        var total = 0.0
        for degree in 0 ..< 12 { total += share[(tonic + degree) % 12] * profile[degree] }
        return total
    }

    /// The song split where a step is clearest, then each side again, in
    /// turn, until none is clear or `maxSteps` are: the stretches in
    /// order, each with its tonic (as a major scale), and the steps taken.
    static func split(bars: [Bar],
                      key: (root: Int, isMajor: Bool),
                      tuning: Tuning = Tuning()) -> (parts: [(lo: Int, tonic: Int)], steps: [Step]) {
        let n = bars.count
        guard n > 0 else { return ([], []) }
        let fit = Fit(bars, profile: tuning.profile)
        var steps: [Step] = []
        var parts: [(lo: Int, hi: Int, tonic: Int)] = [(0, n, tonic(of: key))]
        while steps.count < tuning.maxSteps {
            var chosen: (step: Step, part: Int)?
            for (p, part) in parts.enumerated() {
                let left = p > 0 ? parts[p - 1].tonic : nil
                let right = p + 1 < parts.count ? parts[p + 1].tonic : nil
                guard let step = fit.clearest(in: part, between: left, and: right, tuning: tuning),
                      step.mean >= tuning.margin(step.semitones),
                      step.gain > (chosen?.step.gain ?? 0) else { continue }
                chosen = (step, p)
            }
            guard let (step, p) = chosen else { break }
            steps.append(step)
            let part = parts[p]
            parts.replaceSubrange(p ... p, with: [(part.lo, step.bar, step.from), (step.bar, part.hi, step.to)])
        }
        return (parts.map { ($0.lo, $0.tonic) }, steps)
    }

    /// The tonic of the major scale a key is heard as.
    static func tonic(of key: (root: Int, isMajor: Bool)) -> Int {
        (key.root + (key.isMajor ? 0 : 3)) % 12
    }

    /// Running sums per tonic, so how much any stretch sounds like any
    /// key is two lookups: `sums[t][i]` is bars 0..<i fitted to the key
    /// on t.
    struct Fit {
        let sums: [[Double]]
        let sounding: [Int]

        init(_ bars: [Bar], profile: [Double]) {
            let n = bars.count
            var fit = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: 12)
            var sounding = [Int](repeating: 0, count: n + 1)
            for i in 0 ..< n {
                let heard = bars[i].share.contains { $0 > 0 }
                sounding[i + 1] = sounding[i] + (heard ? 1 : 0)
                for t in 0 ..< 12 { fit[t][i + 1] = fit[t][i] + KeySteps.fit(bars[i].share, tonic: t, profile: profile) }
            }
            sums = fit
            self.sounding = sounding
        }

        /// How much more bars a..<b sound like the key on `new` than the
        /// one on `old`: in all, and per bar that sounds.
        func lead(_ new: Int, over old: Int, _ a: Int, _ b: Int) -> (gain: Double, mean: Double) {
            let gain = (sums[new][b] - sums[new][a]) - (sums[old][b] - sums[old][a])
            let heard = sounding[b] - sounding[a]
            return (gain, heard > 0 ? gain / Double(heard) : 0)
        }

        /// The tonic bars a..<b sound most like, of all twelve.
        func likeliest(_ a: Int, _ b: Int) -> Int {
            var best = 0
            for t in 1 ..< 12 where sums[t][b] - sums[t][a] > sums[best][b] - sums[best][a] { best = t }
            return best
        }

        /// The clearest step in bars lo..<hi heard in `tonic`: either up
        /// from it (the bars after the step a step higher) or up into it
        /// (the bars before a step lower), whichever the bars lean to more
        /// — whatever its margin, so the bench can see how near a song
        /// came. The new key has to be the one its bars sound most like of
        /// all twelve — or, where the song steps up again, a step below it
        /// — not only more like it than the old: a song that steps down a
        /// semitone sounds more like a semitone up than like the key it
        /// left, a tone nearer, and is no step up. And it has to leave the
        /// stretches either side a step up or the same, never down.
        func clearest(in part: (lo: Int, hi: Int, tonic: Int),
                      between left: Int? = nil, and right: Int? = nil,
                      tuning: Tuning) -> Step? {
            let (lo, hi, tonic) = part
            guard hi - lo >= 2 * tuning.minBars else { return nil }
            func up(_ from: Int?, _ to: Int) -> Bool {
                guard let from else { return true }
                let s = (to - from + 12) % 12
                return s == 0 || tuning.steps.contains(s)
            }
            var best: Step?
            for s in tuning.steps {
                let raised = (tonic + s) % 12, lowered = (tonic - s + 12) % 12
                for b in (lo + tuning.minBars) ... (hi - tuning.minBars) {
                    let after = lead(raised, over: tonic, b, hi)
                    if after.gain > (best?.gain ?? -.infinity), up(raised, right ?? raised),
                       up(raised, likeliest(b, hi)) {
                        best = Step(bar: b, semitones: s, from: tonic, to: raised, gain: after.gain, mean: after.mean)
                    }
                    let before = lead(lowered, over: tonic, lo, b)
                    if before.gain > (best?.gain ?? -.infinity), up(left, lowered),
                       up(likeliest(lo, b), lowered) {
                        best = Step(bar: b, semitones: s, from: lowered, to: tonic, gain: before.gain, mean: before.mean)
                    }
                }
            }
            return best
        }
    }
}
