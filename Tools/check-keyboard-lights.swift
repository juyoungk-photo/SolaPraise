//
//  check-keyboard-lights.swift
//  SolaPraise
//
//  Plays chords made here through the real chroma reader
//  (NNLSChromaExtractor) into KeyboardLights, fed as a device feeds it,
//  and checks which keys of the one-octave keyboard light: the chord's
//  notes, and not the rest; a change of chord moves them; silence turns
//  them off; a note hovering at the line does not flicker.
//
//  WHY THIS EXISTS: the simulator has no microphone, so this is the only
//  runnable proof that the keyboard lights what is played. A keyboard
//  that lights a wrong key is believed by whoever plays from it.
//
//  Run:
//      swiftc -O -o /tmp/keyboardlights \
//          Sources/Chords/NNLSChromaExtractor.swift Sources/Chords/KeyboardLights.swift \
//          Tools/check-keyboard-lights.swift
//      /tmp/keyboardlights
//

import AVFoundation
import Foundation

@main
struct CheckKeyboardLights {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func hz(_ midi: Int) -> Double { 440 * pow(2, (Double(midi) - 69) / 12) }

    /// Piano-like notes: harmonics falling off as 1/n.
    static func chord(_ midis: [Int], rate: Double, seconds: Double, gain: Float = 0.12) -> [Float] {
        let count = Int(rate * seconds)
        var out = [Float](repeating: 0, count: count)
        for midi in midis {
            let f = hz(midi)
            for n in 1...6 where f * Double(n) < rate / 2 {
                let step = 2 * Double.pi * f * Double(n) / rate
                let amp = gain / Float(n)
                for i in 0..<count { out[i] += amp * Float(sin(step * Double(i))) }
            }
        }
        return out
    }

    /// Feeds `samples` in 4096-frame buffers; the keys lit after each.
    static func play(_ samples: [Float], rate: Double, chroma: NNLSChromaExtractor,
                     lights: inout KeyboardLights) -> [Set<Int>] {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        var frames: [Set<Int>] = []
        var at = 0
        while at < samples.count {
            let n = min(4096, samples.count - at)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            buffer.frameLength = AVAudioFrameCount(n)
            var sum: Float = 0
            for i in 0..<n {
                buffer.floatChannelData![0][i] = samples[at + i]
                sum += samples[at + i] * samples[at + i]
            }
            if let pcp = chroma.process(buffer: buffer) {
                frames.append(lights.update(chroma: pcp, level: (sum / Float(n)).squareRoot()))
            }
            at += n
        }
        return frames
    }

    static func show(_ keys: Set<Int>) -> String {
        keys.isEmpty ? "nothing" : keys.sorted().map { names[$0] }.joined(separator: " ")
    }

