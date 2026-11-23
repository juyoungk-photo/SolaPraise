//
//  check-score-pdf.swift
//  SolaPraise
//
//  Checks that ScorePDF reads a PDF page by what the PDF says: draws PDFs
//  whose chords are set as text, and pages that carry pictures, and reads
//  them back.
//
//  - a lead sheet, chords in one font over lyrics in another: every chord,
//    in order, ♯ ♭ and a dash minor 「E-7」 spelled as the grammar spells
//    them, and not the 「A」 of a lyric;
//  - one font for chords and lyrics, in two columns whose lines share a
//    baseline: the chord lines of both columns and nothing else;
//  - a chord font whose words are a notation font's own glyphs,
//    「D¨(„ˆˆ2)」: not trusted (nil), so the page is read as pixels;
//  - a picture drawn at a known place and density, and a scan stored as a
//    stack of strips: one chart, where it was drawn, at its own pixels;
//  - a chord taken from the text gets a box an em high, where it stands.
//
//  WHY THIS EXISTS: every one of these is a string read out of a file,
//  and one read wrong looks like a chart with fewer chords — the stand
//  would quietly go back to reading pixels, or worse, keep a wrong chord.
//
//  Run:
//      swiftc -O -o /tmp/score-pdf \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift Packages/ScoreKit/Sources/ScoreKitReader/ScorePDF.swift \
//          Tools/check-score-pdf.swift
//      /tmp/score-pdf
//

import Foundation
import CoreGraphics
import CoreText
import PDFKit

@main
struct CheckScorePDF {
    static var failures = 0
    static func expect(_ ok: Bool, _ message: String) {
        if !ok { failures += 1; print("FAIL: \(message)") }
    }

    /// A page holds its document weakly: kept here while the check runs.
    static var documents: [PDFDocument] = []

    /// One page of a PDF, drawn by `body` on a letter page.
    static func page(_ body: (CGContext) -> Void) -> PDFPage {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        body(context)
        context.endPDFPage()
        context.closePDF()
        if let dump = ProcessInfo.processInfo.environment["SCOREPDF_DUMP"] {
            data.write(toFile: "\(dump)-\(documents.count).pdf", atomically: true)
        }
        documents.append(PDFDocument(data: data as Data)!)
        return documents.last!.page(at: 0)!
    }

