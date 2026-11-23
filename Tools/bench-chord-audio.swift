//
//  bench-chord-audio.swift — the chord detector on real recordings
//  SolaPraise — developer tool, not part of the app target.
//
//  Runs the app's own file analysis (ChordFileAnalysis) on recordings made
//  with Tools/record-system-audio.swift and scores it against the team's
//  charts, written out as ChordPro (`gt-chordpro/<name>.txt`).
//
//  WHY: Tools/run-chord-harness.sh feeds synthesized chords and has passed
//  all along; nobody knew how the detector did on a band, a vocal and a
//  mix. A chart has no timings, so the scores here are the ones a chart
//  can support:
//
//    key       the recording's key, from the shift that best fits the chart,
//              against KeyEstimator's guess
//    in chart  share of the time the detected chord (root + major/minor) is
//              one the chart uses — at the fitting shift
//    exact     the same, with the quality too (7, sus4, m7 …)
//    found     share of the chart's chords (by how often it writes them)
//              heard for at least one bar
//    moves     share of detected chord changes that the chart also makes
//    slash     share of detected slash chords whose bass the chart writes
//
//  `bars` is what the app saves (one chord per bar); `frames` is the
//  frame-by-frame reading the live 코드 듣기 shows.
//
//  The recordings and charts are other people's music: they live in
//  SolaPraise-testdata/audio-bench, never in the repository.
//
//  Build and run:
//      xcrun swiftc -O -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
//        Sources/Chords/ChordModels.swift Sources/Chords/NNLSChromaExtractor.swift \
//        Sources/Chords/ChordDetector.swift Sources/Chords/ChordHMM.swift \
//        Sources/Chords/BassDetector.swift Sources/Chords/OnsetDetector.swift \
//        Sources/Chords/BeatTracker.swift Sources/Chords/KeyEstimator.swift \
//        Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Sources/Chords/BeatChords.swift \
//        Sources/Chords/SteadyChord.swift Sources/Chords/KeySteps.swift Sources/Chords/ChordFileAnalysis.swift \
//        Sources/Chords/FormSuggestion.swift Sources/Team/SongForm.swift \
//        Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreChart.swift \
//        Packages/ScoreKit/Sources/ScoreKitCore/LyricSpacing.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordProSheet.swift Sources/Chords/RecordingForm.swift \
//        Tools/bench-chord-audio.swift -o /tmp/bench-chord-audio
//      /tmp/bench-chord-audio <audio-bench dir> <gt-chordpro dir> [-v] [--tune] [--apple] [--form [--read-chart]]
//
//  --apple scores what the app found in the iOS 27 simulator on Music
//  Understanding's beats, bars and key (`<name>.ios.json`, written by
//  AudioBenchRunner with -uiTestAudioBench <this folder>), beside ours,
//  and decides the chords again here on those beats and bars: the app's
//  path ("mac" — Apple's keys where it heard a change, else the steps
//  KeySteps hears), and the same beats in the song's one key ("mac 1키").
//
//  --form prints the 진행 suggested each way and, where the form actually
//  sung is known (`<name>.form.txt`, "I@0:00 V1@0:23 …", read from the
//  recording's lyrics), how much of the song each names rightly.
//

import AVFoundation
import AppKit
import Foundation

let names = Chord.sharpNames

/// Root + the family a musician would call the same chord: Gmaj7, G6 and
/// Gsus4 are G; Em7 is Em.
struct Family: Hashable {
    let root: Int
    let minor: Bool
    var label: String { names[root] + (minor ? "m" : "") }
    func shifted(_ s: Int) -> Family { Family(root: (root + s + 12) % 12, minor: minor) }
}

func family(of chord: Chord) -> Family {
    switch chord.quality {
    case .minor, .minor7, .minor9, .minor6, .diminished: return Family(root: chord.root, minor: true)
    default: return Family(root: chord.root, minor: false)
    }
}