    static func main() {
        var failures = 0
        func expect(_ got: Set<Int>?, _ want: Set<Int>, _ message: String) {
            if got != want {
                failures += 1
                print("FAIL: \(message): \(got.map(show) ?? "no frame"), wanted \(show(want))")
            }
        }

        // Chords as played: three or four notes in the middle of the piano,
        // the bass an octave or two below.
        let chords: [(String, [Int], Set<Int>)] = [
            ("C (C3 C4 E4 G4)", [48, 60, 64, 67], [0, 4, 7]),
            ("G (G2 B3 D4 G4)", [43, 59, 62, 67], [7, 11, 2]),
            ("Am (A2 C4 E4 A4)", [45, 60, 64, 69], [9, 0, 4]),
            ("D/F# (F#2 D4 F#4 A4)", [42, 62, 66, 69], [2, 6, 9]),
            ("G7 (G2 B3 D4 F4)", [43, 59, 62, 65], [7, 11, 2, 5]),
            ("one note (C4)", [60], [0]),
        ]
        for rate in [44_100.0, 48_000.0] {
            for (name, midis, want) in chords {
                var lights = KeyboardLights()
                let frames = play(chord(midis, rate: rate, seconds: 1.5), rate: rate,
                                  chroma: NNLSChromaExtractor(sampleRate: rate), lights: &lights)
                expect(frames.last, want, "\(name) at \(Int(rate))")
                // Steady once lit: the last half second does not change.
                let tail = frames.suffix(5)
                if Set(tail).count > 1 {
                    failures += 1
                    print("FAIL: \(name) at \(Int(rate)) flickers: \(tail.map(show))")
                }
            }
        }

        // A change of chord moves the keys within 0.75 s (the chroma itself is smoothed); silence turns
        // them all off.
        do {
            let rate = 48_000.0
            let chroma = NNLSChromaExtractor(sampleRate: rate)
            var lights = KeyboardLights()
            _ = play(chord([48, 60, 64, 67], rate: rate, seconds: 1.5), rate: rate, chroma: chroma, lights: &lights)
            let after = play(chord([41, 60, 65, 69], rate: rate, seconds: 0.75), rate: rate, chroma: chroma, lights: &lights)
            // F's notes lit; anything else only faint — E stays at about
            // 0.26, the A4's third harmonic, and is drawn faint, not hidden.
            if let last = after.last {
                if !last.isSuperset(of: [5, 9, 0]) {
                    failures += 1
                    print("FAIL: C then F, 0.75 s later: \(show(last)), wanted C F A")
                }
                for extra in last.subtracting([5, 9, 0]) where (lights.level[extra] ?? 0) >= 0.35 {
                    failures += 1
                    print("FAIL: C then F: \(names[extra]) still lit at \(lights.level[extra] ?? 0), not faint")
                }
                print("C then F: \(show(last)), levels "
                      + last.sorted().map { "\(names[$0]) \(String(format: "%.2f", lights.level[$0] ?? 0))" }.joined(separator: ", "))
            }
            let quiet = play([Float](repeating: 0, count: Int(rate * 0.6)), rate: rate, chroma: chroma, lights: &lights)
            expect(quiet.last, [], "silence after F")
        }

        // The rule on its own: a note hovering between `off` and `on` stays
        // as it was — off if it never reached `on`, on once it has.
        do {
            var lights = KeyboardLights()
            var frame = [Float](repeating: 0, count: 12)
            frame[0] = 1; frame[4] = 0.5; frame[7] = 0.2
            lights.update(chroma: frame, level: 0.1)
            expect(lights.lit, [0, 4], "G under the line never came on")
            frame[7] = 0.3
            lights.update(chroma: frame, level: 0.1)
            frame[7] = 0.2
            lights.update(chroma: frame, level: 0.1)
            expect(lights.lit, [0, 4, 7], "G dipping to 0.2 stays on")
            for value: Float in [0.22, 0.2, 0.23, 0.21, 0.24, 0.2] {
                frame[7] = value
                lights.update(chroma: frame, level: 0.1)
            }
            expect(lights.lit, [0, 4, 7], "G wavering under `on` stays on")
            for value: Float in [0.23, 0.21, 0.19, 0.17] {
                frame[7] = value
                lights.update(chroma: frame, level: 0.1)
            }
            expect(lights.lit, [0, 4], "G falling steadily goes off before `off`")
            frame[7] = 0.3
            lights.update(chroma: frame, level: 0.1)
            frame[7] = 0.1
            lights.update(chroma: frame, level: 0.1)
            expect(lights.lit, [0, 4], "G under `off` goes off")
            // A breath between chords is not silence.
            lights.update(chroma: frame, level: 0)
            expect(lights.lit, [0, 4], "one quiet frame keeps the keys")
            // Never more than `most`.
            lights.update(chroma: [Float](repeating: 1, count: 12), level: 0.1)
            if lights.lit.count != lights.most {
                failures += 1
                print("FAIL: every note equal lit \(lights.lit.count) keys, wanted \(lights.most)")
            }
        }

        if failures == 0 { print("PASS: keyboard lights") } else { print("\(failures) failure(s)"); exit(1) }
    }
}
