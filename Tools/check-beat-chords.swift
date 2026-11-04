//
//  check-beat-chords.swift
//  SolaPraise
//
//  Two things the real-recording bench (Tools/bench-chord-audio.swift)
//  found, made runnable without a recording:
//
//  1. A recording that opens on digital silence. The NNLS solver drove
//     every note to exactly zero on the silent hop and never left it, so
//     a whole song read as one chord. Here: a second of zeros, then C,
//     must still read C.
//  2. The beat decoder (BeatChords) on beats made here — two chords to a
//     bar, a slash bass, a melody note that would make a triad read as a
//     ninth, a one-beat wobble that is not a change.
//
//  Run:
//      swiftc -O -o /tmp/beatchords \
//          Sources/Chords/ChordModels.swift Sources/Chords/NNLSChromaExtractor.swift \
//          Sources/Chords/BeatChords.swift Tools/check-beat-chords.swift
//      /tmp/beatchords
//

import AVFoundation
import Foundation

@main
struct CheckBeatChords {
    static var failures = 0

    static func expect(_ ok: Bool, _ label: String) {
        print("\(ok ? "✓" : "✗") \(label)")
        if !ok { failures += 1 }
    }

    static func main() {
        silentStart()
        decoding()
        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - 1

    static func silentStart() {
        let rate = 48_000.0
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                   channels: 1, interleaved: false)!
        let chroma = NNLSChromaExtractor(sampleRate: rate)
        let hop = 1024
        let notes = [48.0, 52, 55] // C E G
        var last: [Float] = []
        for index in 0 ..< Int(3 * rate) / hop {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(hop))!
            buffer.frameLength = AVAudioFrameCount(hop)
            let out = buffer.floatChannelData![0]
            for i in 0 ..< hop {
                let t = Double(index * hop + i) / rate
                guard t >= 1 else { out[i] = 0; continue }
                var sample = 0.0
                for note in notes {
                    let f0 = 440 * pow(2, (note - 69) / 12)
                    for h in 1 ... 4 { sample += 0.3 / Double(h * h) * sin(2 * .pi * f0 * Double(h) * t) }
                }
                out[i] = Float(sample / 3)
            }
            if let c = chroma.process(buffer: buffer) { last = c }
        }
        let top = last.indices.sorted { last[$0] > last[$1] }.prefix(3)
        expect(Set(top) == [0, 4, 7], "a second of silence, then C: the chroma still hears C E G (\(top.map { Chord.sharpNames[$0] }))")
    }

    // MARK: - 2

    static func chroma(_ pcs: [Int], extra: [Int: Float] = [:]) -> [Float] {
        var v = [Float](repeating: 0.05, count: 12)
        for pc in pcs { v[pc] = 1 }
        for (pc, w) in extra { v[pc] += w }
        return v
    }

    static func bass(_ pc: Int?) -> [Float] {
        var v = [Float](repeating: 0, count: 12)
        if let pc { v[pc] = 1 }
        return v
    }

    static func space() -> [Chord] {
        ChordQuality.allCases.flatMap { q in (0 ..< 12).map { Chord(root: $0, quality: q) } }
    }

    static func decoding() {
        let A = [9, 1, 4], E = [4, 8, 11], Fsm = [6, 9, 1], D = [2, 6, 9]
        // Bar 1: A A E E (E with G# in the bass), bar 2: F#m ×4,
        // bar 3: D ×4 with a sung B on one beat, bar 4: A ×4 with one
        // beat that leans toward E (a passing G# and B over it).
        let plan: [([Int], Int?, [Int: Float])] = [
            (A, 9, [:]), (A, 9, [:]), (E, 8, [:]), (E, 8, [:]),
            (Fsm, 6, [:]), (Fsm, 6, [:]), (Fsm, 6, [:]), (Fsm, 6, [:]),
            (D, 2, [11: 0.9]), (D, 2, [:]), (D, 2, [11: 0.9]), (D, 2, [:]),
            (A, 9, [:]), (A, 9, [:]), (A, 9, [8: 0.7, 11: 0.7]), (A, 9, [:]),
        ]
        let beats = plan.enumerated().map { i, p in
            BeatChords.Beat(time: Double(i) * 0.5, chroma: chroma(p.0, extra: p.2),
                            bass: bass(p.1), position: i % 4)
        }
        let out = BeatChords.decode(beats: beats, space: space(), key: (root: 9, isMajor: true))
        let symbols = out.map { $0.asChord.symbol() }
        print("  → \(symbols.joined(separator: " "))")
        expect(symbols == ["A", "E/G#", "F#m", "D", "A"],
               "two chords to a bar, E/G# from its bass, D not Dmaj7-ish from a sung B, no one-beat change")
        expect(out.count > 1 && abs(out[1].timestamp - 1.0) < 1e-9, "E/G# starts on beat 3 of bar 1")

        // Silence is not a chord.
        let quiet = (0 ..< 8).map {
            BeatChords.Beat(time: Double($0), chroma: [Float](repeating: 0, count: 12),
                            bass: bass(nil), position: $0 % 4)
        }
        expect(BeatChords.decode(beats: quiet, space: space(), key: nil).isEmpty, "silent beats give no chords")

        // Key prior: a beat equally C and Am-ish leans to the key's chord.
        let ambiguous = [BeatChords.Beat(time: 0, chroma: chroma([0, 4, 9]), bass: bass(nil), position: 0)]
        let inC = BeatChords.decode(beats: ambiguous, space: space(), key: (root: 0, isMajor: true))
        expect(!inC.isEmpty && BeatChords.fit(of: inC[0].asChord, key: (0, true)) == .diatonic,
               "an ambiguous beat in C reads as one of C's chords (\(inC.first?.asChord.symbol() ?? "—"))")
    }
}