func family(root: Int, suffix: String) -> Family {
    let minor = (suffix.hasPrefix("m") && !suffix.hasPrefix("maj")) || suffix.hasPrefix("dim")
        || suffix == "°" || suffix == "ø"
    return Family(root: root, minor: minor)
}

/// A chart suffix as the detector's vocabulary, where it has one.
func quality(of suffix: String) -> ChordQuality? {
    switch suffix {
    case "", "maj", "M": return .major
    case "m", "min": return .minor
    case "7": return .dominant7
    case "maj7", "M7", "Maj7": return .major7
    case "m7": return .minor7
    case "sus2": return .sus2
    case "sus4", "sus", "4": return .sus4
    case "add9", "add2", "2": return .add9
    case "maj9", "M9": return .major9
    case "m9": return .minor9
    case "9": return .dominant9
    case "7sus4", "7sus": return .dominant7sus4
    case "6": return .sixth
    case "m6": return .minor6
    case "dim", "°": return .diminished
    case "aug", "+": return .augmented
    default: return nil
    }
}

struct ChartChord: Hashable { let root: Int; let quality: ChordQuality?; let bass: Int?; let family: Family }

func readChart(_ url: URL) -> [ChartChord] {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    var out: [ChartChord] = []
    let regex = try! NSRegularExpression(pattern: "\\[([^\\]]+)\\]")
    for line in text.split(separator: "\n") where !line.hasPrefix("#") {
        let s = String(line)
        for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            var token = (s as NSString).substring(with: m.range(at: 1))
            token = token.trimmingCharacters(in: CharacterSet(charactersIn: "() "))
            guard let p = ScoreChordText.parse(token) else { continue }
            out.append(ChartChord(root: p.root, quality: quality(of: p.suffix), bass: p.bass,
                                  family: family(root: p.root, suffix: p.suffix)))
        }
    }
    return out
}

/// The chart's own sections — its 「# 1절」, 「# Chorus」 headers — each its
/// phrases (a line, or a part of one between 「|」) with their words and
/// chords, as FormSuggestion takes them.
func readChartSections(_ url: URL) -> [FormSuggestion.ChartSection] {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    let regex = try! NSRegularExpression(pattern: "\\[([^\\]]+)\\]")
    var out: [FormSuggestion.ChartSection] = []
    for line in text.split(separator: "\n") {
        let s = String(line)
        if s.hasPrefix("#") {
            out.append(.init(label: s.dropFirst().trimmingCharacters(in: .whitespaces), phrases: []))
            continue
        }
        guard !out.isEmpty else { continue }
        for piece in s.split(separator: "|").map(String.init) {
            var chords: [Chord] = []
            for m in regex.matches(in: piece, range: NSRange(piece.startIndex..., in: piece)) {
                let token = (piece as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: CharacterSet(charactersIn: "() "))
                guard let p = ScoreChordText.parse(token) else { continue }
                let f = family(root: p.root, suffix: p.suffix)
                chords.append(Chord(root: p.root, quality: quality(of: p.suffix) ?? (f.minor ? .minor : .major)))
            }
            let words = regex.stringByReplacingMatches(in: piece, range: NSRange(piece.startIndex..., in: piece), withTemplate: "")
            out[out.count - 1].phrases.append(.init(words: words, chords: chords))
        }
    }
    return out
}

/// The chart's parts read off its page as the app reads them: chords
/// found, the page read into bars and lines, the marks over them
/// (ScoreChart.sectionMarks), then the 코드표 (ChordProSheet).
func readChartImage(_ url: URL) -> [FormSuggestion.ChartSection] {
    guard let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
    let found = ScoreRecognition.chords(in: image)
    let systems = ScoreChart.read(image, chords: found.map { ScoreChart.ChordMark(id: $0.id, box: $0.box) })
    let names = Dictionary(found.map { ($0.id, $0.original) }, uniquingKeysWith: { a, _ in a })
    return RecordingForm.chart(from: ChordProSheet.song(systems: systems, chord: { names[$0] }))
}

