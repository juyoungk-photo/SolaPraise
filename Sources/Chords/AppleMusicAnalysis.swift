//
//  AppleMusicAnalysis.swift
//  SolaPraise
//
//  Beats, bars and key from Apple's Music Understanding (iOS 27), handed
//  to the chord analysis in place of its own beat tracker and key guess.
//
//  WHY: the chords are decided a beat at a time (BeatChords), so the
//  beats and bar lines are what everything else stands on — and they are
//  this app's weakest part: BeatTracker assumes 4/4 at one steady tempo,
//  and on real recordings it was sure of itself on two songs in six
//  (Tools/bench-chord-audio.swift). Music Understanding is Apple's own
//  analysis (Final Cut Pro uses it); it gives beats, bars that follow the
//  music, BPM and key, and nothing about chords. So: Apple's rhythm and
//  key, this app's chords.
//
//  Only built with an SDK that has the framework (Xcode 27), and only
//  asked on iOS 27; anything older, or a failure, falls back to the app's
//  own tracker.
//

#if canImport(MusicUnderstanding)
import AVFoundation
import CoreMedia
import MusicUnderstanding

@available(iOS 27.0, macOS 27.0, *)
enum AppleMusicAnalysis {

    /// Rhythm and key for `url`, as ChordFileAnalysis takes them — and,
    /// only when asked, where its parts are and when someone sings: the
    /// 진행 is suggested from a button, never as a side of analysing a
    /// file (user, 2026-11-03).
    static func given(for url: URL, sections: Bool = false) async throws -> ChordFileAnalysis.Given {
        let session = try await MusicUnderstandingSession(asset: AVURLAsset(url: url))
        let wanted: Set<AnalysisType> = sections ? [.rhythm, .key, .structure, .instrumentActivity] : [.rhythm, .key]
        let result = try await session.analyze(for: wanted)
        return ChordFileAnalysis.Given(rhythm: result.rhythm.flatMap(rhythm(from:)),
                                       key: result.key.flatMap(key(from:)),
                                       keys: result.key.map(keys(from:)) ?? [],
                                       sections: result.structure.map { $0.sections.compactMap(seconds) } ?? [],
                                       vocals: result.instrumentActivity.map { ($0.ranges[.vocal] ?? []).compactMap(seconds) } ?? [])
    }

    static func rhythm(from result: RhythmResult) -> Rhythm? {
        let beats = result.beats.map(\.seconds).filter(\.isFinite)
        let bars = result.bars.map(\.seconds).filter(\.isFinite)
        guard beats.count >= 4, !bars.isEmpty else { return nil }

        // The meter as the bars count it, the usual one when they differ.
        var counts: [Int: Int] = [:]
        for (index, start) in bars.enumerated() {
            let end = index + 1 < bars.count ? bars[index + 1] : .infinity
            let n = beats.filter { $0 >= start - 0.03 && $0 < end - 0.03 }.count
            if n > 0 { counts[n, default: 0] += 1 }
        }
        // A tie goes to four, the meter most songs here are in and the one
        // BeatTracker assumes; between two others, to the fewer beats — a
        // missed bar line joins two bars, so the longer count is the likelier
        // mistake. Left to the dictionary's order — new each launch — a song
        // read in 3 one run could read in 6 the next.
        let perBar = counts.max { a, b in
            if a.value != b.value { return a.value < b.value }
            if (a.key == 4) != (b.key == 4) { return b.key == 4 }
            return a.key > b.key
        }?.key ?? 4

        let gaps = zip(beats.dropFirst(), beats).map { $0 - $1 }.sorted()
        let median = gaps[gaps.count / 2]
        let bpm = result.beatsPerMinute.map(Double.init) ?? (median > 0 ? 60 / median : 0)
        guard bpm > 0 else { return nil }

        // Music Understanding gives no confidence; its bars are taken as
        // sure, which is what choosing it over BeatTracker means.
        return Rhythm(bpm: bpm, beats: beats, downbeats: bars,
                      beatsPerBar: perBar, confidence: 1)
    }

    /// The key the song is in most of the time. KeyResult is a run of
    /// ranges, one key each, and a chart is written in one key.
    static func key(from result: KeyResult) -> (root: Int, isMajor: Bool)? {
        // In the order first heard, so a tie goes to the key the song
        // starts in rather than to a dictionary's order, new each launch.
        var held: [(key: KeyResult.KeySignature, seconds: Double)] = []
        for ranged in result.ranges.sorted(by: { $0.range.start.seconds < $1.range.start.seconds }) {
            let seconds = ranged.range.duration.seconds.isFinite ? ranged.range.duration.seconds : 0
            if let i = held.firstIndex(where: { $0.key == ranged.value }) {
                held[i].seconds += seconds
            } else {
                held.append((ranged.value, seconds))
            }
        }
        guard var longest = held.first else { return nil }
        for k in held.dropFirst() where k.seconds > longest.seconds { longest = k }
        return (pitchClass(of: longest.key.tonic), longest.key.mode == .major)
    }

    /// Every key in the order it is heard, each from where it starts, a
    /// run of the same key as one.
    static func keys(from result: KeyResult) -> [BeatChords.KeyFrom] {
        var out: [BeatChords.KeyFrom] = []
        for ranged in result.ranges.sorted(by: { $0.range.start.seconds < $1.range.start.seconds }) {
            let start = ranged.range.start.seconds
            guard start.isFinite else { continue }
            let key = BeatChords.KeyFrom(time: start, root: pitchClass(of: ranged.value.tonic),
                                         isMajor: ranged.value.mode == .major)
            if let last = out.last, last.root == key.root, last.isMajor == key.isMajor { continue }
            out.append(key)
        }
        return out
    }

    static func seconds(_ range: CMTimeRange) -> ClosedRange<TimeInterval>? {
        let start = range.start.seconds, end = range.end.seconds
        guard start.isFinite, end.isFinite, end > start else { return nil }
        return start...end
    }

    static func pitchClass(of tonic: KeyResult.Tonic) -> Int {
        switch tonic {
        case .c: return 0
        case .cSharp, .dFlat: return 1
        case .d: return 2
        case .dSharp, .eFlat: return 3
        case .e: return 4
        case .f: return 5
        case .fSharp, .gFlat: return 6
        case .g: return 7
        case .gSharp, .aFlat: return 8
        case .a: return 9
        case .aSharp, .bFlat: return 10
        case .b: return 11
        }
    }
}
#endif
