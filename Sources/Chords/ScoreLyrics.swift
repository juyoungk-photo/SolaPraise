//
//  ScoreLyrics.swift
//  SolaPraise
//
//  The lyrics printed on a score page, line by line and syllable by
//  syllable, each with its box on the page — for 가사 고치기 on the 악보,
//  and for the 코드표.
//
//  HOW: the 코드표's own reader (ScoreChart.lyricWords) — every lyric line
//  cut out, stacked into one picture, read in one Vision pass, each
//  syllable boxed by its ink — then grouped into printed lines. One
//  reader for both: the words a correction is made over on the 악보 are
//  the words the 코드표 is laid out from.
//
//  Read only when asked (가사 고치기, 코드표) — never on opening a chart,
//  never in 연주 모드 — and kept by the page (PageLyricStore), so a page is
//  read once.
//
//  Limits: a chart that interleaves its verses line by line reads poorly
//  with every reader tried. The words are the team's own chart, read on
//  the device; they are never stored on the sheet or in Drive.
//

import Foundation
import CoreGraphics

enum ScoreLyrics {

    /// Raised whenever the reading changes what it returns: a page kept
    /// from an older reader is read again.
    /// 2: read by the 코드표's reader. 3: boxes fitted to the ink up and
    /// down; a note under the staff is no line of lyrics. 4: a held
    /// syllable's box on the syllable, not its dash. 5: a syllable boxed
    /// round part of itself widened to all of it. 6: and its height
    /// fitted after, not before. 7: a flat vowel under a gap is part of
    /// its syllable. 8: a line's cards one size, as its type is.
    static let version = 8

    /// One printed line of lyrics.
    struct Line: Codable, Equatable {
        /// The band it was cut from, the page's width, normalised, origin
        /// top-left.
        var band: CGRect
        /// Its syllables (Korean) or words (Latin), left to right.
        var words: [ScoreChart.Word]
        /// Where each is printed, fitted to its ink (`fitted`): what a
        /// card over it is drawn on. Apart from the words' own boxes, which
        /// the 코드표 lays out by and a correction is known by — moved, they
        /// split verses printed close. Nil, or a box missing, is the word's.
        var inks: [CGRect]? = nil

        func ink(_ index: Int) -> CGRect {
            inks.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? words[index].box
        }

        /// Where its ink is: from its first word to its last.
        var box: CGRect {
            words.map(\.box).reduce(CGRect.null) { $0.union($1) }
        }
    }

    /// A page as read, as it is kept.
    struct Page: Codable, Equatable {
        var version = ScoreLyrics.version
        var lines: [Line]
    }

    /// The page's lyric lines, top to bottom. `staves` as
    /// ScoreRecognition.staves finds them — passed in, since whoever asks
    /// has usually found them already (DarkPages keeps them per page).
    /// `chords`, the page's chord boxes, keep the next staff's chord row
    /// out of the lines above it: read without them, 「D7」 came back as
    /// the syllable 「욕」.
    static func read(_ image: CGImage, staves: [CGRect], chords: [CGRect] = []) -> [Line] {
        let staves = staves.sorted { $0.minY < $1.minY }
        let words = ScoreChart.lyricWords(in: image, staves: staves, chords: chords)
        var lines = ScoreChart.verseLines(words).filter { !$0.isEmpty }.map { row in
            Line(band: band(of: row), words: row)
        }
        lines = withoutNotes(lines, staves: staves)
        // On a Korean chart a Latin word under the staff is a chord read
        // badly — 「DSUS4」, 「D9E」 — or an instruction, not a lyric.
        let all = lines.flatMap(\.words)
        if Double(all.filter { ScoreChart.isKorean($0.text) }.count) >= Double(all.count) * 0.7 {
            lines = lines.compactMap { line in
                let words = line.words.filter { ScoreChart.isKorean($0.text) }
                return words.isEmpty ? nil : Line(band: band(of: words), words: words)
            }
        }
        let gray = ScoreRecognition.grayscale(image) ?? []
        for l in lines.indices {
            let words = lines[l].words
            let inks = words.map { fitted($0, gray: gray, width: image.width, height: image.height).box }
            // Widened across the reader's own rows, then fitted up and down
            // again: fitted to a sliver of the syllable first, it was cut
            // short as well as narrow.
            let wide = widened(inks, words: words, gray: gray, width: image.width, height: image.height)
            let refit = wide.indices.map { i in
                guard wide[i] != inks[i] else { return inks[i] }
                var word = words[i]
                word.box = CGRect(x: wide[i].minX, y: word.box.minY, width: wide[i].width, height: word.box.height)
                return fitted(word, gray: gray, width: image.width, height: image.height).box
            }
            lines[l].inks = typeset(refit, words: words)
        }
        return lines
    }

