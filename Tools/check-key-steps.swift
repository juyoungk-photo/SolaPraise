//
//  check-key-steps.swift
//  SolaPraise
//
//  KeySteps on songs made here, a chord to a bar: a step up for the last
//  chorus is heard at its bar line, in the right key; nothing else is —
//  not a step down, not a stretch too short to be a chorus, not a passage
//  in another key that comes back. And the chords after a step heard
//  here come out in the new key (BeatChords), which is the point.
//
//  Measured on recordings in SolaPraise-testdata/work/stepup (detect.swift,
//  stepup.swift); this keeps the shape of it runnable without audio.
//
//  Run:
//      swiftc -O -o /tmp/keysteps \
//          Sources/Chords/ChordModels.swift Sources/Chords/BeatChords.swift \
//          Sources/Chords/KeySteps.swift Tools/check-key-steps.swift
//      /tmp/keysteps
//

import Foundation

@main
struct CheckKeySteps {
    static var failures = 0

    static func expect(_ ok: Bool, _ label: String) {
        print("\(ok ? "✓" : "✗") \(label)")
        if !ok { failures += 1 }
    }

    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// I V vi IV in the major key on `tonic`, a chord a bar, `bars` bars —
    /// or, for a minor key, i VI VII i (vi IV V vi of its relative major).
    /// Four bars a phrase ending on a chord the key a step up has not, so
    /// the step's bar line is plain: V of G, D, is IV of A as well and
    /// can go either way (KeySteps puts it where it sounds likelier).
    static func song(_ tonic: Int, bars: Int, minor: Bool = false) -> [(tones: [Int], bass: Int)] {
        let degrees = minor ? [9, 5, 7, 9] : [0, 7, 9, 5]
        return (0 ..< bars).map { i in
            let d = degrees[i % 4]
            let root = (tonic + d) % 12
            let third = (root + (d == 9 ? 3 : 4)) % 12
            return ([root, third, (root + 7) % 12], root)
        }
    }

    /// Four beats a bar, half a second each.
    static func beats(_ bars: [(tones: [Int], bass: Int)], extra: [Int: [Int: Float]] = [:]) -> [BeatChords.Beat] {
        bars.enumerated().flatMap { b, bar in
            (0 ..< 4).map { beat in
                var chroma = [Float](repeating: 0.02, count: 12)
                for t in bar.tones { chroma[t] = 1 }
                for (pc, v) in extra[b] ?? [:] { chroma[pc] += v }
                var bass = [Float](repeating: 0, count: 12)
                bass[bar.bass] = 1
                return BeatChords.Beat(time: Double(b * 4 + beat) * 0.5, chroma: chroma, bass: bass, position: beat)
            }
        }
    }

    static func describe(_ keys: [BeatChords.KeyFrom]) -> String {
        keys.map { "\(names[$0.root])\($0.isMajor ? "" : "m")@\(Int($0.time))s" }.joined(separator: " → ")
    }

    static func check(_ label: String, _ bars: [(tones: [Int], bass: Int)], key: (Int, Bool),
                      want: [(root: Int, minor: Bool, bar: Int)]) {
        let keys = KeySteps.keys(beats: beats(bars), key: (root: key.0, isMajor: key.1))
        let ok = keys.count == want.count && zip(keys, want).allSatisfy { k, w in
            k.root == w.root && k.isMajor == !w.minor && abs(k.time - Double(w.bar) * 2) < 0.01
        }
        expect(ok, "\(label): \(describe(keys))")
    }

    static func main() {
        let G = 7, A = 9, Fs = 6, Gs = 8, As = 10

        check("a tone up for the last 12 bars", song(G, bars: 24) + song(A, bars: 12), key: (G, true),
              want: [(G, false, 0), (A, false, 24)])
        check("a semitone up", song(G, bars: 28) + song(Gs, bars: 12), key: (G, true),
              want: [(G, false, 0), (Gs, false, 28)])
        check("up, and up again", song(G, bars: 16) + song(Gs, bars: 12) + song(As, bars: 12), key: (G, true),
              want: [(G, false, 0), (Gs, false, 16), (As, false, 28)])
        check("stepped up early, so the new key is the one heard longest",
              song(G, bars: 12) + song(A, bars: 28), key: (A, true),
              want: [(G, false, 0), (A, false, 12)])
        check("a minor song a tone up keeps its mode", song(G, bars: 24, minor: true) + song(A, bars: 12, minor: true),
              key: (4, false), want: [(4, true, 0), (6, true, 24)])
        check("one key throughout: no step", song(G, bars: 36), key: (G, true),
              want: [(G, false, 0)])
        check("a step down is not looked for", song(G, bars: 24) + song(Fs, bars: 12), key: (G, true),
              want: [(G, false, 0)])
        check("four bars a tone up at the end is too short to be a chorus", song(G, bars: 32) + song(A, bars: 4),
              key: (G, true), want: [(G, false, 0)])
        check("a passage a tone up that comes back is not a step",
              song(G, bars: 16) + song(A, bars: 8) + song(G, bars: 12), key: (G, true),
              want: [(G, false, 0)])

        // The chords: after a step to A heard here, A's vi with the melody
        // on D reads F#m, not the Dmaj7/F# it half sounds like in G.
        var bars = song(G, bars: 24) + song(A, bars: 12)
        var extra: [Int: [Int: Float]] = [:]
        for b in 24 ..< 36 where b % 4 == 2 {
            bars[b] = ([6, 9, 1], 6)       // F#m
            extra[b] = [2: 0.5]             // D in the melody
        }
        let evidence = beats(bars, extra: extra)
        let space = ChordQuality.allCases.flatMap { q in (0 ..< 12).map { Chord(root: $0, quality: q) } }
        let keys = KeySteps.keys(beats: evidence, key: (root: G, isMajor: true))
        let after = BeatChords.decode(beats: evidence, space: space, keys: keys)
            .filter { $0.timestamp >= 48 }.map { $0.asChord.symbol() }
        let inG = BeatChords.decode(beats: evidence, space: space, key: (root: G, isMajor: true))
            .filter { $0.timestamp >= 48 }.map { $0.asChord.symbol() }
        print("  → after the step, heard: \(after.joined(separator: " "))  ·  all in G: \(inG.joined(separator: " "))")
        expect(after.contains("F#m") && !after.contains { $0.hasPrefix("Dmaj7") },
               "after the step heard here, A's vi reads F#m")
        expect(!inG.contains("F#m"), "the same bars judged in G do not (so the step heard is what decided it)")

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
