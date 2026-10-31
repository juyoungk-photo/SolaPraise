//
//  bench-lyrics.swift
//  SolaPraise
//
//  The lyric readers on real charts: the voted reader the 코드표 used
//  (ScoreChart.lyricWords, 15–51 Vision calls a page) against the stacked
//  one (ScoreLyrics.read, one call) — how long each takes, how many
//  syllables each finds, and, where a chart's lyrics have been written
//  down by hand, how many of them each got right.
//
//  WHY THIS EXISTS: a lyric reader that gets worse fails silently — the
//  page looks read, a syllable here and there is wrong — and the stacked
//  reader was chosen for speed on the promise that it reads as well. This
//  is where that promise is checked, before and after any change to
//  either reader.
//
//  Layout of the directory (nothing from it is ever committed — the
//  charts and their words are copyrighted):
//      <dir>/<name>.jpg|png            the chart
//      <dir>/gt-lyrics/<name>.txt      optional: its lyric lines as sung,
//                                      top to bottom, left to right
//
//  Scored on Hangul only, in reading order: the syllables of the truth
//  matched in order by the reading (longest common subsequence) are
//  right; what else the reading holds is extra.
//
//  Run:
//      swiftc -O -o /tmp/benchlyrics \
//          Sources/Chords/ScoreChordText.swift Sources/Chords/ScoreRecognition.swift Sources/Chords/ChordGlyphs.swift \
//          Sources/Chords/ScoreChart.swift Sources/Chords/ScoreLyrics.swift Tools/bench-lyrics.swift
//      /tmp/benchlyrics <dir> [name …]          (-v prints every line)
//

import Foundation
import AppKit

@main
struct BenchLyrics {
    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        let verbose = args.contains("-v")
        args.removeAll { $0 == "-v" }
        guard let dir = args.first else { print("usage: benchlyrics <dir> [name …] [-v]"); exit(2) }
        let only = Set(args.dropFirst())
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { $0.hasSuffix(".jpg") || $0.hasSuffix(".png") }
            .map { ($0 as NSString).deletingPathExtension }.sorted()
            .filter { only.isEmpty || only.contains($0) }
        guard !names.isEmpty else { print("no charts in \(dir)"); exit(2) }

        var totals = (voted: Score(), stacked: Score())
        print("chart          voted: s   found right extra | stacked: s   found right extra")
        for name in names {
            guard let image = load(dir, name) else { print("\(name): cannot load"); continue }
            let staves = ScoreRecognition.staves(in: image).map(\.staff)
            let truth = (try? String(contentsOfFile: "\(dir)/gt-lyrics/\(name).txt", encoding: .utf8))
                .map { hangul($0) }

            var t0 = Date()
            let votedLines = ScoreChart.verseLines(ScoreChart.lyricWords(in: image, staves: staves))
                .map { $0.map(\.text).joined(separator: " ") }
            let votedTime = Date().timeIntervalSince(t0)
            t0 = Date()
            let stackedLines = ScoreLyrics.read(image, staves: staves).map { $0.words.map(\.text).joined(separator: " ") }
            let stackedTime = Date().timeIntervalSince(t0)

            let voted = Score(seconds: votedTime, read: hangul(votedLines.joined()), truth: truth)
            let stacked = Score(seconds: stackedTime, read: hangul(stackedLines.joined()), truth: truth)
            totals.voted.add(voted)
            totals.stacked.add(stacked)
            print(name.padding(toLength: 14, withPad: " ", startingAt: 0) + " " + voted.row + " | " + stacked.row)
            if verbose {
                print("  voted:");   votedLines.forEach { print("    " + $0) }
                print("  stacked:"); stackedLines.forEach { print("    " + $0) }
            }
        }
        print("TOTAL".padding(toLength: 14, withPad: " ", startingAt: 0) + " " + totals.voted.row + " | " + totals.stacked.row)
    }

    struct Score {
        var seconds = 0.0
        var found = 0
        var right: Int? = nil
        var extra: Int? = nil

        init() {}
        init(seconds: Double, read: [Character], truth: [Character]?) {
            self.seconds = seconds
            found = read.count
            if let truth {
                let common = lcs(read, truth)
                right = common
                extra = read.count - common
            }
        }

        mutating func add(_ other: Score) {
            seconds += other.seconds
            found += other.found
            if let r = other.right { right = (right ?? 0) + r }
            if let e = other.extra { extra = (extra ?? 0) + e }
        }

        var row: String {
            String(format: "%6.2f %6d", seconds, found)
                + (right.map { String(format: " %5d", $0) } ?? "     -")
                + (extra.map { String(format: " %5d", $0) } ?? "     -")
        }
    }

    static func hangul(_ text: String) -> [Character] {
        text.filter { $0.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) } }.map { $0 }
    }

    static func lcs(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var current = [Int](repeating: 0, count: b.count + 1)
            for (j, y) in b.enumerated() {
                current[j + 1] = x == y ? previous[j] + 1 : max(previous[j + 1], current[j])
            }
            previous = current
        }
        return previous[b.count]
    }

    static func load(_ dir: String, _ name: String) -> CGImage? {
        for ext in ["jpg", "png"] {
            if let image = NSImage(contentsOfFile: "\(dir)/\(name).\(ext)")?
                .cgImage(forProposedRect: nil, context: nil, hints: nil) { return image }
        }
        return nil
    }
}
