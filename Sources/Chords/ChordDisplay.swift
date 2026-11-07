//
//  ChordDisplay.swift
//  SolaPraise
//
//  A chord symbol as a player reads it: 「B♭」 with the music sign, not the
//  letter b — 「Bb」 reads as two letters — and its extension raised,
//  「Am⁷」「Cmaj⁷」「Dsus⁴」, so the letter that names the chord stands out
//  and the colour on it reads as colour (user, 2026-11-07).
//
//  Only how it is shown. Chords are kept, compared, transposed and typed
//  in plain text — 「Bb」「F#m7」 — everywhere else; this is applied where
//  one is drawn, and where a drawn one is measured, so what is set out to
//  a width is what is drawn.
//
//  On the line: the root and its sign, the quality — m, dim, aug, °, ø, +
//  — and the bass. Raised: everything else — 7, maj7, sus4, add9, 6/9,
//  (♭5). The ° and ø are already small, high glyphs and stay as written.
//
//  See Tools/check-chord-display.swift.
//

import Foundation

enum ChordDisplay {

    struct Parts: Equatable {
        /// 「A」「B♭m」「(C♯dim」: the root, its sign and the quality.
        var base: String
        /// 「7」「maj7」「sus4」「7(♭5)」: raised and smaller.
        var raised: String
        /// 「/F♯」, and an optional chord's closing 「)」: on the line.
        var tail: String

        var plain: String { base + raised + tail }
    }

    /// Qualities that stay on the line, longest first.
    private static let qualities = ["min", "dim", "aug", "m", "°", "ø", "+"]

    /// The chord in its parts, its signs as music signs. Text that is not
    /// a chord — 「N.C.」, a word — comes back whole, as written.
    static func parts(_ symbol: String) -> Parts {
        var text = Substring(symbol.trimmingCharacters(in: .whitespaces))
        // 「(E7)」, an optional chord: the brackets around the whole.
        var opens = "", closes = ""
        if text.hasPrefix("("), text.hasSuffix(")"), text.count > 2 {
            opens = "("; closes = ")"
            text = text.dropFirst().dropLast()
        }
        // A bass note alone, written by hand: 「/B♭」.
        if text.hasPrefix("/"), text.count >= 2, "ABCDEFG".contains(text[text.index(after: text.startIndex)]) {
            var tail = String(text.prefix(2))
            var rest = text.dropFirst(2)
            if let mark = rest.first, let shown = musicSign(mark) { tail.append(shown); rest = rest.dropFirst() }
            return Parts(base: opens, raised: "", tail: tail + rest + closes)
        }
        guard let letter = text.first, "ABCDEFG".contains(letter) else {
            return Parts(base: symbol, raised: "", tail: "")
        }
        var base = String(letter)
        text = text.dropFirst()
        if let sign = text.first, let shown = musicSign(sign) {
            base.append(shown)
            text = text.dropFirst()
        }
        // The bass: a slash before a note letter. 「6/9」 is an extension.
        var tail = ""
        if let slash = text.lastIndex(of: "/"),
           let note = text[text.index(after: slash)...].first, "ABCDEFG".contains(note) {
            var bass = text[text.index(after: slash)...]
            tail = "/" + String(note)
            bass = bass.dropFirst()
            if let sign = bass.first, let shown = musicSign(sign) {
                tail.append(shown)
                bass = bass.dropFirst()
            }
            tail += bass
            text = text[..<slash]
        }
        // 「m」 is the quality, but not the 「m」 of 「maj7」.
        if !text.hasPrefix("maj"), let quality = qualities.first(where: { text.hasPrefix($0) }) {
            base += quality
            text = text.dropFirst(quality.count)
        }
        return Parts(base: opens + base, raised: signs(in: String(text)), tail: tail + closes)
    }

    /// The symbol with music signs, nothing raised: for a place that draws
    /// one plain string — a label read aloud, a title.
    static func signed(_ symbol: String) -> String { parts(symbol).plain }

    private static func musicSign(_ mark: Character) -> Character? {
        switch mark {
        case "b", "♭": return "♭"
        case "#", "♯": return "♯"
        default: return nil
        }
    }

    /// In an extension, 「b5」「#11」: a sign before a number.
    private static func signs(in extensionText: String) -> String {
        var out = ""
        let chars = Array(extensionText)
        for (i, c) in chars.enumerated() {
            let next = i + 1 < chars.count ? chars[i + 1] : nil
            if let next, next.isNumber, let shown = musicSign(c) { out.append(shown) } else { out.append(c) }
        }
        return out
    }

    /// The raised part's size, and how far it is lifted, as shares of the
    /// chord's size: small enough to read as an extension, not so small a
    /// player at a stand cannot read the 7.
    static let raisedScale: CGFloat = 0.7
    static let lift: CGFloat = 0.33
}

#if canImport(UIKit)
import UIKit
import SwiftUI

extension ChordDisplay {

    /// For SwiftUI: the parts in one Text, so it wraps and aligns as one.
    static func text(_ symbol: String, size: CGFloat, weight: Font.Weight = .bold,
                     design: Font.Design = .default) -> Text {
        let p = parts(symbol)
        var out = Text(p.base).font(.system(size: size, weight: weight, design: design))
        if !p.raised.isEmpty {
            out = out + Text(p.raised)
                .font(.system(size: size * raisedScale, weight: weight, design: design))
                .baselineOffset(size * lift)
        }
        if !p.tail.isEmpty {
            out = out + Text(p.tail).font(.system(size: size, weight: weight, design: design))
        }
        return out
    }

    /// For drawing and measuring with UIKit: the same parts.
    static func attributed(_ symbol: String, font: UIFont, color: UIColor? = nil) -> NSAttributedString {
        let p = parts(symbol)
        var plain: [NSAttributedString.Key: Any] = [.font: font]
        if let color { plain[.foregroundColor] = color }
        let out = NSMutableAttributedString(string: p.base, attributes: plain)
        if !p.raised.isEmpty {
            var raised = plain
            raised[.font] = font.withSize(font.pointSize * raisedScale)
            raised[.baselineOffset] = font.pointSize * lift
            out.append(NSAttributedString(string: p.raised, attributes: raised))
        }
        if !p.tail.isEmpty { out.append(NSAttributedString(string: p.tail, attributes: plain)) }
        return out
    }

    static func width(_ symbol: String, font: UIFont) -> CGFloat {
        ceil(attributed(symbol, font: font).size().width)
    }

    /// How much higher than the plain line the raised part reaches: drawn
    /// at a point, the line would sit that much lower than the chord it
    /// replaces; drawn that much higher, its letters stay where they were.
    static func rise(_ symbol: String, font: UIFont) -> CGFloat {
        guard !parts(symbol).raised.isEmpty else { return 0 }
        let small = font.withSize(font.pointSize * raisedScale)
        return max(0, small.ascender + font.pointSize * lift - font.ascender)
    }
}
#endif
