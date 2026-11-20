//
//  check-chart-corrections.swift
//  SolaPraise
//
//  Chords corrected on a device become reviews of the right answer keys
//  (ChartCorrections), from the files as the app writes them: a 작업실
//  index with a stamped chart, its ScoreEditStore file with a dragged, a
//  corrected and an added chord; and from a 교정본 PDF. A wrong page or a
//  lost offset would put a correction on the wrong page's key — silently.
//
//  Run:
//      swiftc -O -o /tmp/check-chart-corrections Sources/Sheet/ChartAnnotations.swift \
//          Tools/ChartCorrections.swift Tools/check-chart-corrections.swift
//      /tmp/check-chart-corrections
//

import Foundation
import CoreGraphics
import PDFKit

@main
enum CheckChartCorrections {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    // The app's own shapes, encoded as the app encodes them.
    struct Item: Encodable {
        let id: UUID; let file: String; let title: String; let addedAt: Date
        let stamp: ChartAnnotations.Stamp?
    }
    struct Chord: Encodable {
        var id = UUID(); var original: String; var box: CGRect; var offset: CGSize = .zero
        var userAdded = false; var corrected: Bool?
    }
    struct Saved: Encodable {
        var pages: [[Chord]]; var edited: Bool; var version: Int?; var marksCorrections: Bool? = true
        var correctedAt: Date?; var imported: Bool?
    }

    static func main() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stamped = Item(id: UUID(), file: "a.pdf", title: "가나다 (C 원키)", addedAt: now,
                           stamp: .init(id: "blog/12", pages: ["keys/p-1.json", "images/12/img02.png"]))
        let readOnly = Item(id: UUID(), file: "b.pdf", title: "라마바", addedAt: now,
                            stamp: .init(id: "blog/13", pages: ["keys/p-3.json"]))
        let photo = Item(id: UUID(), file: "c.jpg", title: "사진 악보", addedAt: now, stamp: nil)
        let index = try! JSONEncoder().encode([stamped, readOnly, photo])

        let corrected = Saved(pages: [
            [Chord(original: "C", box: CGRect(x: 0.1, y: 0.2, width: 0.02, height: 0.02)),
             Chord(original: "Am7", box: CGRect(x: 0.3, y: 0.2, width: 0.04, height: 0.02),
                   offset: CGSize(width: 0.01, height: -0.005), corrected: true)],
            [Chord(original: "G/B", box: CGRect(x: 0.5, y: 0.6, width: 0.04, height: 0.02), userAdded: true)]
        ], edited: true, version: 25, correctedAt: now, imported: true)
        let untouched = Saved(pages: [[Chord(original: "D", box: CGRect(x: 0.1, y: 0.1, width: 0.02, height: 0.02))]],
                              edited: false, version: 25, imported: true)
        var files: [String: Data] = [:]
        files[ChartCorrections.editFile(for: decode(stamped))] = try! JSONEncoder().encode(corrected)
        files[ChartCorrections.editFile(for: decode(readOnly))] = try! JSONEncoder().encode(untouched)

        let (reviews, notes) = ChartCorrections.fromDevice(index: index, edits: { files[$0] }, now: now)
        expect(notes.isEmpty, "no notes: \(notes)")
        expect(reviews.count == 2, "one review a page of the corrected chart, none for the one only read: \(reviews.map(\.source))")
        expect(reviews.map(\.source) == ["keys/p-1.json", "images/12/img02.png"], "each page to its own key")
        if reviews.count == 2 {
            let first = reviews[0].chords
            expect(first.count == 2 && first[0].corrected == nil && first[1].corrected == true, "the corrected chord marked")
            expect(first[1].box == [0.31, 0.195, 0.04, 0.02], "the drag kept in its place: \(first[1].box)")
            expect(reviews[1].chords.first?.added == true, "a chord added by hand marked")
            expect(reviews.allSatisfy { $0.chart == "blog/12" && $0.from == "device" }, "the chart and where it came from")
        }

        // A page count that no longer fits is left, said so.
        let short = Saved(pages: [[]], edited: true, version: 25, imported: true)
        files[ChartCorrections.editFile(for: decode(stamped))] = try! JSONEncoder().encode(short)
        let mismatch = ChartCorrections.fromDevice(index: index, edits: { files[$0] }, now: now)
        expect(mismatch.reviews.isEmpty && mismatch.notes.count == 1, "pages that do not fit are not written: \(mismatch.notes)")

        // Out of a 교정본 PDF: the stamp and a shown (corrected) chord.
        let document = PDFDocument()
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 600, height: 800), for: .mediaBox)
        document.insert(page, at: 0)
        let bounds = page.bounds(for: .mediaBox)
        page.addAnnotation(ChartAnnotations.hidden(.init(text: "E", box: CGRect(x: 0.1, y: 0.1, width: 0.02, height: 0.02)), in: bounds))
        page.addAnnotation(ChartAnnotations.shown(.init(text: "F#m", box: CGRect(x: 0.4, y: 0.1, width: 0.04, height: 0.02),
                                                        corrected: true), in: bounds))
        ChartAnnotations.stamp(document, .init(id: "book/7", pages: ["keys/b-7.json"]))
        let fromPDF = ChartCorrections.fromPDF(PDFDocument(data: document.dataRepresentation()!)!, now: now)
        expect(fromPDF.count == 1 && fromPDF.first?.source == "keys/b-7.json" && fromPDF.first?.from == "pdf",
               "a 교정본 PDF's page to its key: \(fromPDF.map(\.source))")
        expect(fromPDF.first?.chords.map(\.text) == ["E", "F#m"]
               && fromPDF.first?.chords.last?.corrected == true, "its chords, the corrected one marked")
        // An answered PDF nobody corrected is no review.
        let plain = PDFDocument()
        let quiet = PDFPage()
        plain.insert(quiet, at: 0)
        quiet.addAnnotation(ChartAnnotations.hidden(.init(text: "E", box: CGRect(x: 0.1, y: 0.1, width: 0.02, height: 0.02)),
                                                    in: quiet.bounds(for: .mediaBox)))
        ChartAnnotations.stamp(plain, .init(id: "book/8", pages: ["keys/b-8.json"]))
        expect(ChartCorrections.fromPDF(PDFDocument(data: plain.dataRepresentation()!)!, now: now).isEmpty,
               "no correction, no review")

        // Where reviews go: the key's own path, a PDF page made a name.
        let root = URL(fileURLWithPath: "/r")
        expect(ChartCorrections.path(for: "keys/p-1.json", under: root).path == "/r/keys/p-1.json", "a key's review beside its path")
        expect(ChartCorrections.path(for: "pdfs/a.pdf#p2", under: root).path == "/r/pdfs/a.pdf-p2.json", "a PDF page's review")

        if failures == 0 {
            print("all chart correction checks passed")
        } else {
            print("\(failures) failure(s)"); exit(1)
        }
    }

    static func decode(_ item: Item) -> ChartCorrections.Item {
        try! JSONDecoder().decode(ChartCorrections.Item.self, from: JSONEncoder().encode(item))
    }
}
