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
    /// 2: read by the 코드표's reader.
    static let version = 2

    /// One printed line of lyrics.
    struct Line: Codable, Equatable {
        /// The band it was cut from, the page's width, normalised, origin
        /// top-left.
        var band: CGRect
        /// Its syllables (Korean) or words (Latin), left to right.
        var words: [ScoreChart.Word]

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
        // On a Korean chart a Latin word under the staff is a chord read
        // badly — 「DSUS4」, 「D9E」 — or an instruction, not a lyric.
        let all = lines.flatMap(\.words)
        if Double(all.filter { ScoreChart.isKorean($0.text) }.count) >= Double(all.count) * 0.7 {
            lines = lines.compactMap { line in
                let words = line.words.filter { ScoreChart.isKorean($0.text) }
                return words.isEmpty ? nil : Line(band: band(of: words), words: words)
            }
        }
        return lines
    }

    /// The page's width, from a little above a line's syllables to a
    /// little below them: where a correction is looked for.
    static func band(of words: [ScoreChart.Word]) -> CGRect {
        let top = words.map(\.box.minY).min() ?? 0, bottom = words.map(\.box.maxY).max() ?? 0
        let pad = (bottom - top) / 4
        return CGRect(x: 0, y: max(0, top - pad), width: 1, height: min(1, bottom + pad) - max(0, top - pad))
    }
}