/// What SpeechTranscriber heard, `<name>.lyrics.tsv`: 「start\tend\twords」.
func readWords(_ url: URL) -> [FormSuggestion.SungWord] {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return text.split(separator: "\n").compactMap { line in
        let f = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard f.count == 3, let a = Double(f[0]), let b = Double(f[1]), b >= a else { return nil }
        return .init(text: String(f[2]), range: a...b)
    }
}

struct Score {
    var inChart = 0.0, exact = 0.0, found = 0.0, moves = 0.0, slash: Double? = nil
    var changesPerMinute = 0.0
}

/// Scores a timeline against the chart moved by `shift` semitones.
func score(_ items: [SessionChord], end: TimeInterval, chart: [ChartChord], shift: Int,
           bar: TimeInterval) -> Score {
    let families = Set(chart.map { $0.family.shifted(shift) })
    // 「A2」 is written for both an add2 and a sus2 voicing; either is right.
    let exactSet = Set(chart.flatMap { c -> [String] in
        guard let q = c.quality else { return [] }
        let root = (c.root + shift + 12) % 12
        return q == .add9 ? ["\(root)\(q.rawValue)", "\(root)\(ChordQuality.sus2.rawValue)"] : ["\(root)\(q.rawValue)"]
    })
    var moveSet = Set<[Family]>()
    let chartFamilies = chart.map { $0.family.shifted(shift) }
    // Consecutive distinct chords; the chart's lines run on into each other
    // and back to the top.
    var seq: [Family] = []
    for f in chartFamilies where seq.last != f { seq.append(f) }
    for i in 0 ..< seq.count { moveSet.insert([seq[i], seq[(i + 1) % seq.count]]) }

    var total = 0.0, inChart = 0.0, exact = 0.0
    var heard: [Family: Double] = [:]
    for (i, item) in items.enumerated() {
        let next = i + 1 < items.count ? items[i + 1].timestamp : end
        let d = max(0, next - item.timestamp)
        let chord = item.asChord
        let f = family(of: chord)
        total += d
        if families.contains(f) { inChart += d }
        if exactSet.contains("\(chord.root)\(chord.quality.rawValue)") { exact += d }
        heard[f, default: 0] += d
    }
    var s = Score()
    guard total > 0 else { return s }
    s.inChart = inChart / total
    s.exact = exact / total

    var counts: [Family: Int] = [:]
    for f in chartFamilies { counts[f, default: 0] += 1 }
    let weight = Double(counts.values.reduce(0, +))
    s.found = Double(counts.filter { (heard[$0.key] ?? 0) >= bar }.values.reduce(0, +)) / max(1, weight)

    var detectedMoves = 0, chartMoves = 0
    var previous: Family?
    for item in items {
        let f = family(of: item.asChord)
        if let p = previous, p != f {
            detectedMoves += 1
            if moveSet.contains([p, f]) { chartMoves += 1 }
        }
        previous = f
    }
    s.moves = detectedMoves == 0 ? 0 : Double(chartMoves) / Double(detectedMoves)
    s.changesPerMinute = Double(detectedMoves) / (end / 60)

    let basses = Set(chart.compactMap { $0.bass.map { ($0 + shift + 12) % 12 } })
    let slashes = items.compactMap { $0.bass }
    if !slashes.isEmpty {
        s.slash = Double(slashes.filter { basses.contains($0) }.count) / Double(slashes.count)
    }
    return s
}

func pct(_ x: Double) -> String { String(format: "%3.0f%%", x * 100) }

// MARK: - Main