    /// A syllable's box fitted to its ink up and down. Vision's box for a
    /// line runs below the syllables, room for letters that hang under the
    /// line, which Korean has none of: a card drawn on that box was larger
    /// than its print and sat low, beside the syllable it replaced. The
    /// blank rows at the box's top and bottom are cut off, and where ink
    /// runs on past an edge — the box cut through the syllable — it is
    /// followed, a third of a height at most. Never split: 「끄」's ㄲ and ㅡ,
    /// a gap apart, are one syllable. Across, the box stays as the reader
    /// fitted it (ScoreChart.inked).
    static func fitted(_ word: ScoreChart.Word, gray: [UInt8], width: Int, height: Int) -> ScoreChart.Word {
        guard ScoreChart.isKorean(word.text), word.text.count == 1, gray.count == width * height else { return word }
        let h = word.box.height * CGFloat(height)
        let x0 = max(0, Int(word.box.minX * CGFloat(width))), x1 = min(width - 1, Int(word.box.maxX * CGFloat(width)))
        let top = max(0, Int(word.box.minY * CGFloat(height))), bottom = min(height - 1, Int(word.box.maxY * CGFloat(height)))
        guard x1 > x0, bottom > top else { return word }
        func inked(_ y: Int) -> Bool { (x0...x1).contains { gray[y * width + $0] < 150 } }
        guard var first = (top...bottom).first(where: inked), var last = (top...bottom).reversed().first(where: inked)
        else { return word }
        // Past the edges, a third of a height at most. Over gaps of a
        // fifth only when what the box holds is well short of a syllable —
        // it stopped above 「그」's ㅡ, a gap under its ㄱ — and not
        // otherwise, or into the verse printed close under it.
        let reach = Int(h / 3)
        let gap = CGFloat(last + 1 - first) < h * 0.75 ? max(1, Int(h / 5)) : 0
        func follow(_ from: Int, _ step: Int, _ edge: Int) -> Int {
            var y = from, end = from, blank = 0
            while y + step >= 0, y + step < height, abs(y + step - edge) <= reach {
                y += step
                if inked(y) { end = y; blank = 0 } else { blank += 1; if blank > gap { break } }
            }
            return end
        }
        first = follow(first, -1, top)
        last = follow(last, 1, bottom)
        // Too short to be the syllable — a dash or a dot was all the box held.
        guard CGFloat(last + 1 - first) > h * 0.4 else { return word }
        var out = word
        out.box = CGRect(x: word.box.minX, y: CGFloat(first) / CGFloat(height),
                         width: word.box.width, height: CGFloat(last + 1 - first) / CGFloat(height))
        return out
    }

