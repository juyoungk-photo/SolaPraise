//
//  collect-chart-corrections.swift
//  SolaPraise
//
//  Writes reviews of the answer keys from chords corrected on a device
//  (ChartCorrections): from a folder pulled off the device, or from 교정본
//  PDFs. Tools/pull-chart-corrections.sh pulls the folder and runs this.
//
//  Run:
//      swiftc -O -o /tmp/collect-chart-corrections Sources/Sheet/ChartAnnotations.swift \
//          Tools/ChartCorrections.swift Tools/collect-chart-corrections.swift
//      /tmp/collect-chart-corrections <reviews-root> --device <pulled folder>
//      /tmp/collect-chart-corrections <reviews-root> chart.pdf …
//
//  The pulled folder holds `Scores/index.json` and `ScoreEdits/` as the app
//  keeps them.
//

import Foundation
import PDFKit

@main
enum CollectChartCorrections {
    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2 else {
            print("usage: collect-chart-corrections <reviews-root> (--device <folder> | <pdf>…)")
            exit(2)
        }
        let root = URL(fileURLWithPath: args.removeFirst())
        var reviews: [ChartCorrections.Review] = []
        var notes: [String] = []
        if args.first == "--device", args.count == 2 {
            let folder = URL(fileURLWithPath: args[1])
            guard let index = FileManager.default.contents(atPath: folder.appendingPathComponent("Scores/index.json").path) else {
                print("no Scores/index.json in \(folder.path) — nothing brought into 작업실 there")
                exit(0)
            }
            let edits = folder.appendingPathComponent("ScoreEdits")
            let found = ChartCorrections.fromDevice(index: index, edits: {
                FileManager.default.contents(atPath: edits.appendingPathComponent($0).path)
            }, now: Date())
            reviews = found.reviews
            notes = found.notes
        } else {
            for path in args {
                guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else { notes.append("열 수 없음: \(path)"); continue }
                let found = ChartCorrections.fromPDF(document, now: Date())
                if found.isEmpty { notes.append("고친 코드 없음 또는 출처 표지 없음: \((path as NSString).lastPathComponent)") }
                reviews += found
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var written = 0
        for review in reviews {
            let url = ChartCorrections.path(for: review.source, under: root)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try encoder.encode(review).write(to: url, options: .atomic)
                written += 1
                let corrected = review.chords.filter { $0.corrected == true || $0.added == true }.count
                print("검토본 \(review.source): 코드 \(review.chords.count)개, 고친 것 \(corrected)개")
            } catch {
                notes.append("쓰지 못함: \(url.path) — \(error.localizedDescription)")
            }
        }
        for note in notes { print("· \(note)") }
        print("\(written) page reviews written under \(root.path)")
    }
}