@main
struct BenchChordAudio {
    static func main() {

        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("usage: bench-chord-audio <audio dir> <gt-chordpro dir> [-v]"); exit(2)
        }
        let verbose = args.contains("-v")
        let audioDir = URL(fileURLWithPath: args[1])
        let gtDir = URL(fileURLWithPath: args[2])
        let files = (try? FileManager.default.contentsOfDirectory(at: audioDir, includingPropertiesForKeys: nil))?
            .filter { ["wav", "m4a", "caf", "aif", "mp3"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []

        var sums: [String: [Double]] = [:]
        // For --tune: each song's beats, decided again under other settings.
        var kept: [(beats: [BeatChords.Beat], key: (root: Int, isMajor: Bool)?, chart: [ChartChord],
                    shift: Int, end: TimeInterval, bar: TimeInterval)] = []
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            // "water.wav", "water-2.wav": the chart is the part before the dash.
            let chartName = name.split(separator: "-").first.map(String.init) ?? name
            let chart = readChart(gtDir.appendingPathComponent(chartName + ".txt"))
            guard !chart.isEmpty else { print("\(name): no chart \(chartName).txt"); continue }

            let started = Date()
            let outcome = ChordFileAnalysis.run(url: file, title: name)
            guard case .success(let analysis) = outcome else {
                if case .failure(let why) = outcome { print("\(name): \(why)") }
                continue
            }
            let seconds = Date().timeIntervalSince(started)
            let bars = analysis.session.chords
            let bar = analysis.rhythm?.secondsPerBar ?? 2

            // The recording's key relative to the chart: the shift that fits best.
            let shifts = (0 ..< 12).map { s in (s, score(bars, end: analysis.duration, chart: chart, shift: s, bar: bar)) }
            let (shift, barScore) = shifts.max { $0.1.inChart < $1.1.inChart }!
            let frameScore = score(analysis.timeline, end: analysis.duration, chart: chart, shift: shift, bar: bar)
            let oldScore = analysis.perBar.map { score($0, end: analysis.duration, chart: chart, shift: shift, bar: bar) }

            // A worship chart opens on its key; likelyRoot reads E for a song in A
            // that leans on its V.
            let chartKey = chart[0].root
            let fitted = names[(chartKey + shift) % 12]
            let estimated = analysis.session.detectedKey ?? "—"
            let keyOK = estimated.hasPrefix(fitted + " major") || {
                // The relative minor of the fitted key is the same scale.
                let minorRoot = names[(chartKey + shift + 9) % 12]
                return estimated.hasPrefix(minorRoot + " minor")
            }()

            print("\n\(name)  \(ChordFileAnalysis.clock(analysis.duration))  분석 \(String(format: "%.1f", seconds))s")
            if let r = analysis.rhythm {
                print(String(format: "  박자  %.1f BPM  (확신 %.2f)  마디 %d", r.bpm, r.confidence, r.downbeats.count))
            } else {
                print("  박자  없음")
            }
            print("  키    악보 \(names[chartKey]) → 녹음 \(fitted) (+\(shift))   KeyEstimator \(estimated) \(keyOK ? "✓" : "✗")")
            for (label, s) in [("beats ", barScore), ("마디1개", oldScore ?? Score()), ("frames", frameScore)] {
                print("  \(label) in chart \(pct(s.inChart))  exact \(pct(s.exact))  found \(pct(s.found))  moves \(pct(s.moves))  slash \(s.slash.map(pct) ?? "  —")  변화 \(Int(s.changesPerMinute))/분")
            }
            for (k, v) in [("bars.in", barScore.inChart), ("bars.exact", barScore.exact), ("bars.found", barScore.found),
                           ("bars.moves", barScore.moves), ("bars.slash", barScore.slash ?? 0), ("old.in", oldScore?.inChart ?? 0), ("old.exact", oldScore?.exact ?? 0), ("frames.in", frameScore.inChart), ("frames.moves", frameScore.moves),
                           ("key", keyOK ? 1 : 0)] {
                sums[k, default: []].append(v)
            }

            kept.append((analysis.beats, analysis.key, chart, shift, analysis.duration, bar))
            if args.contains("--apple") { compareWithApple(file, name: name, ours: analysis, chart: chart, shift: shift) }
            if args.contains("--form") {
                // The chart's parts as typed into the ground truth, or — with
                // --read-chart — as the app reads them off the page itself.
                let image = gtDir.deletingLastPathComponent().appendingPathComponent(chartName + ".jpg")
                suggestForm(file, ours: analysis,
                            chart: args.contains("--read-chart") ? readChartImage(image)
                                : readChartSections(gtDir.appendingPathComponent(chartName + ".txt")))
            }

            if verbose {
                let chartSet = Set(chart.map { $0.family.shifted(shift) })
                var line = "  "
                for c in bars {
                    let f = family(of: c.asChord)
                    line += (chartSet.contains(f) ? "" : "*") + c.asChord.symbol() + " "
                    if line.count > 100 { print(line); line = "  " }
                }
                print(line)
                print("  악보: " + Set(chart.map { $0.family.shifted(shift).label }).sorted().joined(separator: " "))
            }
        }

        if args.contains("--tune"), !kept.isEmpty {
            tune(kept)
        }

        if !appleSums.isEmpty {
            print("\nApple 박자·키로 (\(appleSums["in"]!.count)곡)")
            for k in ["in", "exact", "moves", "slash"] {
                let v = appleSums[k]!
                print("  apple.\(k.padding(toLength: 7, withPad: " ", startingAt: 0)) \(pct(v.reduce(0, +) / Double(v.count)))")
            }
            // Decided again on the Mac from the same beats: the app's path,
            // then the song's one key.
            for label in ["mac", "1키"] {
                let line = ["in", "exact", "moves", "slash"].compactMap { k -> String? in
                    guard let v = appleSums["\(label).\(k)"], !v.isEmpty else { return nil }
                    return "\(k) \(pct(v.reduce(0, +) / Double(v.count)))"
                }
                if !line.isEmpty { print("  \(label == "mac" ? "mac   " : "mac 1키")  " + line.joined(separator: "  ")) }
            }
        }

        if !formSums.isEmpty {
            print("\n진행, 부른 것과 일치 (정답 있는 곡)")
            for k in ["반복", "악보", "합침", "가사", "가사만"] {
                guard let v = formSums[k] else { continue }
                print("  \(k)  \(pct(v.reduce(0, +) / Double(v.count)))  (\(v.count)곡: \(v.map(pct).joined(separator: " ")))")
            }
        }

        if !sums.isEmpty {
            print("\n평균 (\(sums["key"]!.count)곡)")
            for k in sums.keys.sorted() {
                let v = sums[k]!
                print("  \(k.padding(toLength: 13, withPad: " ", startingAt: 0)) \(pct(v.reduce(0, +) / Double(v.count)))")
            }
        }
    }

