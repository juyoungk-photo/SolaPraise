//
//  ChartCorrections.swift
//  SolaPraise
//
//  Chords corrected on a device, back to the answer key they correct.
//
//  A chart brought into 작업실 from an answered PDF carries a stamp
//  (ChartAnnotations.Stamp): which answer-key file each of its pages came
//  from. Corrected on the stand, its chords are kept in ScoreEditStore. Read
//  off the device — or out of a 교정본 PDF someone exported — each page
//  becomes a review of that answer key: every chord as the stand ended with
//  it, the hand-corrected and hand-added ones marked.
//
//  Reviews are written beside the answer keys, never over them
//  (`<root>/<the key's path>.json`): the key stays what it was, and
//  whatever builds from the keys takes a review first.
//
//  Shared by Tools/collect-chart-corrections.swift and
//  Tools/check-chart-corrections.swift. Mac only (PDFKit).
//

import Foundation
import CoreGraphics
import PDFKit

enum ChartCorrections {

    /// One page's review.
    struct Review: Codable, Equatable {
        struct Chord: Codable, Equatable {
            var text: String
            /// Normalised, from the top left: x, y, width, height.
            var box: [Double]
            var corrected: Bool?
            var added: Bool?
        }
        var chords: [Chord]
        /// The answer key it reviews, as the stamp names it.
        var source: String
        /// The chart's stamp id.
        var chart: String
        /// 「device」 or 「pdf」.
        var from: String
        var updated: String
    }

    // What the app keeps, as far as this reads it: LocalScores' index.json
    // and ScoreEditStore's files.
    struct Item: Decodable {
        let id: UUID
        let title: String
        let stamp: ChartAnnotations.Stamp?
    }

    struct Saved: Decodable {
        let pages: [[DeviceChord]]
        let edited: Bool
    }

    struct DeviceChord: Decodable {
        let original: String
        let box: CGRect
        let offset: CGSize?
        let userAdded: Bool?
        let corrected: Bool?
    }

    /// ScoreEditStore's file name for a chart: its stand id made safe.
    static func editFile(for item: Item) -> String {
        "local-\(item.id.uuidString)".replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_",
                                                           options: .regularExpression) + ".json"
    }

    static func stampDate(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// The reviews a device's 작업실 gives: a page of each stamped chart
    /// someone corrected there by hand. A chart only read, or brought in and
    /// left alone, has nothing to say.
    static func fromDevice(index: Data, edits: (String) -> Data?, now: Date) -> (reviews: [Review], notes: [String]) {
        guard let items = try? JSONDecoder().decode([Item].self, from: index) else {
            return ([], ["작업실 목록(index.json)을 읽지 못했습니다"])
        }
        var reviews: [Review] = [], notes: [String] = []
        for item in items {
            guard let stamp = item.stamp else { continue }
            guard let data = edits(editFile(for: item)),
                  let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.edited else { continue }
            guard saved.pages.count == stamp.pages.count else {
                notes.append("\(item.title): 쪽 수가 달라 건너뜀 (\(saved.pages.count) ≠ \(stamp.pages.count))")
                continue
            }
            for (page, name) in zip(saved.pages, stamp.pages) {
                let chords = page.map { chord -> Review.Chord in
                    let placed = chord.box.offsetBy(dx: chord.offset?.width ?? 0, dy: chord.offset?.height ?? 0)
                    return Review.Chord(text: chord.original,
                                        box: [placed.minX, placed.minY, placed.width, placed.height].map(round4),
                                        corrected: chord.corrected == true ? true : nil,
                                        added: chord.userAdded == true ? true : nil)
                }
                reviews.append(Review(chords: chords, source: name, chart: stamp.id, from: "device",
                                      updated: stampDate(now)))
            }
        }
        return (reviews, notes)
    }

    /// The reviews in a PDF: a stamped chart with at least one corrected
    /// chord in it — what 「교정본 PDF」 exports.
    static func fromPDF(_ document: PDFDocument, now: Date) -> [Review] {
        guard let stamp = ChartAnnotations.stamp(of: document),
              let pages = ChartAnnotations.chords(in: document), pages.count == stamp.pages.count,
              pages.joined().contains(where: \.corrected) else { return [] }
        return zip(pages, stamp.pages).map { page, name in
            Review(chords: page.map {
                       Review.Chord(text: $0.text,
                                    box: [$0.box.minX, $0.box.minY, $0.box.width, $0.box.height].map(round4),
                                    corrected: $0.corrected ? true : nil, added: nil)
                   },
                   source: name, chart: stamp.id, from: "pdf", updated: stampDate(now))
        }
    }

    /// Where a review of `name` is kept under `root`: the key's own path,
    /// a page of a PDF (「…pdf#p2」) as 「…pdf-p2」, always .json.
    static func path(for name: String, under root: URL) -> URL {
        var relative = name.replacingOccurrences(of: "#", with: "-")
        if !relative.hasSuffix(".json") { relative += ".json" }
        return root.appendingPathComponent(relative)
    }

    private static func round4(_ value: CGFloat) -> Double { (Double(value) * 10_000).rounded() / 10_000 }
}
