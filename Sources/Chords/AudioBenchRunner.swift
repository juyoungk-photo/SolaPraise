//
//  AudioBenchRunner.swift
//  SolaPraise
//
//  DEBUG only. Runs the file analysis on every recording in a folder from
//  inside the app — on iOS 27 with Music Understanding's beats, bars and
//  key — and writes what it found beside each file as `<name>.ios.json`,
//  for Tools/bench-chord-audio.swift to score against the charts:
//
//      xcrun simctl launch <udid> com.juyoungkim.solapraise \
//          -uiTestAudioBench ~/Documents/Project/SolaPraise-testdata/audio-bench
//
//  WHY IN THE APP: Music Understanding needs iOS 27 (or macOS 27), and the
//  Mac the bench runs on is older; the simulator has the framework. And it
//  is the app's own path — AppleMusicAnalysis, then ChordFileAnalysis —
//  that is being measured, not a copy of it.
//

#if DEBUG
import Foundation

enum AudioBenchRunner {

    /// What the bench reads back: Codable so both sides agree on it.
    struct Output: Codable {
        struct Chord: Codable { let time: Double; let root: Int; let quality: String; let bass: Int? }
        var source: String              // "apple" or "solapraise"
        var bpm: Double?
        var beatsPerBar: Int?
        var beats: [Double] = []
        var bars: [Double] = []
        var key: String?
        /// Every key Music Understanding heard, from where each starts.
        var keys: [Key] = []
        /// The keys the chords were judged in: Apple's where it heard a
        /// change, else the steps KeySteps heard.
        var judgedIn: [Key] = []
        struct Key: Codable { let time: Double; let key: String }
        var chords: [Chord] = []
        var sections: [[Double]] = []
        var vocals: [[Double]] = []
        var seconds: Double = 0
        var error: String?
    }

    static var folder: String? {
        guard let i = DebugHarness.args.firstIndex(of: "-uiTestAudioBench"),
              i + 1 < DebugHarness.args.count else { return nil }
        return DebugHarness.args[i + 1]
    }

    static func runIfAsked() {
        guard let folder else { return }
        Task.detached(priority: .userInitiated) {
            let dir = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["wav", "caf", "m4a"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            print("[AudioBench] \(files.count) files in \(dir.path)")
            for file in files {
                let name = file.deletingPathExtension().lastPathComponent
                let out = await analyse(file, name: name)
                if #available(iOS 26.0, *) {
                    // The words as the app hears them, beside the Mac's.
                    let lines: String
                    do {
                        lines = try await LyricTranscription.words(in: file).map {
                            String(format: "%.2f\t%.2f\t%@", $0.range.lowerBound, $0.range.upperBound, $0.text)
                        }.joined(separator: "\n")
                    } catch {
                        lines = "error\t\(error)"
                    }
                    try? lines.write(to: dir.appendingPathComponent("\(name).lyrics.ios.tsv"), atomically: true, encoding: .utf8)
                    print("[AudioBench] \(name): \(lines.split(separator: "\n").count) words heard")
                }
                let url = dir.appendingPathComponent("\(name).ios.json")
                do {
                    try JSONEncoder().encode(out).write(to: url)
                    print("[AudioBench] \(name): \(out.source) \(out.bpm.map { String(format: "%.1f", $0) } ?? "—") BPM, key \(out.key ?? "—")\(out.judgedIn.count > 1 ? " (" + out.judgedIn.map { String(format: "%@ @%.0fs", $0.key, $0.time) }.joined(separator: " → ") + ")" : ""), \(out.chords.count) chords, \(String(format: "%.1f", out.seconds))s \(out.error ?? "")")
                } catch {
                    print("[AudioBench] \(name): could not write \(url.path): \(error)")
                }
            }
            print("[AudioBench] done")
        }
    }

    private static func analyse(_ file: URL, name: String) async -> Output {
        let started = Date()
        var out = Output(source: "solapraise")
        var given = ChordFileAnalysis.Given()
        #if canImport(MusicUnderstanding)
        if #available(iOS 27.0, *) {
            do {
                given = try await AppleMusicAnalysis.given(for: file, sections: true)
                out.source = "apple"
            } catch {
                out.error = "Music Understanding: \(error)"
            }
        } else {
            out.error = "iOS 27 필요"
        }
        #else
        out.error = "이 SDK에는 MusicUnderstanding이 없습니다"
        #endif
        guard case .success(let analysis) = ChordFileAnalysis.run(url: file, title: name, given: given) else {
            out.error = (out.error.map { $0 + " · " } ?? "") + "코드 분석 실패"
            return out
        }
        out.seconds = Date().timeIntervalSince(started)
        out.sections = given.sections.map { [$0.lowerBound, $0.upperBound] }
        out.vocals = given.vocals.map { [$0.lowerBound, $0.upperBound] }
        if let rhythm = analysis.rhythm {
            out.bpm = rhythm.bpm
            out.beatsPerBar = rhythm.beatsPerBar
            out.beats = rhythm.beats
            out.bars = rhythm.downbeats
        }
        out.key = analysis.key.map { "\(Chord.sharpNames[$0.root]) \($0.isMajor ? "major" : "minor")" }
        out.keys = given.keys.map { .init(time: $0.time, key: "\(Chord.sharpNames[$0.root]) \($0.isMajor ? "major" : "minor")") }
        out.judgedIn = analysis.keys.map { .init(time: $0.time, key: "\(Chord.sharpNames[$0.root]) \($0.isMajor ? "major" : "minor")") }
        out.chords = analysis.session.chords.map {
            .init(time: $0.timestamp, root: $0.root, quality: $0.quality.rawValue, bass: $0.bass)
        }
        return out
    }
}
#endif