    static func text(_ string: String, _ font: String, _ size: CGFloat, at point: CGPoint, in context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [.font: CTFontCreateWithName(font as CFString, size, nil)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    /// Words of a line set at their x positions.
    static func line(_ words: [(String, CGFloat)], _ font: String, y: CGFloat, in context: CGContext) {
        for (word, x) in words { text(word, font, 12, at: CGPoint(x: x, y: y), in: context) }
    }

    static func image(width: Int, height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func main() {
        // A lead sheet: chords bold over lyrics.
        let lead = page { c in
            line([("G", 72), ("C/E", 160), ("D", 260)], "Helvetica-Bold", y: 700, in: c)
            line([("Morning", 72), ("comes,", 130), ("the", 180), ("bread", 205), ("is", 245), ("baked", 260)], "Times-Roman", y: 685, in: c)
            line([("E-7", 72), ("F♯m7", 160), ("B♭", 260)], "Helvetica-Bold", y: 650, in: c)
            line([("A", 72), ("table", 84), ("stands", 125), ("by", 170), ("the", 185), ("door", 205)], "Times-Roman", y: 635, in: c)
            line([("Verse", 72), ("1", 105)], "Helvetica-Bold", y: 740, in: c)
        }
        let leadChords = ScorePDF.textChords(on: lead)
        expect(leadChords?.map(\.original) == ["G", "C/E", "D", "Em7", "F#m7", "Bb"],
               "lead sheet: \(leadChords?.map(\.original) ?? ["nil"])")

        // One font for both, two columns: a chord line of the left column
        // on the baseline of a lyric line of the right one.
        let columns = page { c in
            line([("G", 72), ("C", 150)], "Helvetica", y: 700, in: c)
            line([("I", 330), ("walk", 337), ("to", 367), ("town", 382)], "Helvetica", y: 700, in: c)
            line([("All", 72), ("the", 92), ("roads", 112), ("I", 145), ("take", 153)], "Helvetica", y: 685, in: c)
            line([("D", 330), ("Em", 400)], "Helvetica", y: 685, in: c)
            line([("A", 72), ("lamp", 84), ("is", 116), ("lit", 130)], "Helvetica", y: 640, in: c)
            line([("Am", 330), ("G/B", 380), ("x2", 430)], "Helvetica", y: 640, in: c)
            line([("Am", 330), ("I", 350), ("late", 357)], "Helvetica", y: 625, in: c)
        }
        let columnChords = ScorePDF.textChords(on: columns)
        expect(columnChords.map { Set($0.map(\.original)) } == ["G", "C", "D", "Em", "Am", "G/B"]
               && columnChords?.count == 6,
               "two columns: \(columnChords?.map(\.original) ?? ["nil"])")

        // A notation font's own glyphs for D(add2): no trust in the page.
        let garbled = page { c in
            line([("D¨(„ˆˆ2)", 72), ("G", 160), ("A", 220), ("D", 280)], "Helvetica-Bold", y: 700, in: c)
            line([("Rain", 72), ("on", 120), ("the", 140), ("roof", 165), ("tonight", 195)], "Times-Roman", y: 685, in: c)
        }
        expect(ScorePDF.textChords(on: garbled) == nil, "garbled chord font: read as text")

        // A picture: 1200 × 1600 px drawn 300 × 400 pt, 30 pt in and 50 up.
        let pictured = page { c in c.draw(image(width: 1200, height: 1600), in: CGRect(x: 30, y: 50, width: 300, height: 400)) }
        let pictures = ScorePDF.charts(ScorePDF.pictures(on: pictured))
        let want = CGRect(x: 30.0 / 612, y: (792 - 450) / 792.0, width: 300.0 / 612, height: 400.0 / 792)
        expect(pictures.count == 1 && abs(pictures[0].pixelsPerPoint - 4) < 0.01
               && abs(pictures[0].rect.minX - want.minX) < 0.002 && abs(pictures[0].rect.minY - want.minY) < 0.002
               && abs(pictures[0].rect.width - want.width) < 0.002 && abs(pictures[0].rect.height - want.height) < 0.002,
               "picture: \(pictures.map { ($0.rect, $0.pixelsPerPoint) })")

        // A scan as twenty strips, each a fortieth of the page: one chart.
        let strips = page { c in
            for k in 0..<20 { c.draw(image(width: 2550, height: 165), in: CGRect(x: 0, y: CGFloat(k) * 39.6, width: 612, height: 39.6)) }
        }
        let stripCharts = ScorePDF.charts(ScorePDF.pictures(on: strips))
        expect(stripCharts.count == 1 && (stripCharts.first?.rect.height ?? 0) > 0.99,
               "strips: \(stripCharts.map(\.rect))")

        // From the text, with no reading of pixels: boxes an em high, on the chord.
        let shown = ScorePDF.render(lead, scale: 2)
        let read = ScorePDF.chords(on: lead, shown: shown)
        let em = 12.0 / 792
        expect(read.source == .text && read.found.count == 6, "lead sheet read from \(read.source.rawValue), \(read.found.count) chords")
        if let g = read.found.first {
            expect(abs(g.box.height - em) < em * 0.1, "box height \(g.box.height), em \(em)")
            // 「G」 at x 72, baseline 700: its ink starts at the letter, an em up.
            expect(abs(g.box.minX - 72.0 / 612) < 0.004 && g.box.minY < (792 - 700) / 792.0 - em * 0.6
                   && g.box.maxY > (792 - 700) / 792.0, "box \(g.box)")
        }

        // Spelling: a dash minor, a triangle, and a word left alone.
        let spellings = ["E-7": "Em7", "Bb-7/F": "Bbm7/F", "(A-)": "(Am)", "CΔ7": "Cmaj7", "A-men": "A-men", "G": "G",
                         "G7-9": "G7b9", "Bø7": "Bm7b5"]
        for (written, spelled) in spellings {
            expect(ScorePDF.spelledChord(written) == spelled, "\(written) spelled \(ScorePDF.spelledChord(written))")
        }

        if failures == 0 { print("ok — text chords, columns, garbled fonts, pictures and strips read as the PDF says") }
        exit(failures == 0 ? 0 : 1)
    }
}
