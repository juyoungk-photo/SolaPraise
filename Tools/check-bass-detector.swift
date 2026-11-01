//
//  check-bass-detector.swift
//  SolaPraise
//
//  Feeds BassDetector notes made here — a piano-like tone, a bass under a
//  chord, a slash chord — at both sample rates a device uses, and checks
//  the note it names, octave included.
//
//  WHY THIS EXISTS: the bass is shown on its own in the player now, and a
//  bass a semitone or an octave off is believed by whoever plays from it.
//  The simulator has no microphone, so this is the only runnable proof
//  that the detector hears a low note right. The phone-speaker case (no
//  fundamental at all) is printed, not asserted: it is a known limit.
//
//  Run:
//      swiftc -O -o /tmp/bassdetector \
//          Sources/Chords/BassDetector.swift Tools/check-bass-detector.swift
//      /tmp/bassdetector
//

import AVFoundation
import Foundation

@main
struct CheckBassDetector {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    /// A tone of `partials` harmonics falling off as 1/n, the first
    /// `skipping` of them left out — a speaker that cannot make the low end.
    static func tone(_ midi: Int, rate: Double, seconds: Double, partials: Int = 8,
                     skipping: Int = 0, gain: Float = 0.3) -> [Float] {
        let f = hz(Double(midi))
        let count = Int(rate * seconds)
        var out = [Float](repeating: 0, count: count)
        for n in (1 + skipping)...partials where f * Double(n) < rate / 2 {
            let step = 2 * Double.pi * f * Double(n) / rate
            let amp = gain / Float(n)
            for i in 0..<count { out[i] += amp * Float(sin(step * Double(i))) }
        }
        return out
    }

    static func mix(_ parts: [[Float]]) -> [Float] {
        var out = [Float](repeating: 0, count: parts.map(\.count).max() ?? 0)
        for part in parts { for i in part.indices { out[i] += part[i] } }
        return out
    }

    /// The detector after a second of `samples`, fed as a device feeds it.
    static func listen(_ samples: [Float], rate: Double) -> BassDetector.Result? {
        let detector = BassDetector(sampleRate: rate)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        var last: BassDetector.Result?
        var at = 0
        while at < samples.count {
            let n = min(4096, samples.count - at)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            buffer.frameLength = AVAudioFrameCount(n)
            for i in 0..<n { buffer.floatChannelData![0][i] = samples[at + i] }
            last = detector.process(buffer: buffer)
            at += n
        }
        return last
    }

    static func main() {
        var failures = 0
        func expect(_ got: BassDetector.Result?, midi: Int, _ message: String, octave: Bool = true) {
            let want = "\(names[midi % 12])\(midi / 12 - 1)"
            guard let got else { failures += 1; print("FAIL: \(message): nothing, wanted \(want)"); return }
            let said = "\(names[got.pitchClass])\(got.midi / 12 - 1)"
            if got.pitchClass != midi % 12 || (octave && got.midi != midi) {
                failures += 1
                print("FAIL: \(message): \(said) (strength \(String(format: "%.2f", got.strength))), wanted \(want)")
            }
        }

        for rate in [44_100.0, 48_000.0] {
            // Every semitone from E1 (a bass guitar's lowest) to B3.
            for midi in 28...59 {
                expect(listen(tone(midi, rate: rate, seconds: 1.2), rate: rate), midi: midi,
                       "\(names[midi % 12])\(midi / 12 - 1) alone at \(Int(rate))")
            }
            // A bass under a chord: C2 under C major up top → C.
            expect(listen(mix([tone(36, rate: rate, seconds: 1.2),
                               tone(64, rate: rate, seconds: 1.2), tone(67, rate: rate, seconds: 1.2),
                               tone(72, rate: rate, seconds: 1.2)]), rate: rate),
                   midi: 36, "C2 under C at \(Int(rate))")
            // The slash chord the bass exists for: C/E — E2 under C4 E4 G4.
            expect(listen(mix([tone(40, rate: rate, seconds: 1.2),
                               tone(60, rate: rate, seconds: 1.2), tone(64, rate: rate, seconds: 1.2),
                               tone(67, rate: rate, seconds: 1.2)]), rate: rate),
                   midi: 40, "C/E at \(Int(rate))")
            // G/B, the commonest in praise songs — B1 under G3 B3 D4.
            expect(listen(mix([tone(35, rate: rate, seconds: 1.2),
                               tone(55, rate: rate, seconds: 1.2), tone(59, rate: rate, seconds: 1.2),
                               tone(62, rate: rate, seconds: 1.2)]), rate: rate),
                   midi: 35, "G/B at \(Int(rate))")
        }

        // Known limit, printed: a device speaker loses the fundamental (and
        // more), so the band holds only the partials above it.
        print("speaker-like (no fundamental), reported only:")
        for midi in [33, 36, 40, 43] {
            let heard = listen(tone(midi, rate: 48_000, seconds: 1.2, partials: 10, skipping: 2), rate: 48_000)
            print("  \(names[midi % 12])\(midi / 12 - 1) → "
                  + (heard.map { "\(names[$0.pitchClass]) (\(String(format: "%.2f", $0.strength)))" } ?? "nothing"))
        }

        if failures == 0 { print("PASS: bass detector") } else { print("\(failures) failure(s)"); exit(1) }
    }
}
