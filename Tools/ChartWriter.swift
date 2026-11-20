//
//  ChartWriter.swift
//  SolaPraise
//
//  One chart of a manifest line written as one PDF, its chords inside as
//  hidden annotations and its stamp in the document (ChartAnnotations) —
//  the core of Tools/annotate-charts.swift, apart so that
//  Tools/check-chart-writer.swift can run it on invented pages.
//
//  A line: the PDF to write, its stamp id, its songs' catalog ids
//  (comma-separated, may be empty) and its pages as JSON. A page whose
//  source cannot be read fails the whole chart, and nothing is written: a
//  chart missing a page would still be stamped with every page's name. A
//  PDF source with `page` null goes in whole, its pages named `name#p1`,
//  `name#p2`, …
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

enum ChartWriter {
    enum Outcome: Equatable {
        case written(String, chords: Int)
        case failed(String)
    }

    static func write(_ line: Substring) -> Outcome {
        let fields = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 4, let specs = try? JSONDecoder().decode([PageSpec].self, from: Data(fields[3].utf8)),
              !specs.isEmpty else { return .failed("unreadable line: \(line.prefix(80))") }
        var chordCount = 0
        let document = PDFDocument()
        var names: [String] = [], missing: [String] = []
        // The documents the pages come from, open until the file is
        // written: a page copied out of a document already let go of
        // is written with no content — a white page.
        var sources: [PDFDocument] = []
        func add(_ page: PDFPage, labels: String?, name: String) {
            ChartAnnotations.clear(page)
            let bounds = page.bounds(for: .mediaBox)
            for chord in chords(labels) {
                page.addAnnotation(ChartAnnotations.hidden(chord, in: bounds))
                chordCount += 1
            }
            document.insert(page, at: document.pageCount)
            names.append(name)
        }
        for spec in specs {
            if spec.src.lowercased().hasSuffix(".pdf") {
                guard let source = PDFDocument(url: URL(fileURLWithPath: spec.src)), source.pageCount > 0 else {
                    missing.append(spec.name); continue
                }
                sources.append(source)
                if let index = spec.page {
                    guard let page = source.page(at: index)?.copy() as? PDFPage else { missing.append(spec.name); continue }
                    add(page, labels: spec.labels, name: spec.name)
                } else {
                    for index in 0..<source.pageCount {
                        guard let page = source.page(at: index)?.copy() as? PDFPage else {
                            missing.append("\(spec.name)#p\(index + 1)"); continue
                        }
                        add(page, labels: source.pageCount == 1 ? spec.labels : nil, name: "\(spec.name)#p\(index + 1)")
                    }
                }
            } else if let (source, image) = imagePage(spec.src) {
                sources.append(source)
                add(image, labels: spec.labels, name: spec.name)
            } else {
                missing.append(spec.name)
            }
        }
        guard missing.isEmpty, document.pageCount > 0 else {
            return .failed("page missing: \(fields[0]) (\(missing.joined(separator: ", ")))")
        }
        let songs = fields[2].split(separator: ",").map(String.init)
        ChartAnnotations.stamp(document, .init(id: fields[1], pages: names,
                                               songs: songs.isEmpty ? nil : songs))
        defer { sources.removeAll() }
        guard document.write(to: URL(fileURLWithPath: fields[0])) else { return .failed("not written: \(fields[0])") }
        return .written(fields[0], chords: chordCount)
    }
}
