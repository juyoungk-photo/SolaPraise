//
//  check-score-lyrics.swift
//  SolaPraise
//
//  Draws a score page — staves, chords over them, lyric lines under them,
//  syllable by syllable at known places — then runs the lyric reader
//  (ScoreLyrics, on the 코드표's ScoreChart.lyricWords) on it and checks what comes back: each line's
//  words, and where each syllable was found.
//
//  WHY THIS EXISTS: a lyric reader fails silently. A page read with a
//  line missing, or every box a little off, looks read; 가사 고치기 then
//  draws the reading over the wrong syllables, and a correction made on
//  one is laid on its neighbour. The boxes are checked as hard as the
//  words, since the reading is put back on the page from one picture of
//  all the lines stacked — one slip in that mapping moves every word.
//
//  The words are made up — never a song's real lyrics.
//
//  Run:
//      swiftc -O -o /tmp/scorelyrics \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift \
//          Packages/ScoreKit/Sources/ScoreKitReader/ScoreChart.swift Sources/Chords/ScoreLyrics.swift Tools/check-score-lyrics.swift
//      /tmp/scorelyrics
//

import Foundation
import AppKit
import CoreGraphics

@main
struct CheckScoreLyrics {
    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok {
            let text = detail()
            if !text.isEmpty { print("       \(text)") }
            failures += 1
        }
    }

    /// A syllable as drawn: its text and its centre, in pixels.
    struct Drawn { let text: String; let center: CGPoint }

    static let width = 1190, height = 1684

    /// Three staves, chords above, and under them lines of syllables
    /// spaced as a hymnal spaces them — one under each note. The second
    /// staff has two verses; a dash after a syllable holds it.
    static func page() -> (CGImage, [[Drawn]], [(String, CGFloat, CGFloat)])? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        let lyricFont = NSFont.systemFont(ofSize: 30)
        let chordFont = NSFont(name: "Times New Roman", size: 28) ?? NSFont.systemFont(ofSize: 28)
        func draw(_ text: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont) -> CGSize {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
            return (text as NSString).size(withAttributes: attributes)
        }
        ("새 노래 연습" as NSString).draw(at: CGPoint(x: 460, y: 60),
                                       withAttributes: [.font: NSFont.boldSystemFont(ofSize: 40), .foregroundColor: NSColor.black])

        let staves: [(chords: [(String, CGFloat)], verses: [String])] = [
            ([("G", 150), ("D/F#", 430), ("Em", 700), ("C", 960)], ["하 늘 아 래 노 래 하 며 함 께 걸 어 가 네"]),
            ([("Am7", 150), ("D", 480), ("G", 760)], ["1.바 람 불 어 오 는 언 덕 넘 어 서",
                                                    "2.들 꽃 피 어 나 는 길 을 따 라 서"]),
            ([("C", 150), ("D", 520), ("G", 900)], ["새 아 침 밝 아 오 네 하 - 늘 높 이"]),
        ]
        var lines: [[Drawn]] = []
        var chords: [(String, CGFloat, CGFloat)] = []
        var top: CGFloat = 260
        for staff in staves {
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(1.4)
            for line in 0..<5 {
                let y = top + CGFloat(line) * 16
                context.move(to: CGPoint(x: 90, y: y)); context.addLine(to: CGPoint(x: 1110, y: y))
            }
            for x in [CGFloat(90), 400, 700, 1110] {
                context.move(to: CGPoint(x: x, y: top)); context.addLine(to: CGPoint(x: x, y: top + 64))
            }
            context.strokePath()
            for x in stride(from: CGFloat(160), to: 1080, by: 64) {
                context.fillEllipse(in: CGRect(x: x, y: top + 26, width: 15, height: 11))
            }
            for (chord, x) in staff.chords {
                _ = draw(chord, x, top - 50, chordFont)
                chords.append((chord, x, top - 50))
            }
            for (verse, text) in staff.verses.enumerated() {
                let y = top + 96 + CGFloat(verse) * 46
                var drawn: [Drawn] = []
                var x: CGFloat = 150
                for token in text.split(separator: " ").map(String.init) {
                    // A verse number goes before the first syllable, not as one.
                    var syllable = token
                    if let number = token.range(of: #"^\d+\."#, options: .regularExpression) {
                        _ = draw(String(token[number]), x - 34, y, lyricFont)
                        syllable.removeSubrange(number)
                    }
                    let size = draw(syllable, x, y, lyricFont)
                    if syllable != "-" {
                        drawn.append(Drawn(text: syllable, center: CGPoint(x: x + size.width / 2, y: y + size.height / 2)))
                    }
                    x += 64
                }
                lines.append(drawn)
            }
            top += 420
        }
        return context.makeImage().map { ($0, lines, chords) }
    }

    static func main() {
        guard let (image, drawn, chords) = page() else { check("page renders", false); exit(1) }
        let staves = ScoreRecognition.staves(in: image).map(\.staff)
        check("three staves found", staves.count == 3, "found \(staves.count)")

        let started = Date()
        let lines = ScoreLyrics.read(image, staves: staves)
        let seconds = Date().timeIntervalSince(started)
        print(String(format: "read in %.2f s:", seconds), lines.map { $0.words.map(\.text).joined() })

        check("every lyric line is read, and nothing else", lines.count == drawn.count,
              "\(lines.count) lines for \(drawn.count) drawn")
        for (index, line) in drawn.enumerated() where lines.indices.contains(index) {
            let want = line.map(\.text).joined(), got = lines[index].words.map(\.text).joined()
            check("line \(index + 1) reads 「\(want)」", got == want, "got 「\(got)」")
            // Each syllable where it was drawn: a correction is laid on the
            // box, and the 코드표 hangs chords on it.
            var off: [String] = []
            for (syllable, word) in zip(line, lines[index].words) where syllable.text == word.text {
                let x = word.box.midX * CGFloat(width), y = word.box.midY * CGFloat(height)
                // As tall as its print (30 pt type), not as its line or two.
                let tall = word.box.height * CGFloat(height)
                if abs(x - syllable.center.x) > 12 || abs(y - syllable.center.y) > 12 || tall < 15 || tall > 36 {
                    off.append("\(word.text) at \(Int(x)),\(Int(y)) (\(Int(tall)) tall) for \(Int(syllable.center.x)),\(Int(syllable.center.y))")
                }
            }
            check("line \(index + 1): each syllable's box is where it was drawn", off.isEmpty, off.joined(separator: "; "))
            // The card drawn over a syllable: on its ink, closer than the
            // reading's box — a correction a few points off its print reads
            // as a different line of type.
            var inkOff: [String] = []
            for (k, (syllable, word)) in zip(line, lines[index].words).enumerated() where syllable.text == word.text {
                let ink = lines[index].ink(k)
                let x = ink.midX * CGFloat(width), y = ink.midY * CGFloat(height), tall = ink.height * CGFloat(height)
                if abs(x - syllable.center.x) > 5 || abs(y - syllable.center.y) > 5 || tall < 18 || tall > 30 {
                    inkOff.append("\(word.text) at \(Int(x)),\(Int(y)) (\(Int(tall)) tall) for \(Int(syllable.center.x)),\(Int(syllable.center.y))")
                }
            }
            check("line \(index + 1): each card sits on its syllable's ink", inkOff.isEmpty, inkOff.joined(separator: "; "))
            // A line's band holds its words.
            check("line \(index + 1): its band holds it",
                  lines[index].words.allSatisfy { $0.box.midY > lines[index].band.minY && $0.box.midY < lines[index].band.maxY })
        }
        if let last = lines.last {
            let held = last.words.filter(\.held).map(\.text)
            check("the syllable before a dash is held, and only it", held == ["하"], "got \(held)")
        }
        check("no chord is read as a lyric",
              !lines.flatMap(\.words).contains { ScoreChart.isChordSymbol($0.text) || !ScoreChart.isKorean($0.text) })

        // The 코드표 laid out from this reading rather than its own.
        let marks = chords.map { chord in
            ScoreChart.ChordMark(id: UUID(), box: CGRect(x: chord.1 / CGFloat(width), y: chord.2 / CGFloat(height),
                                                         width: 40 / CGFloat(width), height: 30 / CGFloat(height)))
        }
        let chart = ScoreChart.read(image, chords: marks, words: lines.flatMap(\.words))
        let sung = chart.map { system in
            (0..<system.verses).map { verse in
                system.bars.flatMap(\.cells).map { $0.syllables.indices.contains(verse) ? $0.syllables[verse] : "" }.joined()
            }
        }
        let verses = drawn.map { $0.map(\.text).joined() }
        check("the 코드표 reads the same verses from it",
              sung == [[verses[0]], [verses[1], verses[2]], [verses[3]]], "got \(sung)")

        // Kept as it is read: a page's reading goes to disk and back.
        let page = ScoreLyrics.Page(lines: lines)
        let back = (try? JSONEncoder().encode(page)).flatMap { try? JSONDecoder().decode(ScoreLyrics.Page.self, from: $0) }
        check("a reading is kept and read back unchanged", back == page)

        print(failures == 0 ? "all \(drawn.count) lines read where drawn" : "\(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