    /// Decides every kept song again over a small grid of settings and
    /// prints the averages, best exact-with-in-chart first.
    static func tune(_ kept: [(beats: [BeatChords.Beat], key: (root: Int, isMajor: Bool)?, chart: [ChartChord],
                              shift: Int, end: TimeInterval, bar: TimeInterval)]) {
        let space = ChordQuality.allCases.flatMap { q in (0 ..< 12).map { Chord(root: $0, quality: q) } }
        var rows: [(String, Double, Double, Double, Double)] = []
        for sharp in [8.0, 12, 18] {
            for one in [1.0, 1.6, 2.4] {
                for tension in [0.04, 0.08, 0.12] {
                    for sus in [0.06, 0.10, 0.16] {
                        for offKey in [0.12, 0.2, 0.3] {
                            var t = BeatChords.Tuning()
                            t.sharpness = sharp
                            t.changeOnOne = one; t.changeOnThree = one * 1.6; t.changeOffBeat = one * 3.2
                            t.tensionCost = [3: 0, 4: tension, 5: tension * 2]
                            t.susCost = sus
                            t.offKeyCost = offKey
                            var inChart = 0.0, exact = 0.0, moves = 0.0, slash = 0.0
                            for k in kept {
                                let out = BeatChords.decode(beats: k.beats, space: space, key: k.key, tuning: t)
                                let s = score(out, end: k.end, chart: k.chart, shift: k.shift, bar: k.bar)
                                inChart += s.inChart; exact += s.exact; moves += s.moves; slash += s.slash ?? 0
                            }
                            let n = Double(kept.count)
                            rows.append((String(format: "sharp %.0f  one %.1f  tension %.2f  sus %.2f  key %.2f",
                                                sharp, one, tension, sus, offKey),
                                         inChart / n, exact / n, moves / n, slash / n))
                        }
                    }
                }
            }
        }
        print("\n── tune (\(kept.count)곡) ── in / exact / moves / slash")
        for row in rows.sorted(by: { $0.1 + $0.2 + $0.3 > $1.1 + $1.2 + $1.3 }).prefix(12) {
            print("  \(row.0)   \(pct(row.1)) \(pct(row.2)) \(pct(row.3)) \(pct(row.4))")
        }
        let base = BeatChords.Tuning()
        print("  (default: sharp \(base.sharpness) one \(base.changeOnOne) sus \(base.susCost) key \(base.offKeyCost))")
    }

