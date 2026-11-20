//
//  check-chart-writer.swift
//  SolaPraise
//
//  The archive's PDF writer (ChartWriter, run by Tools/annotate-charts.swift)
//  on invented pages: a PDF taken whole names its pages one by one, a page
//  picked out of one keeps its own name, the stamp carries the songs, and
//  a chart missing a page is not written at all — the archive must not
//  keep a chart stamped with a page it lacks, or record it as written.
//
//  Run:
//      swiftc -O -o /tmp/check-chart-writer \
//          Sources/Sheet/ChartAnnotations.swift Tools/ChartWriter.swift Tools/check-chart-writer.swift
//      /tmp/check-chart-writer
//

import Foundation
import CoreGraphics
import PDFKit

@main
enum CheckChartWriter {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    static func main() {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("check-chart-writer-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = { (name: String) in folder.appendingPathComponent(name).path }

        // A three-page PDF, blank pages of a printed page's size.
        let three = PDFDocument()
        for index in 0..<3 {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
            three.insert(page, at: index)
        }
        expect(three.write(to: URL(fileURLWithPath: path("three.pdf"))), "the invented PDF written")
        // A label file for a picked page.
        let labels = #"{"chords": [{"text": "G", "box": [0.1, 0.1, 0.05, 0.02]}, {"text": "-3", "box": [0.2, 0.1, 0.05, 0.02]}]}"#
        try? labels.write(toFile: path("p2.json"), atomically: true, encoding: .utf8)

        func line(_ out: String, _ songs: String, _ specs: String) -> Substring {
            Substring("\(path(out))\tchart/\(out)\t\(songs)\t\(specs)")
        }
        func stamp(_ out: String) -> (Int, ChartAnnotations.Stamp?) {
            guard let document = PDFDocument(url: URL(fileURLWithPath: path(out))) else { return (0, nil) }
            return (document.pageCount, ChartAnnotations.stamp(of: document))
        }

        // Whole: every page, named page by page.
        let whole = ChartWriter.write(line("whole.pdf", "c0001,c0002",
            #"[{"src": "\#(path("three.pdf"))", "page": null, "labels": null, "name": "x/three.pdf"}]"#))
        expect(whole == .written(path("whole.pdf"), chords: 0), "a whole PDF written: \(whole)")
        let (count, wholeStamp) = stamp("whole.pdf")
        expect(count == 3, "all three pages in: \(count)")
        expect(wholeStamp?.pages == ["x/three.pdf#p1", "x/three.pdf#p2", "x/three.pdf#p3"],
               "each page named: \(String(describing: wholeStamp?.pages))")
        expect(wholeStamp?.songs == ["c0001", "c0002"], "the songs in the stamp: \(String(describing: wholeStamp?.songs))")
        expect(wholeStamp?.id == "chart/whole.pdf", "the chart id in the stamp")

        // Picked: one page, its label file's chords (a mark without a letter left out).
        let picked = ChartWriter.write(line("picked.pdf", "",
            #"[{"src": "\#(path("three.pdf"))", "page": 1, "labels": "\#(path("p2.json"))", "name": "x/p2.json"}]"#))
        expect(picked == .written(path("picked.pdf"), chords: 1), "a picked page written with its one chord: \(picked)")
        let (pickedCount, pickedStamp) = stamp("picked.pdf")
        expect(pickedCount == 1 && pickedStamp?.pages == ["x/p2.json"], "one page, its own name: \(pickedCount) \(String(describing: pickedStamp?.pages))")
        expect(pickedStamp?.songs == nil, "no songs, none in the stamp")
        if let document = PDFDocument(url: URL(fileURLWithPath: path("picked.pdf"))) {
            let read = ChartAnnotations.chords(in: document)
            expect(read?.first?.map(\.text) == ["G"], "the chord read back from the file: \(String(describing: read))")
        }

        // Missing: a page that cannot be read fails the chart; nothing is written.
        let missing = ChartWriter.write(line("missing.pdf", "c0003",
            #"[{"src": "\#(path("three.pdf"))", "page": 0, "labels": null, "name": "x/three.pdf#p1"}, {"src": "\#(path("gone.png"))", "page": null, "labels": null, "name": "x/gone.png"}]"#))
        if case .failed(let why) = missing {
            expect(why.contains("x/gone.png"), "the missing page named: \(why)")
        } else {
            expect(false, "a chart missing a page is a failure: \(missing)")
        }
        expect(!FileManager.default.fileExists(atPath: path("missing.pdf")), "and no file is left for it")

        // A page past the end of its PDF is missing too.
        let past = ChartWriter.write(line("past.pdf", "",
            #"[{"src": "\#(path("three.pdf"))", "page": 7, "labels": null, "name": "x/three.pdf#p8"}]"#))
        if case .failed = past {} else { expect(false, "a page past the end fails: \(past)") }

        // A line that is not a chart.
        if case .failed = ChartWriter.write("only\ttwo") {} else { expect(false, "a broken line fails") }

        if failures == 0 {
            print("all chart writer checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
