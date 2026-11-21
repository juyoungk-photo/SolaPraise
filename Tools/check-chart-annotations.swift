//
//  check-chart-annotations.swift
//  SolaPraise
//
//  A chart's chords written into its PDF (ChartAnnotations) and read back
//  from the saved file: the text, the place, hidden or shown. If PDFKit
//  stopped keeping the hidden flag or the author, a chart brought into
//  작업실 would show its answers as white patches, or start unread —
//  silently. So it is run, not assumed.
//
//  Run:
//      swiftc -O -o /tmp/check-chart-annotations \
//          Sources/Sheet/ChartAnnotations.swift Tools/check-chart-annotations.swift
//      /tmp/check-chart-annotations
//

import Foundation
import CoreGraphics
import PDFKit
import AppKit

@main
enum CheckChartAnnotations {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    static func close(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat = 0.001) -> Bool {
        abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
            && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
    }

    static func main() {
        // A two-page chart, as a blank PDF of a printed page's size.
        let document = PDFDocument()
        for index in 0..<2 {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 773, height: 1093), for: .mediaBox)
            document.insert(page, at: index)
        }
        let read = [ChartAnnotations.Chord(text: "G", box: CGRect(x: 0.10, y: 0.12, width: 0.02, height: 0.025)),
                    ChartAnnotations.Chord(text: "Dmaj7/F#", box: CGRect(x: 0.40, y: 0.12, width: 0.08, height: 0.025)),
                    ChartAnnotations.Chord(text: "(Am)", box: CGRect(x: 0.20, y: 0.30, width: 0.04, height: 0.025))]
        let fixed = ChartAnnotations.Chord(text: "Em7", box: CGRect(x: 0.60, y: 0.30, width: 0.04, height: 0.025),
                                           corrected: true)
        let first = document.page(at: 0)!
        let bounds = first.bounds(for: .mediaBox)
        for chord in read { first.addAnnotation(ChartAnnotations.hidden(chord, in: bounds)) }
        first.addAnnotation(ChartAnnotations.shown(fixed, in: bounds))
        // Someone else's note on the page is not a chord of ours.
        let note = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .freeText,
                                 withProperties: nil)
        note.contents = "A"
        note.userName = "Someone"
        first.addAnnotation(note)

        let stamp = ChartAnnotations.Stamp(id: "post-12", pages: ["post-12-img01", "post-12-img02"], songs: ["c0012"])
        ChartAnnotations.stamp(document, stamp)

        guard let data = document.dataRepresentation(), let saved = PDFDocument(data: data) else {
            print("FAIL: the PDF was not written or not read back"); exit(1)
        }
        guard let pages = ChartAnnotations.chords(in: saved) else {
            print("FAIL: no chords read back from the saved file"); exit(1)
        }
        expect(pages.count == 2, "one list a page")
        expect(pages[1].isEmpty, "a page with none has none")
        let back = pages[0]
        expect(back.count == 4, "four chords of ours, the other author's note left out: \(back.map(\.text))")
        for chord in read {
            let match = back.first { $0.text == chord.text }
            expect(match != nil, "\(chord.text) read back")
            if let match {
                expect(!match.corrected, "\(chord.text) stays hidden: \(match)")
                expect(close(match.box, chord.box), "\(chord.text) in its place: \(match.box) vs \(chord.box)")
            }
        }
        if let match = back.first(where: { $0.text == "Em7" }) {
            expect(match.corrected, "a shown chord reads as corrected")
            expect(close(match.box, fixed.box), "the shown patch's margin taken off: \(match.box) vs \(fixed.box)")
        } else {
            expect(false, "the corrected chord read back")
        }
        expect(back.map(\.text) == ["G", "Dmaj7/F#", "(Am)", "Em7"], "top to bottom, left to right: \(back.map(\.text))")
        // Hidden in the saved file — other PDF apps show the clean page.
        let annotations = saved.page(at: 0)!.annotations.filter { $0.userName == ChartAnnotations.author }
        expect(annotations.filter { !$0.shouldDisplay }.count == 3, "three hidden in the saved file")
        expect(annotations.filter { !$0.shouldPrint }.count == 3, "and left out of print")
        // Hidden even to a viewer that ignores NoView: the Hidden bit is in
        // the file, and nothing would be painted if it were drawn anyway.
        let raw = String(decoding: data, as: UTF8.self)
        let pattern = try! NSRegularExpression(pattern: #"/F\s+(\d+)"#)
        let flags = pattern.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)).compactMap {
            Range($0.range(at: 1), in: raw).flatMap { Int(raw[$0]) }
        }
        expect(flags.filter { $0 & 2 != 0 }.count == 3, "the Hidden bit written for each hidden chord: \(flags)")
        let thumbnail = saved.page(at: 0)!.thumbnail(of: CGSize(width: 773, height: 1093), for: .mediaBox)
        var yellow = 0
        if let cg = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let pixels = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(pixels) {
            let step = cg.bitsPerPixel / 8
            for y in stride(from: 0, to: cg.height, by: 2) {
                for x in stride(from: 0, to: cg.width, by: 2) {
                    let i = y * cg.bytesPerRow + x * step
                    let (r, g, b) = (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
                    if r > 200 && g > 200 && b < 120 { yellow += 1 }
                }
            }
        }
        expect(yellow == 0, "no yellow box drawn where a hidden chord is: \(yellow) pixels")

        // Where it came from survives the file.
        expect(ChartAnnotations.stamp(of: saved) == stamp, "the stamp read back: \(String(describing: ChartAnnotations.stamp(of: saved)))")

        // Cleared, the page is as printed; the other author's note stays.
        let page = saved.page(at: 0)!
        ChartAnnotations.clear(page)
        expect(ChartAnnotations.chords(on: page).isEmpty, "none of ours left after clearing")
        expect(page.annotations.count == 1, "someone else's note kept")

        // A chart with no chords of ours is read as usual.
        let plain = PDFDocument()
        plain.insert(PDFPage(), at: 0)
        expect(ChartAnnotations.chords(in: PDFDocument(data: plain.dataRepresentation()!)!) == nil,
               "a plain chart has no chords of ours")

        // Brought into 작업실, off the main thread as LocalScores does it:
        // the chords and stamp kept, the file as printed.
        var brought: ChartAnnotations.Brought?
        let worker = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            brought = ChartAnnotations.brought(data)
            worker.signal()
        }
        worker.wait()
        if let brought, let kept = PDFDocument(data: brought.data) {
            expect(brought.pages?.first?.map(\.text) == ["G", "Dmaj7/F#", "(Am)", "Em7"],
                   "brought: the chords read: \(String(describing: brought.pages?.first?.map(\.text)))")
            expect(brought.pages?.first?.last?.corrected == true, "brought: the correction kept as one")
            expect(brought.stamp == stamp, "brought: the stamp read")
            expect(kept.pageCount == 2, "brought: both pages kept")
            expect(ChartAnnotations.chords(in: kept) == nil, "brought: the kept file has none of ours")
            expect(kept.page(at: 0)!.annotations.count == 1, "brought: someone else's note kept")
        } else {
            expect(false, "a chart with chords brought in")
        }
        let plainData = plain.dataRepresentation()!
        expect(ChartAnnotations.brought(plainData)?.data == plainData, "a plain chart kept byte for byte")
        expect(ChartAnnotations.brought(plainData)?.pages == nil, "and nothing seeded from it")
        expect(ChartAnnotations.brought(Data("not a pdf".utf8)) == nil, "data that is not a PDF is not brought")

        if failures == 0 {
            print("all chart annotation checks passed")
        } else {
            print("\(failures) failure(s)"); exit(1)
        }
    }
}
