//
//  annotate-charts.swift
//  SolaPraise
//
//  Charts as one PDF each, their chords inside as hidden annotations
//  (ChartAnnotations) — the file 작업실 brings in already read.
//
//  Reads a manifest, one chart a line: the PDF to write, its stamp id, the
//  catalog ids of its songs (comma-separated, may be empty), and its pages
//  as JSON —
//      out.pdf <TAB> chart-id <TAB> c0012,c0340 <TAB> [{"src": "page.jpg", "page": null,
//                                     "labels": "page.json", "name": "key"}, …]
//  `src` is an image or a PDF (`page` picks its page, from 0); `labels` is a
//  label file — `{"chords": [{"text": "G", "box": [x, y, w, h]}, …]}`,
//  normalised from the top left, the reader's training-label format — or
//  null for a page with no answer key. `name` goes into the stamp, so a
//  correction made on a device finds its way back to that label file.
//
//  An image goes in as it is — a JPEG's own bytes, a PNG losslessly — on
//  a page its size in pixels.
//
//  The manifest names the sources, so it is made and kept outside the
//  repository; this tool knows none of them.
//
//  Run:
//      swiftc -O -o /tmp/annotate-charts \
//          Sources/Sheet/ChartAnnotations.swift Tools/annotate-charts.swift
//      /tmp/annotate-charts manifest.tsv
//

import Foundation
import CoreGraphics
import ImageIO
import PDFKit

struct PageSpec: Decodable {
    let src: String
    let page: Int?
    let labels: String?
    let name: String
}

struct LabelFile: Decodable {
    struct Chord: Decodable {
        let text: String
        let box: [Double]
    }
    let chords: [Chord]?
}

/// One page of an image, the image drawn whole on a page its pixel size,
/// with the document it is in — kept open by the caller.
func imagePage(_ path: String) -> (PDFDocument, PDFPage)? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
    context.beginPDFPage(nil)
    context.draw(image, in: box)
    context.endPDFPage()
    context.closePDF()
    guard let document = PDFDocument(data: data as Data), let page = document.page(at: 0) else { return nil }
    return (document, page)
}

func chords(_ path: String?) -> [ChartAnnotations.Chord] {
    guard let path, let data = FileManager.default.contents(atPath: path),
          let file = try? JSONDecoder().decode(LabelFile.self, from: data) else { return [] }
    return (file.chords ?? []).compactMap { chord in
        let text = chord.text.trimmingCharacters(in: .whitespaces)
        // A chord has a letter: 「-3」 and the like are marks, not chords.
        guard chord.box.count == 4, text.contains(where: \.isLetter) else { return nil }
        return ChartAnnotations.Chord(text: text, box: CGRect(x: chord.box[0], y: chord.box[1],
                                                               width: chord.box[2], height: chord.box[3]))
    }
}

@main
enum AnnotateCharts {
    static func main() {
        guard CommandLine.arguments.count == 2,
              let manifest = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else {
            print("usage: annotate-charts manifest.tsv")
            exit(2)
        }

        var written = 0, answered = 0, chordCount = 0, failed = 0
        for line in manifest.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, let specs = try? JSONDecoder().decode([PageSpec].self, from: Data(fields[3].utf8)),
                  !specs.isEmpty else { failed += 1; continue }
            let document = PDFDocument()
            var anyChords = false
            // The documents the pages come from, open until the file is
            // written: a page copied out of a document already let go of
            // is written with no content — a white page.
            var sources: [PDFDocument] = []
            for spec in specs {
                let page: PDFPage?
                if spec.src.lowercased().hasSuffix(".pdf") {
                    let source = PDFDocument(url: URL(fileURLWithPath: spec.src))
                    source.map { sources.append($0) }
                    page = source?.page(at: spec.page ?? 0)?.copy() as? PDFPage
                } else if let (source, image) = imagePage(spec.src) {
                    sources.append(source)
                    page = image
                } else {
                    page = nil
                }
                guard let page else { continue }
                ChartAnnotations.clear(page)
                let bounds = page.bounds(for: .mediaBox)
                for chord in chords(spec.labels) {
                    page.addAnnotation(ChartAnnotations.hidden(chord, in: bounds))
                    chordCount += 1
                    anyChords = true
                }
                document.insert(page, at: document.pageCount)
            }
            guard document.pageCount > 0 else { failed += 1; print("no page: \(fields[0])"); continue }
            let songs = fields[2].split(separator: ",").map(String.init)
            ChartAnnotations.stamp(document, .init(id: fields[1], pages: specs.map(\.name),
                                                   songs: songs.isEmpty ? nil : songs))
            defer { sources.removeAll() }
            guard document.write(to: URL(fileURLWithPath: fields[0])) else { failed += 1; print("not written: \(fields[0])"); continue }
            written += 1
            if anyChords { answered += 1 }
        }
        print("\(written) PDFs, \(answered) with chords (\(chordCount) chords), \(failed) failed")
    }
}
