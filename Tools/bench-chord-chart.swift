//
//  bench-chord-chart.swift
//  SolaPraise
//
//  Scores the 코드표 — a real chart read as chords over words — against
//  ground truth written by hand, in its three parts, each on its own:
//
//  1. LYRICS: the syllables read under each staff, verse by verse, against
//     the printed line (gt-lyrics). Edit distance over syllables.
//  2. LINES: where the 코드표 breaks its lines and spaces its words, against
//     the lines a singer would read (gt-chordpro): breaks found, breaks
//     inside a word, words spaced right; and lines too wide for a phone.
//  3. CHORDS: each chord over the syllable it is played on (gt-chordpro),
//     right syllable and right name.
//
//  WHY THIS EXISTS: the 코드표 was taken down (2026-10-29) because all
//  three went wrong on the team's charts while the drawn pages of the
//  checks passed. It goes back up only on numbers from real charts.
//
//  Layout of the directory (nothing from it is ever committed — the
//  charts and their words are copyrighted):
//      <dir>/<name>.jpg|png|pdf
//      <dir>/gt-lyrics/<name>.txt     one printed lyric line per line,
//                                     staff by staff, verse by verse;
//                                     spaces ignored
//      <dir>/gt-chordpro/<name>.txt   the song as it should read: one
//                                     line per phrase, words spaced,
//                                     [chord] before the syllable it is
//                                     played on, a [chord] with nothing
//                                     after it for a chord over no word;
//                                     verses in the order the 코드표 shows
//                                     them, the chorus written once;
//                                     blank lines and #comments ignored
//
//  Run:
//      swiftc -O -o /tmp/benchchart \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift \
//          Packages/ScoreKit/Sources/ScoreKitReader/ScoreChart.swift Packages/ScoreKit/Sources/ScoreKitCore/LyricSpacing.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordProSheet.swift \
//          Tools/bench-chord-chart.swift
//      /tmp/benchchart <dir> [name …]     (-v prints each 코드표 and every miss)
//

import Foundation
import AppKit
import PDFKit

@main
struct BenchChordChart {