    /// A syllable boxed narrower than a syllable is — 「나」 boxed round its
    /// ㄴ, the ㅏ left out beside the card — widened along its ink, up to
    /// the syllables on either side of it. A Korean syllable is about as
    /// wide as the line's syllables are tall; a box well under that holds
    /// part of one. Gaps of a quarter of a syllable are bridged, ㄴ to ㅏ.
    static func widened(_ inks: [CGRect], words: [ScoreChart.Word], gray: [UInt8], width: Int, height: Int) -> [CGRect] {
        guard gray.count == width * height else { return inks }
        let heights = zip(words, inks).filter { ScoreChart.isKorean($0.0.text) && $0.0.text.count == 1 }
            .map { $0.1.height * CGFloat(height) }.sorted()
        guard !heights.isEmpty else { return inks }
        let tall = heights[heights.count / 2]
        var out = inks
        for i in inks.indices where ScoreChart.isKorean(words[i].text) && words[i].text.count == 1
            && inks[i].width * CGFloat(width) < tall * 0.75 {
            let ink = inks[i], rows = words[i].box
            let y0 = max(0, Int(rows.minY * CGFloat(height))), y1 = min(height - 1, Int(rows.maxY * CGFloat(height)))
            guard y1 > y0 else { continue }
            // Not past the syllables beside it.
            let floor = i > 0 ? Int(out[i - 1].maxX * CGFloat(width)) + 1 : 0
            let ceiling = i + 1 < inks.count ? Int(inks[i + 1].minX * CGFloat(width)) - 1 : width - 1
            func inked(_ x: Int) -> Bool { (y0...y1).contains { gray[$0 * width + x] < 150 } }
            let bridge = max(1, Int(tall / 4))
            var left = max(floor, Int(ink.minX * CGFloat(width))), right = min(ceiling, Int(ink.maxX * CGFloat(width)) - 1)
            guard right >= left else { continue }
            func reach(_ from: Int, _ step: Int, _ limit: Int) -> Int {
                var x = from, edge = from, blank = 0
                while x + step >= min(limit, from), x + step <= max(limit, from) {
                    x += step
                    if inked(x) { edge = x; blank = 0 } else { blank += 1; if blank > bridge { break } }
                    if abs(edge - from) > Int(tall) { break }
                }
                return edge
            }
            left = reach(left, -1, floor)
            right = reach(right, 1, ceiling)
            let wide = CGFloat(right + 1 - left)
            // Wider than a syllable now: it ran into a dash or a neighbour.
            guard wide <= tall * 1.2 else { continue }
            out[i] = CGRect(x: CGFloat(left) / CGFloat(width), y: rows.minY, width: wide / CGFloat(width), height: rows.height)
        }
        return out
    }

    /// A line's syllables share one size of type, and a card drawn over
    /// each must too: 「끄」 and 「소」, their vowel lying flat, are printed
    /// shorter than 「이」 beside them, and a card sized to their own ink
    /// drew them smaller than their print. So each card keeps its own
    /// place across, and takes its height — top and bottom — from the
    /// line's syllables as most are printed.
    static func typeset(_ inks: [CGRect], words: [ScoreChart.Word]) -> [CGRect] {
        let korean = inks.indices.filter { ScoreChart.isKorean(words[$0].text) && words[$0].text.count == 1 }
        guard korean.count >= 3 else { return inks }
        let tops = korean.map { inks[$0].minY }.sorted(), bottoms = korean.map { inks[$0].maxY }.sorted()
        let top = tops[tops.count / 2], bottom = bottoms[bottoms.count / 2]
        guard bottom > top else { return inks }
        var out = inks
        for i in korean where inks[i].minY < bottom && inks[i].maxY > top {
            out[i] = CGRect(x: inks[i].minX, y: top, width: inks[i].width, height: bottom - top)
        }
        return out
    }

    /// Lines that are a note, not words: one syllable on its own above the
    /// line of words under the same staff. A note hanging below the staff
    /// on a ledger line — a head, the ledger through it, a stem — reads as
    /// 「의」, and the 코드표 took it for a verse of its own and gave the
    /// ending it was in an empty line.
    static func withoutNotes(_ lines: [Line], staves: [CGRect]) -> [Line] {
        func staff(_ line: Line) -> Int { staves.lastIndex { $0.maxY < line.box.midY } ?? -1 }
        return lines.filter { line in
            guard line.words.count == 1, line.words[0].text.count == 1 else { return true }
            return !lines.contains { other in
                other.words.count >= 3 && staff(other) == staff(line) && other.box.minY > line.box.midY
            }
        }
    }

    /// The page's width, from a little above a line's syllables to a
    /// little below them: where a correction is looked for.
    static func band(of words: [ScoreChart.Word]) -> CGRect {
        let top = words.map(\.box.minY).min() ?? 0, bottom = words.map(\.box.maxY).max() ?? 0
        let pad = (bottom - top) / 4
        return CGRect(x: 0, y: max(0, top - pad), width: 1, height: min(1, bottom + pad) - max(0, top - pad))
    }
}
