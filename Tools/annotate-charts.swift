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
//  `src` is an image or a PDF (`page` picks its page, from 0; null takes
//  every page, named `name#p1`, `name#p2`, …); `labels` is a label file — `{"chords": [{"text": "G", "box": [x, y, w, h]}, …]}`,
//  normalised from the top left, the reader's training-label format — or
//  null for a page with no answer key. `name` goes into the stamp, so a
//  correction made on a device finds its way back to that label file.
//
//  An image goes in as it is — a JPEG's own bytes, a PNG losslessly — on
//  a page its size in pixels.
//
//  A chart with a page that cannot be read is not written: half a chart
//  would be stamped with every page's name. Each file written is printed
//  as `written<TAB>path`, so the caller records only those; the exit is 1
//  when any chart failed.
//
//  The manifest names the sources, so it is made and kept outside the
//  repository; this tool knows none of them.
//
//  The writing itself is ChartWriter.swift, which
//  Tools/check-chart-writer.swift runs on invented pages.
//
//  Run:
//      swiftc -O -o /tmp/annotate-charts \
//          Sources/Sheet/ChartAnnotations.swift Tools/ChartWriter.swift Tools/annotate-charts.swift
//      /tmp/annotate-charts manifest.tsv
//

import Foundation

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
            switch ChartWriter.write(line) {
            case .written(let path, let chords):
                written += 1
                chordCount += chords
                if chords > 0 { answered += 1 }
                print("written\t\(path)")
            case .failed(let why):
                failed += 1
                print(why)
            }
        }
        print("\(written) PDFs, \(answered) with chords (\(chordCount) chords), \(failed) failed")
        if failed > 0 { exit(1) }
    }
}