    /// One sung place of the song: a syllable ("" for a chord over none),
    /// the chord played on it, and whether a word or a line starts there.
    struct Token {
        var syllable: String
        var chord: String?
        var wordStart: Bool
        var lineStart: Bool
        /// Truth only: a line may break here, or not (「|」 in the file).
        var mayBreak = false
    }

    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        let verbose = args.contains("-v")
        args.removeAll { $0 == "-v" }
        guard let dir = args.first else { print("usage: benchchart <dir> [name …] [-v]"); exit(2) }
        let only = Set(args.dropFirst())
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir + "/gt-lyrics")) ?? [])
            .filter { $0.hasSuffix(".txt") }.map { String($0.dropLast(4)) }.sorted()
            .filter { only.isEmpty || only.contains($0) }
        guard !names.isEmpty else { print("no gt-lyrics/*.txt in \(dir)"); exit(2) }
        // CHART_STACK_DUMP=<dir>: each page's stacked lyric lines as a PNG.
        let dump = ProcessInfo.processInfo.environment["CHART_STACK_DUMP"]
        var current = ""
        if let dump {
            ScoreChart.stackRead = { image in
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dump)/\(current).png"))
            }
        }

        var sum = (lyricLen: 0, lyricErr: 0, breaks: 0, breaksFound: 0, breaksOut: 0, midWord: 0, offPhrase: 0,
                   spaces: 0, spacesRight: 0, spacesOut: 0, lines: 0, wide: 0,
                   chords: 0, placed: 0, named: 0, extra: 0, seconds: 0.0)
        print("name      lyrics      breaks(found/out/mid/off)  spaces(right/gt/out)  wide   chords(placed/named/gt, extra)   read")
        for name in names {
            guard let image = loadImage(dir, name),
                  let gtLyrics = try? String(contentsOfFile: "\(dir)/gt-lyrics/\(name).txt", encoding: .utf8)
            else { print("\(name): cannot load"); continue }
            current = name
            let t0 = Date()
            let found = ScoreRecognition.chords(in: image)
            let t1 = Date()
            let systems = ScoreChart.read(image, chords: found.map { ScoreChart.ChordMark(id: $0.id, box: $0.box) })
            let readSeconds = Date().timeIntervalSince(t1)
            _ = t0
            let names = Dictionary(found.map { ($0.id, $0.original) }, uniquingKeysWith: { a, _ in a })
            let song = ChordProSheet.song(systems: systems, chord: { names[$0] }, width: phoneWidth, measure: width)

            // 1. Lyrics, printed line by printed line.
            let printed = systems.flatMap { system in
                (0..<max(system.verses, 0)).map { verse in
                    system.bars.flatMap(\.cells).map { verse < $0.syllables.count ? $0.syllables[verse] : "" }.joined()
                }
            }.map(normalised).filter { !$0.isEmpty }
            let truthLines = gtLyrics.split(separator: "\n").map { normalised(String($0)) }.filter { !$0.isEmpty }
            let (lyricErr, lyricLen, lyricMisses) = lyricScore(truth: truthLines, read: printed)

            var line = String(format: "%-8@ %5.1f%%", name as NSString, 100 * (1 - Double(lyricErr) / Double(max(lyricLen, 1))))
            sum.lyricLen += lyricLen; sum.lyricErr += lyricErr; sum.seconds += readSeconds

            let out = tokens(song)
            let lineCount = song.sections.reduce(0) { $0 + $1.lines.count }
            let wide = song.sections.flatMap(\.lines).filter { width($0.words) > phoneWidth }.count
            sum.lines += lineCount; sum.wide += wide

            if let gtText = try? String(contentsOfFile: "\(dir)/gt-chordpro/\(name).txt", encoding: .utf8) {
                let truth = parse(gtText)
                let pairs = align(truth, out)
                var outFor = [Int?](repeating: nil, count: truth.count)
                for (t, o) in pairs { outFor[t] = o }
                var gtFor = [Int?](repeating: nil, count: out.count)
                for (t, o) in pairs { gtFor[o] = t }

                // 2. Lines and words.
                let breaks = truth.indices.filter { $0 > 0 && truth[$0].lineStart }
                let breaksFound = breaks.filter { outFor[$0].map { out[$0].lineStart } ?? false }.count
                let outBreaks = out.indices.filter { $0 > 0 && out[$0].lineStart }
                // A break inside a word; and one between words where the
                // sense does not break.
                var midWord = 0, offPhrase = 0
                var breakMisses: [String] = []
                for o in outBreaks {
                    guard let t = gtFor[o], !truth[t].syllable.isEmpty else { continue }
                    if !truth[t].wordStart { midWord += 1; breakMisses.append("break inside a word at \(context(truth, t))") }
                    else if !truth[t].lineStart && !truth[t].mayBreak {
                        offPhrase += 1
                        breakMisses.append("break off the phrase at \(context(truth, t))")
                    }
                }
                for t in breaks where !(outFor[t].map { out[$0].lineStart } ?? false) {
                    breakMisses.append("no break at \(context(truth, t))")
                }
                let spaces = truth.indices.filter { truth[$0].wordStart && !truth[$0].lineStart && !truth[$0].syllable.isEmpty }
                let spacesRight = spaces.filter { t in outFor[t].map { out[$0].wordStart || out[$0].lineStart } ?? false }.count
                let outSpaces = out.indices.filter { out[$0].wordStart && !out[$0].lineStart && !out[$0].syllable.isEmpty }.count

                // 3. Chords. A chord the truth puts over a held note (no
                // syllable) is right on the syllable either side of it, and
                // one on a syllable is right on a held note just before it.
                var misses: [String] = []
                let chorded = truth.indices.filter { truth[$0].chord != nil }
                var placed = 0, named = 0
                var used = Set<Int>()
                for t in chorded {
                    var candidates: [Int] = []
                    if let o = outFor[t] { candidates.append(o) }
                    if truth[t].syllable.isEmpty {
                        if t + 1 < truth.count, truth[t + 1].chord == nil, let o = outFor[t + 1] { candidates.append(o) }
                        if t > 0, truth[t - 1].chord == nil, let o = outFor[t - 1] { candidates.append(o) }
                    } else if let o = outFor[t], o > 0, out[o - 1].syllable.isEmpty {
                        candidates.append(o - 1)
                    }
                    let want = truth[t].chord!
                    let hits = candidates.filter { out[$0].chord != nil && !used.contains($0) }
                    if let o = hits.first(where: { same(out[$0].chord!, want) }) ?? hits.first {
                        used.insert(o)
                        placed += 1
                        if same(out[o].chord!, want) { named += 1 }
                        else { misses.append("\(want) read \(out[o].chord!) at \(context(truth, t))") }
                    } else {
                        misses.append("\(want) not on \(context(truth, t))  — out: \(outFor[t].map { context(out, $0) } ?? "—")")
                    }
                }
                let extra = out.indices.filter { out[$0].chord != nil && !used.contains($0) }
                for o in extra { misses.append("extra \(out[o].chord!) at \(context(out, o))") }

                line += String(format: "   %3d/%3d %3d out %2d mid %2d off   %3d/%3d %3d out   %2d/%2d   %3d/%3d/%3d  %2d extra",
                               breaksFound, breaks.count, outBreaks.count, midWord, offPhrase,
                               spacesRight, spaces.count, outSpaces, wide, lineCount,
                               placed, named, chorded.count, extra.count)
                sum.breaks += breaks.count; sum.breaksFound += breaksFound; sum.breaksOut += outBreaks.count
                sum.midWord += midWord; sum.offPhrase += offPhrase; sum.spaces += spaces.count; sum.spacesRight += spacesRight
                sum.spacesOut += outSpaces
                sum.chords += chorded.count; sum.placed += placed; sum.named += named; sum.extra += extra.count
                print(line + String(format: "   %.1fs", readSeconds))
                if verbose {
                    for miss in lyricMisses { print("           " + miss) }
                    for miss in breakMisses { print("           " + miss) }
                    for miss in misses { print("           " + miss) }
                }
            } else {
                line += String(format: "   (no gt-chordpro)                                            %2d/%2d", wide, lineCount)
                print(line + String(format: "   %.1fs", readSeconds))
                if verbose { for miss in lyricMisses { print("           " + miss) } }
            }
            if verbose { print(ChordProSheet.text(song).split(separator: "\n").map { "         | " + $0 }.joined(separator: "\n")) }
        }
        print(String(format: "\ntotal    %5.1f%%   breaks %d/%d found, %d out, %d mid-word, %d off-phrase   spaces %d/%d (%d out)   wide %d/%d   chords %d placed, %d named of %d, %d extra   %.1fs",
                     100 * (1 - Double(sum.lyricErr) / Double(max(sum.lyricLen, 1))),
                     sum.breaksFound, sum.breaks, sum.breaksOut, sum.midWord, sum.offPhrase,
                     sum.spacesRight, sum.spaces, sum.spacesOut, sum.wide, sum.lines,
                     sum.placed, sum.named, sum.chords, sum.extra, sum.seconds))
    }

    // MARK: - Lyrics

    /// Syllables only: no spaces, brackets, dashes or numbers.
    static func normalised(_ text: String) -> String {
        String(text.filter { $0.isLetter })
    }

    /// Each printed line paired with the read line nearest it, best pairs
    /// first; a printed line nothing was read for counts whole.
    static func lyricScore(truth: [String], read: [String]) -> (Int, Int, [String]) {
        var pairs: [(Int, Int, Int)] = []
        for (t, want) in truth.enumerated() {
            for (r, got) in read.enumerated() {
                pairs.append((t, r, distance(Array(want), Array(got))))
            }
        }
        pairs.sort { Double($0.2) / Double(max(truth[$0.0].count, 1)) < Double($1.2) / Double(max(truth[$1.0].count, 1)) }
        var usedT = Set<Int>(), usedR = Set<Int>(), err = 0
        var misses: [String] = []
        for (t, r, d) in pairs where !usedT.contains(t) && !usedR.contains(r) && d < truth[t].count {
            usedT.insert(t); usedR.insert(r); err += d
            if d > 0 { misses.append("lyric line \(t + 1): \(d) wrong (\(read[r].count) read, \(truth[t].count) printed)") }
        }
        for t in truth.indices where !usedT.contains(t) {
            err += truth[t].count
            misses.append("lyric line \(t + 1): not read")
        }
        return (err, truth.reduce(0) { $0 + $1.count }, misses)
    }

    static func distance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in 1...b.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count]
    }

    // MARK: - The 코드표 as tokens

    static func tokens(_ song: ChordProSheet.Song) -> [Token] {
        var out: [Token] = []
        for section in song.sections {
            for line in section.lines {
                var lineStart = true
                for word in line.words {
                    var wordStart = true
                    for piece in word.pieces {
                        let syllables = piece.text.filter { !$0.isWhitespace }.map(String.init)
                        if syllables.isEmpty {
                            out.append(Token(syllable: "", chord: piece.chord, wordStart: true, lineStart: lineStart))
                            lineStart = false
                            wordStart = true
                            continue
                        }
                        for (k, syllable) in syllables.enumerated() {
                            out.append(Token(syllable: syllable, chord: k == 0 ? piece.chord : nil,
                                             wordStart: wordStart, lineStart: lineStart))
                            wordStart = false
                            lineStart = false
                        }
                    }
                }
            }
        }
        return out
    }

    /// The hand-written 코드표: 「[G]주님 사[D]랑」 per line.
    static func parse(_ text: String) -> [Token] {
        var out: [Token] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("{") else { continue }
            var lineStart = true, wordStart = true, mayBreak = false
            var pending: String?
            var i = line.startIndex
            func flushChord() {
                if let chord = pending {
                    out.append(Token(syllable: "", chord: chord, wordStart: true, lineStart: lineStart, mayBreak: mayBreak))
                    mayBreak = false
                    lineStart = false
                    pending = nil
                }
            }
            while i < line.endIndex {
                let c = line[i]
                if c == "[" {
                    flushChord()
                    let close = line[i...].firstIndex(of: "]") ?? line.endIndex
                    pending = String(line[line.index(after: i)..<close])
                    i = close < line.endIndex ? line.index(after: close) : close
                    continue
                }
                if c == "|" {
                    flushChord()
                    mayBreak = true
                    wordStart = true
                } else if c.isWhitespace {
                    flushChord()
                    wordStart = true
                } else if c.isLetter {
                    out.append(Token(syllable: String(c), chord: pending, wordStart: wordStart, lineStart: lineStart,
                                     mayBreak: mayBreak))
                    mayBreak = false
                    pending = nil
                    wordStart = false
                    lineStart = false
                }
                i = line.index(after: i)
            }
            flushChord()
        }
        return out
    }

    /// Truth and reading lined up syllable by syllable (edit distance);
    /// the pairs that line up.
    static func align(_ a: [Token], _ b: [Token]) -> [(Int, Int)] {
        let n = a.count, m = b.count
        var cost = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { cost[i][0] = i }
        for j in 0...m { cost[0][j] = j }
        if n > 0 && m > 0 {
            for i in 1...n {
                for j in 1...m {
                    let sub = a[i - 1].syllable == b[j - 1].syllable ? 0 : (a[i - 1].syllable.isEmpty || b[j - 1].syllable.isEmpty ? 2 : 1)
                    cost[i][j] = min(cost[i - 1][j] + 1, cost[i][j - 1] + 1, cost[i - 1][j - 1] + sub)
                }
            }
        }
        var pairs: [(Int, Int)] = []
        var i = n, j = m
        while i > 0 && j > 0 {
            let sub = a[i - 1].syllable == b[j - 1].syllable ? 0 : (a[i - 1].syllable.isEmpty || b[j - 1].syllable.isEmpty ? 2 : 1)
            if cost[i][j] == cost[i - 1][j - 1] + sub {
                if sub < 2 { pairs.append((i - 1, j - 1)) }
                i -= 1; j -= 1
            } else if cost[i][j] == cost[i - 1][j] + 1 {
                i -= 1
            } else {
                j -= 1
            }
        }
        return pairs.reversed()
    }

    static func context(_ tokens: [Token], _ index: Int) -> String {
        let from = max(0, index - 3), to = min(tokens.count, index + 4)
        return (from..<to).map { k in
            (k == index ? "▸" : "") + (tokens[k].chord.map { "[\($0)]" } ?? "") + (tokens[k].syllable.isEmpty ? "·" : tokens[k].syllable)
        }.joined()
    }

    static func same(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            s.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
                .replacingOccurrences(of: " ", with: "")
        }
        return norm(a) == norm(b)
    }

    // MARK: - Width, as ScoreChartView lays a line out on a phone

    /// An iPhone 17's width less the 코드표's margins.
    static let phoneWidth: CGFloat = 402 - 32

    static func width(_ words: [ChordProSheet.Word]) -> CGFloat {
        let line = ChordProSheet.Line(words: words, system: 0)
        let lyric = NSFont.systemFont(ofSize: 18)
        let chordFont = NSFont.systemFont(ofSize: 19, weight: .bold)
        let gap: CGFloat = 9
        func measure(_ text: String, _ font: NSFont) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        var total: CGFloat = 0
        for (w, word) in line.words.enumerated() {
            for (p, piece) in word.pieces.enumerated() {
                let words = line.isInstrumental ? 0 : measure(piece.text, lyric)
                var pieceWidth = words
                if let chord = piece.chord {
                    let needed = measure(chord, chordFont) + 6
                    pieceWidth = max(words, p == word.pieces.count - 1 ? needed - gap : needed)
                }
                total += pieceWidth
            }
            if w < line.words.count - 1 { total += gap }
        }
        return total
    }

    static func loadImage(_ dir: String, _ name: String) -> CGImage? {
        for ext in ["jpg", "jpeg", "png", "pdf"] {
            let path = "\(dir)/\(name).\(ext)"
            guard FileManager.default.fileExists(atPath: path) else { continue }
            if ext == "pdf" {
                guard let doc = PDFDocument(url: URL(fileURLWithPath: path)), let page = doc.page(at: 0) else { return nil }
                let bounds = page.bounds(for: .mediaBox)
                let scale = 2000 / max(bounds.width, bounds.height)
                let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
                let image = NSImage(size: size)
                image.lockFocus()
                NSColor.white.setFill(); NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
                let ctx = NSGraphicsContext.current!.cgContext
                ctx.scaleBy(x: scale, y: scale)
                page.draw(with: .mediaBox, to: ctx)
                image.unlockFocus()
                return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            return NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return nil
    }
}