    /// What the app found for the same song in the iOS 27 simulator
    /// (AudioBenchRunner, `<name>.ios.json` beside the recording) — on
    /// Music Understanding's beats, bars and key — scored the same way.
    static func compareWithApple(_ file: URL, name: String, ours: ChordFileAnalysis.Analysis,
                                 chart: [ChartChord], shift: Int) {
        let json = file.deletingPathExtension().appendingPathExtension("ios.json")
        struct Output: Decodable {
            struct Chord: Decodable { let time: Double; let root: Int; let quality: String; let bass: Int? }
            struct Key: Decodable { let time: Double; let key: String }
            let source: String; let bpm: Double?; let beatsPerBar: Int?; let beats: [Double]?; let bars: [Double]
            let key: String?; let keys: [Key]?; let chords: [Chord]; let seconds: Double; let error: String?
        }
        guard let data = try? Data(contentsOf: json),
              let out = try? JSONDecoder().decode(Output.self, from: data) else {
            print("  ios     \(json.lastPathComponent) 없음 — 시뮬레이터에서 -uiTestAudioBench로 먼저 돌리세요")
            return
        }
        let chords = out.chords.compactMap { c in
            ChordQuality(rawValue: c.quality).map { SessionChord(chord: Chord(root: c.root, quality: $0, bass: c.bass), timestamp: c.time) }
        }
        let bar = (out.bpm.map { 60 / $0 } ?? 0.5) * Double(out.beatsPerBar ?? 4)
        let s = score(chords, end: ours.duration, chart: chart, shift: shift, bar: bar)
        print(String(format: "  %@ %.1f BPM (우리 %.1f)  %d/마디  마디 %d (우리 %d)  키 %@ (우리 %@)%@",
                     out.source == "apple" ? "Apple " : "ios   ",
                     out.bpm ?? 0, ours.rhythm?.bpm ?? 0, out.beatsPerBar ?? 0,
                     out.bars.count, ours.rhythm?.downbeats.count ?? 0,
                     out.key ?? "—", ours.session.detectedKey ?? "—",
                     out.error.map { "  ⚠︎ \($0)" } ?? ""))
        print("  apple  in chart \(pct(s.inChart))  exact \(pct(s.exact))  found \(pct(s.found))  moves \(pct(s.moves))  slash \(s.slash.map(pct) ?? "  —")  변화 \(Int(s.changesPerMinute))/분")
        appleSums["in", default: []].append(s.inChart)
        appleSums["exact", default: []].append(s.exact)
        appleSums["moves", default: []].append(s.moves)
        appleSums["slash", default: []].append(s.slash ?? 0)

        // The app's path again here, on Apple's beats, bars and keys as the
        // simulator heard them — no second simulator run to compare a
        // change — and the same beats decided in the song's one key.
        func key(_ text: String) -> (root: Int, isMajor: Bool)? {
            let parts = text.split(separator: " ")
            guard parts.count == 2, let root = names.firstIndex(of: String(parts[0])) else { return nil }
            return (root, parts[1] == "major")
        }
        guard let bpm = out.bpm, let perBar = out.beatsPerBar, let beats = out.beats, !beats.isEmpty, !out.bars.isEmpty else { return }
        let rhythm = Rhythm(bpm: bpm, beats: beats, downbeats: out.bars, beatsPerBar: perBar, confidence: 1)
        let keys = (out.keys ?? []).compactMap { k in key(k.key).map { BeatChords.KeyFrom(time: k.time, root: $0.root, isMajor: $0.isMajor) } }
        func line(_ keys: [BeatChords.KeyFrom]) -> String {
            keys.isEmpty ? "—" : keys.map { "\(names[$0.root])\($0.isMajor ? "" : "m")@\(ChordFileAnalysis.clock($0.time))" }.joined(separator: " → ")
        }
        let given = ChordFileAnalysis.Given(rhythm: rhythm, key: out.key.flatMap(key), keys: keys)
        guard case .success(let again) = ChordFileAnalysis.run(url: file, title: name, given: given) else { return }
        print("  Apple 키  \(line(keys))   판단한 키  \(line(again.keys))")
        let oneKey = BeatChords.decode(beats: again.beats, space: ChordDetector(includeSevenths: true).chordSpace, key: again.key)
        for (label, chords) in [("mac", again.session.chords), ("1키", oneKey)] {
            let r = score(chords, end: again.duration, chart: chart, shift: shift, bar: bar)
            print("  \(label == "mac" ? "mac    " : "mac 1키") in chart \(pct(r.inChart))  exact \(pct(r.exact))  found \(pct(r.found))  moves \(pct(r.moves))  slash \(r.slash.map(pct) ?? "  —")")
            for (k, v) in [("in", r.inChart), ("exact", r.exact), ("moves", r.moves), ("slash", r.slash ?? 0)] {
                appleSums["\(label).\(k)", default: []].append(v)
            }
        }
    }

