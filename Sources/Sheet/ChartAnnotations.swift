//
//  ChartAnnotations.swift
//  SolaPraise
//
//  A chart's chords inside the chart's own PDF, as standard annotations:
//  one file that any PDF app opens as the chart, and this app opens with
//  its chords already read.
//
//  Each chord is a FreeText annotation at its place, its text the chord as
//  printed, written by 「SolaPraise」:
//  - hidden: the chord as read, or as an answer key gives it. Other PDF
//    apps show the clean page.
//  - shown: a chord corrected by hand, drawn over the printed one — what
//    「교정본 PDF」 has always exported.
//  The same split XFDF makes (XFDF.swift): what someone changed is shown,
//  the rest of the reading is kept hidden.
//
//  WHY ONE FILE: charts collected for the chord reader come with answers
//  (the reader's training labels). Brought into 작업실 together, the stand
//  starts from them instead of reading again — and a chart exported from
//  one device, chords and corrections in it, opens the same on another.
//
//  PDFKit and CoreGraphics only, so a Mac tool writes the same files
//  (Tools/annotate-charts.swift) and Tools/check-chart-annotations.swift
//  runs it.
//

import Foundation
import CoreGraphics
import PDFKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

enum ChartAnnotations {

    /// Who wrote the annotation: only this app's are read back.
    static let author = "SolaPraise"

    struct Chord: Equatable {
        var text: String
        /// Normalised page coordinates, origin top-left — ScoreChord.box.
        var box: CGRect
        /// Corrected by hand: shown, as 「교정본 PDF」 draws it.
        var corrected = false
    }

    /// A shown chord's patch is a little larger than the chord, to cover
    /// the printed one; reading it back takes the margin off.
    static let shownMargin = CGSize(width: 2, height: 1)

    /// The annotation's rectangle in the page's own coordinates (points,
    /// origin bottom-left).
    static func rect(for box: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX + box.minX * bounds.width,
               y: bounds.maxY - box.maxY * bounds.height,
               width: box.width * bounds.width, height: box.height * bounds.height)
    }

    static func box(for rect: CGRect, in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGRect(x: (rect.minX - bounds.minX) / bounds.width,
                      y: (bounds.maxY - rect.maxY) / bounds.height,
                      width: rect.width / bounds.width, height: rect.height / bounds.height)
    }

    /// A chord as read: hidden, and left out of print.
    ///
    /// Hidden twice over. PDFKit's shouldDisplay writes only NoView (/F 32),
    /// and some viewers — the Files app's previews among them — draw the
    /// annotation anyway, in FreeText's default yellow: so the Hidden bit is
    /// set too, and the box and its text are clear.
    static func hidden(_ chord: Chord, in bounds: CGRect) -> PDFAnnotation {
        let annotation = PDFAnnotation(bounds: rect(for: chord.box, in: bounds), forType: .freeText,
                                       withProperties: nil)
        annotation.contents = chord.text
        annotation.userName = author
        annotation.shouldDisplay = false
        annotation.shouldPrint = false
        annotation.color = .clear
        annotation.fontColor = .clear
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        annotation.setValue(hiddenFlags, forAnnotationKey: .flags)
        return annotation
    }

    /// Hidden (2) and NoView (32), not Print (4).
    static let hiddenFlags = 2 | 32

    /// A corrected chord's place, shown: the caller sets its font and
    /// colours (UIKit or AppKit).
    static func shown(_ chord: Chord, in bounds: CGRect) -> PDFAnnotation {
        let rect = rect(for: chord.box, in: bounds)
            .insetBy(dx: -shownMargin.width, dy: -shownMargin.height)
        let annotation = PDFAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
        annotation.contents = chord.text
        annotation.userName = author
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        return annotation
    }

    /// This app's chords on one page, top to bottom then left to right.
    static func chords(on page: PDFPage) -> [Chord] {
        let bounds = page.bounds(for: .mediaBox)
        var out: [Chord] = []
        for annotation in page.annotations where annotation.userName == author {
            guard annotation.type == "FreeText",
                  let text = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
            else { continue }
            let corrected = annotation.shouldDisplay
            let rect = corrected
                ? annotation.bounds.insetBy(dx: shownMargin.width, dy: shownMargin.height)
                : annotation.bounds
            out.append(Chord(text: text, box: box(for: rect, in: bounds), corrected: corrected))
        }
        return out.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }
    }

    /// Every page's chords, or nil when the file has none of this app's —
    /// a chart as printed, to be read as usual.
    static func chords(in document: PDFDocument) -> [[Chord]]? {
        let pages = (0..<document.pageCount).map { index in
            document.page(at: index).map(chords(on:)) ?? []
        }
        return pages.contains { !$0.isEmpty } ? pages : nil
    }

    /// This app's chords taken off a page: the page as printed, for the
    /// stand to draw its own over.
    static func clear(_ page: PDFPage) {
        for annotation in page.annotations where annotation.userName == author {
            page.removeAnnotation(annotation)
        }
    }

    // MARK: - A chart brought in

    /// A PDF as 작업실 keeps it: the pages as printed (this app's chords
    /// taken off — the stand draws its own over them), and what those
    /// chords and the stamp said.
    struct Brought: Sendable {
        var data: Data
        var stamp: Stamp?
        var pages: [[Chord]]?
    }

    /// Nil when the data is not a PDF. Touches nothing shared, so it runs
    /// off the main thread: a chart of many pages takes a while to parse
    /// and to write back without its marks, and the screen must not stop
    /// for it (LocalScores.add(pdf:)).
    static func brought(_ data: Data) -> Brought? {
        guard let document = PDFDocument(data: data) else { return nil }
        let pages = chords(in: document)
        var kept = data
        if pages != nil {
            for index in 0..<document.pageCount { document.page(at: index).map(clear) }
            kept = document.dataRepresentation() ?? data
        }
        return Brought(data: kept, stamp: stamp(of: document), pages: pages)
    }

    // MARK: - Where a chart came from

    /// Which chart this is, across copies: the file's own id, and each
    /// page's answer key — so the same chart brought in again replaces the
    /// first, and a correction made on a device goes back to the page it
    /// corrects.
    struct Stamp: Codable, Hashable {
        var id: String
        var pages: [String]
        /// The song catalog's ids of the songs on it (a medley has
        /// several) — ids that stay across catalog builds — so the chart
        /// pairs with its song whatever its file is called. Nil on a chart
        /// stamped before songs were.
        var songs: [String]? = nil
    }

    private static let stampPrefix = "SolaPraise chart "

    /// Kept in the file's Subject, where any PDF app leaves it alone.
    static func stamp(_ document: PDFDocument, _ stamp: Stamp) {
        guard let json = try? JSONEncoder().encode(stamp), let text = String(data: json, encoding: .utf8) else { return }
        var attributes = document.documentAttributes ?? [:]
        attributes[PDFDocumentAttribute.subjectAttribute] = stampPrefix + text
        document.documentAttributes = attributes
    }

    static func stamp(of document: PDFDocument) -> Stamp? {
        guard let subject = document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String,
              subject.hasPrefix(stampPrefix) else { return nil }
        return try? JSONDecoder().decode(Stamp.self, from: Data(subject.dropFirst(stampPrefix.count).utf8))
    }
}