    nonisolated(unsafe) static var appleSums: [String: [Double]] = [:]

    /// The 진행 suggested for the recording: on Music Understanding's
    /// sections and voice (from `<name>.ios.json`), and on this app's own
    /// bars alone, every part with its time.
    static func suggestForm(_ file: URL, ours: ChordFileAnalysis.Analysis, chart: [FormSuggestion.ChartSection]) {
        func line(_ s: FormSuggestion.Suggestion?) -> String {
            guard let s else { return "—" }
            return s.parts.map { p in
                let m = Int(p.range.lowerBound) / 60, sec = Int(p.range.lowerBound) % 60
                return "\(p.name)@\(m):\(String(format: "%02d", sec))"
            }.joined(separator: " ")
        }
        let json = file.deletingPathExtension().appendingPathExtension("ios.json")
        struct Output: Decodable {
            struct Chord: Decodable { let time: Double; let root: Int; let quality: String; let bass: Int? }
            let bars: [Double]; let chords: [Chord]; let sections: [[Double]]?; let vocals: [[Double]]?
        }
        guard let data = try? Data(contentsOf: json), let out = try? JSONDecoder().decode(Output.self, from: data) else { return }
        let chords = out.chords.compactMap { c in
            ChordQuality(rawValue: c.quality).map { SessionChord(chord: Chord(root: c.root, quality: $0, bass: c.bass), timestamp: c.time) }
        }
        let apple = FormSuggestion.suggest(chords: chords, bars: out.bars, duration: ours.duration,
                                           sections: (out.sections ?? []).map { $0[0]...$0[1] },
                                           vocals: (out.vocals ?? []).map { $0[0]...$0[1] })
        print("  진행(반복)  \(apple?.form.text ?? "—")")
        let vocals = (out.vocals ?? []).map { $0[0]...$0[1] }
        // Ours: our beats' chroma. Apple's: the same chroma summed on Music
        // Understanding's beats and bars.
        let guided = FormSuggestion.follow(beats: ours.beats, duration: ours.duration, vocals: vocals, chart: chart)
        print("  악보 섹션  \(chart.isEmpty ? "없음" : chart.map(\.label).joined(separator: " · "))")
        print("  진행(악보)  \(guided?.form.text ?? "—")")
        let both = FormSuggestion.follow(beats: ours.beats, duration: ours.duration,
                                         sections: (out.sections ?? []).map { $0[0]...$0[1] },
                                         vocals: vocals, chart: chart)
        print("  진행(합침)  \(both?.form.text ?? "—")")
        let words = readWords(file.deletingPathExtension().appendingPathExtension("lyrics.tsv"))
        let sung = words.isEmpty ? nil : FormSuggestion.follow(beats: ours.beats, duration: ours.duration,
                                                               vocals: vocals, words: words, chart: chart)
        if !words.isEmpty { print("  진행(가사)  \(sung?.form.text ?? "—")") }
        // The words alone saying where someone sang, as on a phone without
        // Music Understanding — the app's way (best on the bench).
        let sungAlone = words.isEmpty ? nil : FormSuggestion.follow(beats: ours.beats, duration: ours.duration,
                                                                    vocals: [], words: words, chart: chart)
        print("              \(line(both))")
        print("              \(line(guided))")
        if sung != nil { print("              \(line(sung))") }

        // Against the form actually sung, where one is known (<name>.form.txt,
        // from the lyrics): the share of the song each suggestion names with
        // the right kind of part — V, C, B, IT… — verse numbers aside.
        guard let truth = readForm(file.deletingPathExtension().appendingPathExtension("form.txt"),
                                   duration: ours.duration) else { return }
        print("  정답       \(truth.map(\.name).joined(separator: " "))")
        for (label, s) in [("반복", apple), ("악보", guided), ("합침", both), ("가사", sung), ("가사만", sungAlone)] {
            guard let s else { continue }
            let got = s.parts.map { ($0.name, $0.range) }
            let share = agreement(got, truth, duration: ours.duration)
            print("  일치(\(label))  \(pct(share))")
            formSums[label, default: []].append(share)
        }
    }

    nonisolated(unsafe) static var formSums: [String: [Double]] = [:]

    /// "I@0:00 V1@0:23 C@0:47 …", each part running to the next.
    static func readForm(_ url: URL, duration: Double) -> [(name: String, range: Range<Double>)]? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let marks: [(String, Double)] = text.split(whereSeparator: \.isWhitespace).compactMap { token in
            let bits = token.split(separator: "@")
            guard bits.count == 2 else { return nil }
            let clock = bits[1].split(separator: ":").compactMap { Double($0) }
            guard clock.count == 2 else { return nil }
            return (String(bits[0]), clock[0] * 60 + clock[1])
        }
        guard !marks.isEmpty else { return nil }
        return marks.enumerated().map { i, mark in
            (mark.0, mark.1..<(i + 1 < marks.count ? marks[i + 1].1 : duration))
        }
    }

    /// Seconds named with the same kind of part, over the song's length.
    static func agreement(_ got: [(String, ClosedRange<Double>)], _ truth: [(name: String, range: Range<Double>)],
                          duration: Double) -> Double {
        func kind(_ name: String) -> String { name.filter(\.isLetter) }
        var same = 0.0
        for g in got {
            for t in truth where kind(g.0) == kind(t.name) {
                same += max(0, min(g.1.upperBound, t.range.upperBound) - max(g.1.lowerBound, t.range.lowerBound))
            }
        }
        return duration > 0 ? same / duration : 0
    }
}
