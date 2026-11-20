//
//  ScoreChart.swift
//  SolaPraise
//
//  A score page read as a CHART: its bars, the chords in each bar, and the
//  lyrics under them — not the notes. For the stand's 코드표, where a song
//  is read as rows of bars with each chord over the syllable it falls on.
//
//  WHY NOT JUST THE PAGE: a lead sheet spends most of its ink on notes a
//  guitarist or keyboard player does not read. Chords and words, laid out
//  bar by bar, are what the band actually plays from — and, unlike the
//  page, they reflow to a phone's width and stay large.
//
//  What is read, and how:
//  - Staves, by their five lines (ScoreRecognition.staves).
//  - Barlines: a stroke that covers the staff from top line to bottom line
//    and stops there. Note stems are shorter, or run on above or below.
//    Thick strokes and repeat dots mark repeats.
//  - Chords: the ones already found, placed in the bar under which they
//    start — by id, so a reader's corrections and the transposition carry.
//  - Lyrics: the lines of text between a staff and the next one, top to
//    bottom one line per verse, each syllable under the chord it follows.
//
//  The lyrics are read from the team's own chart, on the device, to lay
//  that chart out. They are never stored on the sheet or in Drive.
//
//  Limits, stated so the UI can: a grand staff (piano) reads as two rows,
//  the lower one empty; repeats are marked but not unfolded; volta numbers
//  and D.S./Coda are not read yet.
//

import Foundation
import CoreGraphics
import Vision

public enum ScoreChart {

    /// One chord as the chart needs it: which, and where on the page.
    /// Raised whenever the reading changes what it returns, so a 코드표
    /// kept on the device from an older reading is read again.
    /// 3: lyrics read stacked in one pass, syllables boxed by their ink,
    /// chords placed by where their note is, cells keep their place.
    /// 4: the lyrics as the 가사 reader read them, the hand's corrections
    /// laid over them, when the stand has them. 5: a held syllable's box
    /// on the syllable, not its dash. 6: the marks of the song's parts —
    /// 「Verse」, 「Chorus」, 「후렴」 — over the bars they start. 9: a
    /// small ♭ glued to its letter read as a flat (ChordGlyphs).
    public static let version = 9

    public struct ChordMark {
        public let id: UUID
        /// Normalised, origin top-left.
        public let box: CGRect

        public init(id: UUID, box: CGRect) {
            self.id = id
            self.box = box
        }
    }

    public struct Segment: Equatable, Codable {
        /// The chord this segment starts with; nil for words before the
        /// first chord of a bar.
        public var chord: UUID?
        /// One entry per verse line under this staff, "" where a verse has
        /// no words here.
        public var lyrics: [String]
    }

    /// One sung position — a syllable column — with the chord that starts
    /// there, if any. The same column across verses holds each verse's
    /// syllable for that note, as in a hymnal.
    public struct Cell: Equatable, Codable {
        public var chord: UUID?
        /// One per verse line, "" where a verse has none here.
        public var syllables: [String]
        /// Per verse: the syllable is held — printed with a dash after it.
        public var held: [Bool] = []
        /// Where across the page it stands, normalised: a long way to the
        /// next is a long note or a rest, where a phrase ends.
        public var at: CGFloat? = nil

        public func isHeld(_ verse: Int) -> Bool { held.indices.contains(verse) && held[verse] }
    }

    public struct Bar: Equatable, Codable {
        public var segments: [Segment]
        public var repeatStart = false
        public var repeatEnd = false
        /// The bar note by note, for laying lyrics out as lines.
        public var cells: [Cell] = []
        /// The part of the song this bar starts, as printed over it:
        /// 「Verse 1」, 「Chorus」, 「후렴」, 「A」 (`sectionMark`).
        public var mark: String? = nil

        public var hasChord: Bool { segments.contains { $0.chord != nil } }
    }

    public struct System: Equatable, Codable {
        public var bars: [Bar]
        /// How many verse lines were read under this staff.
        public var verses: Int
    }

    // MARK: - Reading

    /// `words`: the page's lyrics as already read (ScoreLyrics, with the
    /// hand's corrections laid over them); read here when not given.
    public static func read(_ image: CGImage, chords: [ChordMark], words given: [Word]? = nil) -> [System] {
        let staves = ScoreRecognition.staves(in: image)
        guard !staves.isEmpty else { return [] }
        let words = given ?? lyricWords(in: image, staves: staves.map(\.staff), chords: chords.map(\.box))
        let height = CGFloat(image.height), width = CGFloat(image.width)
        // A syllable's width on this page, for placing chords over them.
        let widths = words.filter { isKorean($0.text) }.map(\.box.width).sorted()
        let typical: CGFloat? = widths.isEmpty ? nil : widths[widths.count / 2]
        let marks = sectionMarks(in: image, staves: staves.map(\.staff))

        return staves.enumerated().map { index, staff in
            let gap = staff.staff.height / 4
            // The same gap measured across the page rather than down it.
            let gapX = gap * height / width
            let measured = barlines(in: image, staff: staff.staff)

            // Chords above this staff: below the previous staff, and close
            // enough above this one to be its chords.
            let floor = index > 0 ? staves[index - 1].staff.maxY : 0
            let mine = chords.filter {
                $0.box.midY < staff.staff.minY + gap
                    && $0.box.midY > max(floor, staff.staff.minY - gap * 7)
            }
            .sorted { $0.box.minX < $1.box.minX }

            // Words under it, grouped into verse lines top to bottom.
            let ceiling = index + 1 < staves.count ? staves[index + 1].staff.minY - gap : 1
            let under = words.filter { $0.box.midY > staff.staff.maxY && $0.box.midY < ceiling }
            let lines = sungLines(verseLines(under))

            // Bars from the barlines; a staff with none is one bar.
            var edges: [CGFloat] = [measured.start]
            var startRepeat: Set<Int> = [], endRepeat: Set<Int> = []
            for line in measured.lines {
                if line.x - (edges.last ?? 0) > gapX * 1.5 {
                    edges.append(line.x)
                } else if let last = edges.indices.last {
                    edges[last] = line.x
                }
                if line.repeatEnd { endRepeat.insert(edges.count - 2) }
                if line.repeatStart { startRepeat.insert(edges.count - 1) }
            }
            if measured.end - (edges.last ?? 0) > gapX * 1.5 {
                edges.append(measured.end)
            }

            var bars: [Bar] = []
            for b in 0..<max(edges.count - 1, 0) {
                let left = edges[b], right = edges[b + 1]
                let isLast = b == edges.count - 2
                // A chord belongs to the bar its first letter sits in;
                // one just past the last barline still belongs to the last.
                let inBar = mine.filter {
                    let x = $0.box.minX + min($0.box.width * 0.3, gapX * 0.5)
                    return (b == 0 ? true : x >= left) && (isLast ? true : x < right)
                }
                let barWords = lines.map { line in
                    line.filter { $0.box.midX >= (b == 0 ? 0 : left) && (isLast || $0.box.midX < right) }
                }
                bars.append(Bar(segments: segments(chords: inBar, words: barWords),
                                repeatStart: startRepeat.contains(b),
                                repeatEnd: endRepeat.contains(b),
                                cells: cells(chords: inBar, words: barWords, typical: typical)))
            }
            // The stretch before the first barline that holds only the clef,
            // key and time — no chord, no word, shorter than a bar — is not
            // a bar. A pickup with words under it stays.
            if bars.count > 1, let first = bars.first, !first.hasChord,
               first.segments.allSatisfy({ $0.lyrics.allSatisfy(\.isEmpty) }) {
                let widths = (1..<edges.count - 1).map { edges[$0 + 1] - edges[$0] }.sorted()
                if edges[1] - edges[0] < widths[widths.count / 2] * 0.6 {
                    bars[1].repeatStart = bars[1].repeatStart || first.repeatStart
                    bars.removeFirst()
                }
            }
            if bars.isEmpty {
                bars = [Bar(segments: segments(chords: mine, words: lines),
                            cells: cells(chords: mine, words: lines, typical: typical))]
            }
            // A part's mark on the bar it stands over: the last bar that
            // starts at or before its middle — the first, for one in the
            // margin. Its middle, not its start: 「Interlude」 is printed
            // over the barline it begins at, more after it than before.
            let starts = Array(edges.dropLast().suffix(bars.count))
            for mark in marks where mark.staff == index {
                let bar = starts.lastIndex { $0 <= mark.x } ?? 0
                if bars[bar].mark == nil { bars[bar].mark = mark.label }
            }
            return System(bars: bars, verses: lines.count)
        }
    }

    /// A bar's words split at its chords: each chord with the syllables
    /// from it up to the next chord.
    private static func segments(chords: [ChordMark], words: [[Word]]) -> [Segment] {
        let starts = chords.map(\.box.minX)
        var out: [Segment] = []
        // Words before the first chord.
        let lead = words.map { line in line.filter { starts.isEmpty || $0.box.midX < starts[0] - 0.004 } }
        if lead.contains(where: { !$0.isEmpty }) || chords.isEmpty {
            out.append(Segment(chord: nil, lyrics: lead.map(joined)))
        }
        for (i, chord) in chords.enumerated() {
            let from = chord.box.minX - 0.004
            let to = i + 1 < chords.count ? starts[i + 1] - 0.004 : .greatestFiniteMagnitude
            let mine = words.map { line in line.filter { $0.box.midX >= from && $0.box.midX < to } }
            out.append(Segment(chord: chord.id, lyrics: mine.map(joined)))
        }
        return out
    }

    /// A bar's syllables in columns, verse lines aligned by where they
    /// were printed, and each chord on the syllable it starts over. A chord
    /// with no syllable near it — an intro, a held note — is a column of
    /// its own.
    /// `typical`: a syllable's width on this page; from these words when
    /// not given.
    static func cells(chords: [ChordMark], words: [[Word]], typical given: CGFloat? = nil) -> [Cell] {
        let verses = words.count
        // Where each column stands is where most of its verses put it: one
        // verse's syllable boxed wide by the reader must not drag the
        // column, nor let the next syllable of another verse into it.
        struct Column {
            var mids: [CGFloat]; var syllables: [String]; var chord: UUID?
            var held: [Bool] = []
            var mid: CGFloat { mids.sorted()[mids.count / 2] }
        }
        let widths = words.flatMap { $0 }.map(\.box.width).sorted()
        let typical = given ?? (widths.isEmpty ? 0.02 : widths[widths.count / 2])
        var columns: [Column] = []
        for (verse, line) in words.enumerated() {
            var lastColumn: Int?
            for (index, word) in line.enumerated() {
                var text = word.text
                if index == 0, let number = text.range(of: #"^\d+\."#, options: .regularExpression) {
                    text.removeSubrange(number)
                }
                let dashed = text.contains { dashes.contains($0) }
                text = text.filter { !dashes.contains($0) }
                guard !text.isEmpty else {
                    // A dash standing alone holds the syllable before it.
                    if dashed, let last = lastColumn { columns[last].held[verse] = true }
                    continue
                }
                let mid = word.box.midX
                let held = word.held || (dashed && word.text.last.map { dashes.contains($0) } == true)
                let reach = max(typical, isKorean(text) ? typical : word.box.width) * 0.6
                // Never into a column before the one the verse's last
                // syllable took: a verse is sung in the order it was read.
                let after = lastColumn.map { columns[$0].mid } ?? -.infinity
                if let match = columns.indices.filter({ columns[$0].syllables[verse].isEmpty && columns[$0].mid > after
                                                        && abs(columns[$0].mid - mid) < reach })
                    .min(by: { abs(columns[$0].mid - mid) < abs(columns[$1].mid - mid) }) {
                    columns[match].syllables[verse] = text
                    columns[match].held[verse] = held
                    columns[match].mids.append(mid)
                    lastColumn = match
                } else {
                    var syllables = [String](repeating: "", count: verses)
                    syllables[verse] = text
                    var heldFlags = [Bool](repeating: false, count: verses)
                    heldFlags[verse] = held
                    columns.append(Column(mids: [max(mid, after + 0.0001)], syllables: syllables, held: heldFlags))
                    lastColumn = columns.count - 1
                }
            }
        }
        columns.sort { $0.mid < $1.mid }
        // A chord is printed starting over its note — a short one centred
        // on it — and the syllable centred under it. So the note is about
        // half a syllable in from the chord's left edge, and the chord goes
        // to the syllable whose middle is nearest that; none near, it is
        // played over a held note or a rest, a column of its own. Left to
        // right, never back past a syllable an earlier chord took.
        var taken = -1
        for chord in chords.sorted(by: { $0.box.minX < $1.box.minX }) {
            let anchor = chord.box.minX + min(chord.box.width / 2, typical * 0.5)
            let nearest = columns.indices
                .filter { $0 > taken && columns[$0].chord == nil }
                .min { abs(columns[$0].mid - anchor) < abs(columns[$1].mid - anchor) }
            if let nearest, abs(columns[nearest].mid - anchor) < typical * 1.1 {
                columns[nearest].chord = chord.id
                taken = nearest
            } else {
                let at = columns.firstIndex { $0.mid > anchor } ?? columns.count
                columns.insert(Column(mids: [anchor], syllables: [String](repeating: "", count: verses), chord: chord.id,
                                      held: [Bool](repeating: false, count: verses)), at: at)
                taken = at
            }
        }
        return columns.map { Cell(chord: $0.chord, syllables: $0.syllables, held: $0.held, at: $0.mid) }
    }

    // MARK: - Barlines

    struct Barline: Equatable {
        /// Normalised x of its centre.
        var x: CGFloat
        var thick: Bool
        var repeatStart: Bool
        var repeatEnd: Bool
    }

    /// Where a staff starts and ends, and the barlines across it.
    static func barlines(in image: CGImage, staff: CGRect)
        -> (start: CGFloat, end: CGFloat, lines: [Barline]) {
        guard let gray = ScoreRecognition.grayscale(image) else { return (0, 1, []) }
        let w = image.width, h = image.height
        let top = staff.minY * CGFloat(h), bottom = staff.maxY * CGFloat(h)
        let gap = (bottom - top) / 4
        func dark(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && x < w && y >= 0 && y < h && gray[y * w + x] < 160
        }

        // The staff's own extent: the longest stretch where at least three
        // of its five lines are inked. One line alone was not enough — a
        // grey line broken by anti-aliasing lost four staves of a page.
        let lineRows = (0..<5).map { Int((top + gap * CGFloat($0)).rounded()) }
        func onStaff(_ x: Int) -> Bool {
            lineRows.filter { y in (y - 1...y + 1).contains { x >= 0 && x < w && $0 >= 0 && $0 < h && gray[$0 * w + x] < 200 } }
                .count >= 3
        }
        var bestStart = 0, bestLength = 0, runStart = -1, missed = 0
        for x in 0...w {
            if x < w, onStaff(x) {
                if runStart < 0 { runStart = x }
                missed = 0
            } else if runStart >= 0 {
                missed += 1
                // A pixel or two of break is anti-aliasing, not the end.
                if missed > 3 || x == w {
                    let length = x - missed + 1 - runStart
                    if length > bestLength { bestLength = length; bestStart = runStart }
                    runStart = -1
                    missed = 0
                }
            }
        }
        guard bestLength > w / 4 else { return (0, 1, []) }
        let startX = bestStart, endX = bestStart + bestLength - 1

        // Columns inked from the top line to the bottom line, and not much
        // beyond either: a stem runs short, or on past the staff to its
        // beam or note; a clef sticks out both ways.
        let y0 = Int(top) + 2, y1 = Int(bottom) - 2
        guard y1 > y0 + 4 else { return (0, 1, []) }
        let aboveRows = Array(Int(top - gap * 0.9)...Int(top - gap * 0.35))
        let belowRows = Array(Int(bottom + gap * 0.35)...Int(bottom + gap * 0.9))
        // The outer spaces — top and bottom — clear of the staff lines:
        // where a stem's notehead or beam sits, and where a barline has
        // nothing beside it. A beam lying on the top line with its head in
        // the bottom space made a stem exactly as tall as a barline.
        let outerSpaces = [Int(top + gap * 0.25)...Int(top + gap * 0.75),
                           Int(bottom - gap * 0.75)...Int(bottom - gap * 0.25)]
        let side = max(2, Int(gap * 0.6))
        /// Ink beside a run of columns, in either outer space, on either side.
        func crowded(_ left: Int, _ right: Int) -> Bool {
            for rows in outerSpaces {
                for columns in [max(0, left - side)...max(0, left - 2),
                                min(w - 1, right + 2)...min(w - 1, right + side)] {
                    var inked = 0, total = 0
                    // The other half of a double barline is not a notehead.
                    for y in rows { for c in columns where !spans[c] { total += 1; if dark(c, y) { inked += 1 } } }
                    if total > 0, Double(inked) / Double(total) > 0.3 { return true }
                }
            }
            return false
        }
        var candidate = [Bool](repeating: false, count: w)
        for x in startX...endX {
            var inked = 0
            for y in y0...y1 where dark(x, y) { inked += 1 }
            guard Double(inked) >= Double(y1 - y0 + 1) * 0.94 else { continue }
            let above = aboveRows.filter { dark(x, $0) }.count
            let below = belowRows.filter { dark(x, $0) }.count
            if Double(above) <= Double(aboveRows.count) * 0.5,
               Double(below) <= Double(belowRows.count) * 0.5 {
                candidate[x] = true
            }
        }
        // Judged on the whole run, from its edges: a thick barline's own
        // ink is not its neighbour.
        let spans = candidate
        var scan = startX
        while scan <= endX {
            guard candidate[scan] else { scan += 1; continue }
            var end = scan
            while end + 1 <= endX, candidate[end + 1] { end += 1 }
            if crowded(scan, end) { for c in scan...end { candidate[c] = false } }
            scan = end + 1
        }

        // Runs of such columns; a barline is thin, or thick for a repeat or
        // an ending. Runs a gap apart are one double barline.
        var runs: [ClosedRange<Int>] = []
        var x = startX
        while x <= endX {
            guard candidate[x] else { x += 1; continue }
            var end = x
            while end + 1 <= endX, candidate[end + 1] { end += 1 }
            if CGFloat(end - x + 1) <= gap * 0.9 { runs.append(x...end) }
            x = end + 1
        }
        var groups: [[ClosedRange<Int>]] = []
        for run in runs {
            if let last = groups.last?.last, CGFloat(run.lowerBound - last.upperBound) <= gap * 1.2 {
                groups[groups.count - 1].append(run)
            } else {
                groups.append([run])
            }
        }

        // Repeat dots: two small dots in the middle two spaces, beside a
        // thick barline.
        func dots(_ columns: ClosedRange<Int>) -> Bool {
            let upper = Int(top + gap * 1.5), lower = Int(top + gap * 2.5)
            let clearA = Int(top + gap * 0.5), clearB = Int(top + gap * 3.5)
            return columns.contains { c in
                guard dark(c, upper), dark(c, lower), !dark(c, clearA), !dark(c, clearB) else { return false }
                // Small: a dot, not a notehead or a stem.
                var run = 0
                var y = upper
                while dark(c, y) { run += 1; y -= 1 }
                y = upper + 1
                while dark(c, y) { run += 1; y += 1 }
                return CGFloat(run) <= gap * 0.85
            }
        }

        let lines: [Barline] = groups.map { group in
            let left = group.first!.lowerBound, right = group.last!.upperBound
            let thick = group.contains { CGFloat($0.count) > gap * 0.32 } || group.count > 1
            let reach = Int(gap * 1.3), near = max(1, Int(gap * 0.12))
            let endsRepeat = thick && dots(max(startX, left - reach)...max(startX, left - near))
            let startsRepeat = thick && dots(min(endX, right + near)...min(endX, right + reach))
            return Barline(x: CGFloat(left + right) / 2 / CGFloat(w), thick: thick,
                           repeatStart: startsRepeat, repeatEnd: endsRepeat)
        }
        return (CGFloat(startX) / CGFloat(w), CGFloat(endX) / CGFloat(w), lines)
    }

    // MARK: - Lyrics

    public struct Word: Codable, Equatable {
        public let text: String
        /// Normalised, origin top-left.
        public var box: CGRect
        /// Printed with a dash after it — 「며—」: the syllable is held over
        /// the notes that follow.
        public var held = false
        /// Which of Vision's lines it was read in, and where in it: the
        /// order it was read is the order it is sung, whatever its box says.
        public var source = -1
        public var order = 0

        public init(text: String, box: CGRect, held: Bool = false, source: Int = -1, order: Int = 0) {
            self.text = text
            self.box = box
            self.held = held
            self.source = source
            self.order = order
        }
    }

    /// The words under each staff, one per syllable (Korean) or word
    /// (Latin), each with its own box — every lyric line of the page cut
    /// out, stacked into one picture, and read in ONE pass.
    ///
    /// WHY STACKED: the page read whole, Vision gives up on small print and
    /// runs a lyric line into the chords below it; read strip by strip it
    /// is right but slow — three reads and a vote took 1.4–3.7 s a page. A
    /// line cut out on its own, enlarged to a height Vision reads well and
    /// set apart from the next by white, reads as well or better, and all
    /// of them in one picture take one pass: 0.2–0.4 s a page.
    ///
    /// BOXES FROM THE INK: Vision's box for a character runs from the end of
    /// the one before it, the space between included, and on a crowded line
    /// gives several syllables one box. A chord is placed over a syllable by
    /// where the syllable is printed, so each box is cut down to its ink —
    /// or the word's box shared out among its syllables where Vision's are
    /// no use.
    /// Handed the stacked picture before it is read — for the bench, to look at.
    nonisolated(unsafe) static var stackRead: ((CGImage) -> Void)?

    public static func lyricWords(in image: CGImage, staves: [CGRect], chords: [CGRect] = []) -> [Word] {
        guard let gray = ScoreRecognition.grayscale(image) else { return [] }
        let w = image.width, h = image.height

        // The rows of text under each staff, in pixels.
        var rows: [Range<Int>] = []
        for (index, staff) in staves.enumerated() {
            let gap = staff.height / 4
            let top = staff.maxY + gap * 0.3
            var bottom = index + 1 < staves.count ? staves[index + 1].minY - gap * 1.5
                                                  : min(1, staff.maxY + staff.height * 4)
            // Clear of the next staff's chords.
            if index + 1 < staves.count {
                let next = staves[index + 1]
                let tops = chords.filter { $0.midY > staff.maxY && $0.midY < next.minY }.map(\.minY).sorted()
                if !tops.isEmpty { bottom = min(bottom, tops[tops.count / 2] - gap * 0.1) }
            }
            let y0 = Int(top * CGFloat(h)), y1 = Int(bottom * CGFloat(h))
            guard y1 > y0 + 4 else { continue }
            rows += textLines(gray: gray, width: w, rows: y0..<min(y1, h))
        }
        guard !rows.isEmpty else { return [] }

        // Rows run together — three verses printed tight, joined by the
        // dashes between their syllables — taken apart at the thin places.
        rows = rows.flatMap { split($0, gray: gray, width: w) }

        // Each row padded, its wide gaps closed up, enlarged to a height
        // Vision reads well, and set under the one before with white
        // between. A hymn spaces its syllables a note apart, and Vision,
        // given 「하   나   님   의」 across a page, reads half of them;
        // closed up to a word's spacing it reads them all.
        let heights = rows.map(\.count).sorted()
        let typical = CGFloat(heights[heights.count / 2])
        let margin: CGFloat = 40
        struct Placed {
            let page: Range<Int>
            let top: CGFloat
            let height: CGFloat
            /// Kept stretches of the row: where each starts in the stack
            /// (before scaling, after the margin) and on the page, and how long.
            let pieces: [(stack: Int, page: Int, length: Int)]
            var width: Int { pieces.last.map { $0.stack + $0.length } ?? 0 }
        }
        var placed: [Placed] = []
        var scale = min(4, max(1, 48 / typical))
        let spacing = (typical * scale * 0.8).rounded()
        var y = margin
        rows.sort { $0.lowerBound < $1.lowerBound }
        for (i, row) in rows.enumerated() {
            // Padded, but not into the row above or below: a row cut from
            // three verses printed tight would take in its neighbours' ink.
            let pad = max(2, row.count / 4)
            let floor = i > 0 ? max(rows[i - 1].upperBound, 0) : 0
            let ceiling = i + 1 < rows.count ? min(rows[i + 1].lowerBound, h) : h
            let page = max(floor, row.lowerBound - pad)..<min(ceiling, row.upperBound + pad)
            guard page.count > 4 else { continue }
            let pieces = squeezed(page, gray: gray, width: w, gap: max(4, row.count / 2))
            placed.append(Placed(page: page, top: y, height: CGFloat(page.count) * scale, pieces: pieces))
            y += CGFloat(page.count) * scale + spacing
        }
        let widest = CGFloat(placed.map(\.width).max() ?? w)
        if widest * scale > 4096 {
            // Too wide to enlarge so far: the same rows, smaller.
            let fit = 4096 / widest
            y = margin
            placed = placed.map { row in
                defer { y += CGFloat(row.page.count) * fit + spacing }
                return Placed(page: row.page, top: y, height: CGFloat(row.page.count) * fit, pieces: row.pieces)
            }
            scale = fit
        }
        let stackWidth = Int((widest * scale + margin * 2).rounded()), stackHeight = Int((y - spacing + margin).rounded())
        guard let context = CGContext(data: nil, width: stackWidth, height: stackHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: stackWidth, height: stackHeight))
        context.interpolationQuality = .high
        for row in placed {
            // The row as kept, in grey, with any staff or ledger line in it
            // — a row inked most of the way across — painted out: notes
            // hanging below a staff join the lyrics under them.
            let rw = row.width, rh = row.page.count
            guard rw > 0 else { continue }
            var pixels = [UInt8](repeating: 255, count: rw * rh)
            for (k, y) in row.page.enumerated() {
                if isRule(y, gray: gray, width: w) { continue }
                for piece in row.pieces {
                    for i in 0..<piece.length {
                        pixels[k * rw + piece.stack + i] = gray[y * w + piece.page + i]
                    }
                }
            }
            guard let provider = CGDataProvider(data: Data(pixels) as CFData),
                  let crop = CGImage(width: rw, height: rh, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: rw,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                     provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { continue }
            // Core Graphics counts up from the bottom.
            context.draw(crop, in: CGRect(x: margin, y: CGFloat(stackHeight) - row.top - row.height,
                                          width: CGFloat(rw) * scale, height: row.height))
        }
        guard let stack = context.makeImage() else { return [] }
        stackRead?(stack)

        // Back from the stack to the page: the row a word was read in gives
        // its height, the kept stretch it falls in its place across.
        let sw = CGFloat(stackWidth), sh = CGFloat(stackHeight)
        func pageX(_ x: CGFloat, _ row: Placed) -> CGFloat {
            let at = (x * sw - margin) / scale
            let piece = row.pieces.last { CGFloat($0.stack) <= at } ?? row.pieces[0]
            return (CGFloat(piece.page) + min(max(0, at - CGFloat(piece.stack)), CGFloat(piece.length))) / CGFloat(w)
        }
        // A word's syllables found in the stack's own ink: Vision's box for
        // a character is a guess, spread evenly over the word, and in a row
        // closed up at its gaps an even guess falls across a closed gap
        // and lands a syllable away on the page.
        let stackGray = ScoreRecognition.grayscale(stack)
        let glyphs: (CGRect, Int) -> [CGRect]? = { box, count in
            guard let stackGray, count > 0 else { return nil }
            let x0 = max(0, Int(box.minX * sw)), x1 = min(stackWidth - 1, Int(box.maxX * sw))
            let y0 = max(0, Int((1 - box.maxY) * sh)), y1 = min(stackHeight - 1, Int((1 - box.minY) * sh))
            let tall = y1 - y0
            guard x1 > x0, tall > 4 else { return nil }
            // Runs of inked columns, apart by more than a syllable's own
            // strokes are; a dash or a dot — short — is no syllable.
            var clusters: [(from: Int, to: Int)] = []
            var start: Int?, blank = 0
            let apart = 1
            for x in x0...x1 + 1 {
                var inkedColumn = false
                if x <= x1 { for y in y0...y1 where stackGray[y * stackWidth + x] < 150 { inkedColumn = true; break } }
                if inkedColumn {
                    if start == nil { start = x }
                    blank = 0
                } else if let from = start {
                    blank += 1
                    if blank > apart || x > x1 { clusters.append((from, x - blank)); start = nil; blank = 0 }
                }
            }
            clusters = clusters.filter { cluster in
                var top = y1, bottom = y0
                for x in cluster.from...cluster.to {
                    for y in y0...y1 where stackGray[y * stackWidth + x] < 150 { top = min(top, y); bottom = max(bottom, y) }
                }
                return bottom - top > tall * 35 / 100
            }
            // A sliver at either end is the edge of a dash or a bracket the
            // box took in, not a syllable.
            while let first = clusters.first, clusters.count > 1, (first.to - first.from) * 6 < tall { clusters.removeFirst() }
            while let last = clusters.last, clusters.count > 1, (last.to - last.from) * 6 < tall { clusters.removeLast() }
            guard let left = clusters.first?.from, let right = clusters.last?.to else { return nil }
            if clusters.count < count {
                // Syllables printed touching: their ink shared out evenly.
                let share = CGFloat(right + 1 - left) / CGFloat(count)
                return (0..<count).map { k in
                    CGRect(x: (CGFloat(left) + share * CGFloat(k)) / sw, y: box.minY, width: share / sw, height: box.height)
                }
            }
            // More runs than syllables — 랑 is ㄹ, ㅏ and ㅇ apart at a small
            // size — so the runs are grouped, in order, into syllables about
            // as wide as they are tall, not joined across a wide gap.
            let m = clusters.count
            let syllableWidth = CGFloat(tall) * 0.9
            func cost(_ i: Int, _ j: Int) -> CGFloat {
                let width = CGFloat(clusters[j].to + 1 - clusters[i].from)
                var inside: CGFloat = 0
                for k in i..<j { inside += CGFloat(clusters[k + 1].from - clusters[k].to) }
                let off = (width - syllableWidth) / syllableWidth
                return off * off + 2 * inside / syllableWidth
            }
            // best[g][j]: the first j runs as g syllables.
            var best = [[CGFloat]](repeating: [CGFloat](repeating: .infinity, count: m + 1), count: count + 1)
            var from = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: count + 1)
            best[0][0] = 0
            for g in 1...count {
                for j in g...m {
                    for i in (g - 1)..<j where best[g - 1][i] < .infinity {
                        let total = best[g - 1][i] + cost(i, j - 1)
                        if total < best[g][j] { best[g][j] = total; from[g][j] = i }
                    }
                }
            }
            var groups: [(from: Int, to: Int)] = []
            var j = m
            for g in stride(from: count, to: 0, by: -1) {
                let i = from[g][j]
                groups.append((clusters[i].from, clusters[j - 1].to))
                j = i
            }
            return groups.reversed().map { CGRect(x: CGFloat($0.from) / sw, y: box.minY,
                                                  width: CGFloat($0.to + 1 - $0.from) / sw, height: box.height) }
        }
        let words = words(from: recognisedLines(in: stack), glyphs: glyphs) { box in
            let mid = (1 - box.midY) * sh
            guard let row = placed.first(where: { mid >= $0.top - spacing / 2 && mid < $0.top + $0.height + spacing / 2 }),
                  !row.pieces.isEmpty
            else { return nil }
            let x0 = pageX(box.minX, row), x1 = pageX(box.maxX, row)
            // Down the page from where Vision saw the line in its row: two
            // verses left in one row are still two lines.
            func pageY(_ y: CGFloat) -> CGFloat {
                let at = CGFloat(row.page.lowerBound) + ((1 - y) * sh - row.top) / scale
                return min(max(at, CGFloat(row.page.lowerBound)), CGFloat(row.page.upperBound)) / CGFloat(h)
            }
            let y0 = pageY(box.maxY), y1 = pageY(box.minY)
            return CGRect(x: x0, y: y0, width: max(x1 - x0, 1 / CGFloat(w)), height: max(y1 - y0, 1 / CGFloat(h)))
        }
        .filter { !isChordSymbol($0.text) }
        .map { inked($0, gray: gray, width: w, height: h) }
        // On a Korean chart a Latin word under the staff is a chord read
        // badly — 「DSUS4」, 「D9E」 — or an instruction, not a lyric.
        let hangul = words.filter { isKorean($0.text) }.count
        if Double(hangul) >= Double(words.count) * 0.7 {
            return words.filter { isKorean($0.text) }
        }
        return words
    }

    /// A row of text that holds more than one line, cut where the ink
    /// thins out between them; a row of one line as it is.
    static func split(_ row: Range<Int>, gray: [UInt8], width w: Int) -> [Range<Int>] {
        let counts = row.map { y -> Int in
            var dark = 0
            for x in 0..<w where gray[y * w + x] < 160 { dark += 1 }
            // A staff or ledger line is not a line of text.
            return isRule(y, gray: gray, width: w) ? 0 : dark
        }
        guard let peak = counts.max(), peak > 0 else { return [row] }
        // The cores of lines: rows well inked.
        let core = counts.map { $0 > peak / 6 }
        var cores: [Range<Int>] = []
        var start: Int?
        for i in 0...counts.count {
            if i < counts.count, core[i] { if start == nil { start = i } }
            else if let s = start { if i - s >= 3 { cores.append(s..<i) }; start = nil }
        }
        guard cores.count > 1 else { return [row] }
        // A core much shorter than the tallest is a dash or a descender, not a line.
        let tallest = cores.map(\.count).max()!
        let lines = cores.filter { $0.count * 5 >= tallest * 3 }
        guard lines.count > 1 else { return [row] }
        var out: [Range<Int>] = []
        var from = 0
        for (a, b) in zip(lines.dropLast(), lines.dropFirst()) {
            // Cut at the thinnest row between two cores.
            let between = a.upperBound..<b.lowerBound
            let cut = between.min { counts[$0] < counts[$1] } ?? a.upperBound
            out.append(row.lowerBound + from..<row.lowerBound + cut)
            from = cut
        }
        out.append(row.lowerBound + from..<row.upperBound)
        return out.filter { $0.count >= 6 }
    }

    /// A row of pixels inked in one long stroke: a staff line, a ledger
    /// line run on — never text. Not by how much of the row is inked: a
    /// line of lyrics strung with dashes, 「주님-의-사랑」, inks most of
    /// it, a glyph at a time.
    static func isRule(_ y: Int, gray: [UInt8], width w: Int) -> Bool {
        var run = 0, longest = 0
        for x in 0..<w {
            if gray[y * w + x] < 160 { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        return longest > w / 5
    }

    /// The stretches of a row worth keeping across: everything, but blank
    /// runs wider than `gap` closed to `gap`. (stack x, page x, length).
    static func squeezed(_ rows: Range<Int>, gray: [UInt8], width w: Int, gap: Int) -> [(stack: Int, page: Int, length: Int)] {
        var inked = [Bool](repeating: false, count: w)
        for x in 0..<w {
            for y in rows where gray[y * w + x] < 160 { inked[x] = true; break }
        }
        guard let first = inked.firstIndex(of: true), let last = inked.lastIndex(of: true) else { return [] }
        var pieces: [(stack: Int, page: Int, length: Int)] = []
        var at = 0
        var x = max(0, first - gap)
        var start = x
        while x <= last {
            if !inked[x] {
                var end = x
                while end <= last, !inked[end] { end += 1 }
                if end - x > gap {
                    // Keep half the gap each side of the cut.
                    let keepTo = x + gap / 2
                    pieces.append((at, start, keepTo - start))
                    at += keepTo - start
                    start = end - (gap - gap / 2)
                }
                x = end
            } else {
                x += 1
            }
        }
        let end = min(w, last + 1 + gap)
        pieces.append((at, start, end - start))
        return pieces
    }

    /// A word's box cut down to the ink inside it, across: a syllable's
    /// box from Vision starts where the one before it ended.
    public static func inked(_ word: Word, gray: [UInt8], width: Int, height: Int) -> Word {
        let x0 = max(0, Int(word.box.minX * CGFloat(width))), x1 = min(width - 1, Int(word.box.maxX * CGFloat(width)))
        let y0 = max(0, Int(word.box.minY * CGFloat(height))), y1 = min(height - 1, Int(word.box.maxY * CGFloat(height)))
        guard x1 > x0, y1 > y0 else { return word }
        func inkedColumn(_ x: Int) -> Bool {
            var dark = 0
            for y in y0...y1 where gray[y * width + x] < 150 { dark += 1; if dark > 1 { return true } }
            return false
        }
        guard var first = (x0...x1).first(where: inkedColumn), var last = (x0...x1).reversed().first(where: inkedColumn),
              last > first else { return word }
        if isKorean(word.text), last - first > (y1 - y0) * 13 / 10 {
            // One syllable, inked wider than a syllable is: what stands
            // apart from it is a dash — before it, 「- 사」, or after it, a
            // held 「니 -」 — and it is the tallest of the pieces: a dash is
            // a few rows of ink. Its own strokes are never a third of its
            // height apart. (The rightmost piece was taken, and a held
            // syllable's box went to its dash.)
            let apart = max(2, (y1 - y0) / 3)
            var pieces: [ClosedRange<Int>] = []
            var start: Int?, end = first, blank = 0
            for x in first...last {
                if inkedColumn(x) {
                    if start == nil { start = x }
                    end = x; blank = 0
                } else if let s = start {
                    blank += 1
                    if blank > apart { pieces.append(s...end); start = nil }
                }
            }
            if let s = start { pieces.append(s...end) }
            func tall(_ piece: ClosedRange<Int>) -> Int {
                (y0...y1).filter { y in piece.contains { gray[y * width + $0] < 150 } }.count
            }
            if let piece = pieces.max(by: { (tall($0), $0.upperBound) < (tall($1), $1.upperBound) }) {
                first = piece.lowerBound; last = piece.upperBound
            }
        }
        var out = word
        out.box = CGRect(x: CGFloat(first) / CGFloat(width), y: word.box.minY,
                         width: CGFloat(last + 1 - first) / CGFloat(width), height: word.box.height)
        return out
    }

    public static func isKorean(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }

    /// Rows of a page holding a line of text: runs of inked rows between
    /// blank ones, at least a few pixels tall. Absolute rows.
    static func textLines(gray: [UInt8], width w: Int, rows: Range<Int>) -> [Range<Int>] {
        let h = rows.count
        guard h > 0 else { return [] }
        var inked = [Bool](repeating: false, count: h)
        for y in 0..<h {
            var count = 0
            let base = (rows.lowerBound + y) * w
            for x in 0..<w where gray[base + x] < 160 { count += 1; if count > 2 { break } }
            inked[y] = count > 2
        }
        var lines: [Range<Int>] = []
        var start: Int?
        var blank = 0
        for y in 0...h {
            if y < h, inked[y] {
                if start == nil { start = y }
                blank = 0
            } else if let s = start {
                blank += 1
                // A row or two of white inside a line is the gap in 「ㅡ」.
                if blank > 2 || y == h {
                    let end = y - blank + 1
                    if end - s >= 6 { lines.append(rows.lowerBound + s..<rows.lowerBound + end) }
                    start = nil; blank = 0
                }
            }
        }
        return lines
    }

    /// Whether a word is a chord symbol rather than a lyric.
    static func isChordSymbol(_ text: String) -> Bool {
        guard !isKorean(text) else { return false }
        let repaired = ScoreRecognition.repairedChordWord(text)
        if ScoreChordText.parse(repaired) != nil { return true }
        // Read in capitals: 「DSUS4」.
        guard let first = repaired.first else { return false }
        return ScoreChordText.parse(String(first) + repaired.dropFirst().lowercased()) != nil
    }

    /// Lines of lyrics in an image, word by word.
    /// One Vision pass over the image: every line of text it finds.
    private static func recognisedLines(in image: CGImage) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.minimumTextHeight = 0
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        return request.results ?? []
    }

    /// The lines a player reads on a page, normalised, origin top-left,
    /// for 가사 외 흐리게 (DarkPages), which spares these and shades the
    /// rest: `kept`, the heading — every line above the first staff:
    /// title, subtitle, writer, key — and the marks of the song's shape
    /// wherever they stand — Intro, Verse, Chorus, Bridge, Outro, 간주,
    /// 후렴, 1절, D.S., Coda — each the box of its line; and `lyricRows`,
    /// each row of lyrics under a staff as one box, from its first
    /// syllable found to its last, a syllable's width to spare each side.
    public struct ReadableLines: Codable {
        public var kept: [CGRect] = []
        public var lyricRows: [CGRect] = []
        public var isEmpty: Bool { kept.isEmpty && lyricRows.isEmpty }
    }

    /// One pass over the page, not the three reads and the vote of
    /// `lyricWords`: that is for the words' spelling, and takes three
    /// seconds a page; a line's place Vision gives in a third of one, and
    /// a line read with a syllable wrong still has its box. A row is kept
    /// whole: Vision boxes a hymn's spaced syllables one by one and misses
    /// a third of them, and a syllable shaded among bright ones reads as
    /// a smudge. Nothing on a page with no staff, where there is nothing
    /// to shade.
    public static func readableLines(in image: CGImage, staves: [CGRect]) -> ReadableLines {
        guard let first = staves.min(by: { $0.minY < $1.minY }) else { return ReadableLines() }
        let ceiling = first.minY - first.height / 4
        var lines = ReadableLines()
        var lyricBoxes: [CGRect] = []
        for observation in recognisedLines(in: image) {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let box = flipped(observation.boundingBox)
            let text = candidate.string
            if box.maxY < ceiling || isStructureLabel(text) { lines.kept.append(box); continue }
            // A lyric line stands clear below its staff and on no other:
            // a run of notes read as letters lies across a staff, and is
            // not one. Nor is a row of chords with a measure number — the
            // chords are kept on their own, and the number is not a word.
            let onAStaff = staves.contains { box.maxY > $0.minY && box.minY < $0.maxY }
            let underStaff = staves.contains { box.minY > $0.maxY - $0.height * 0.1 && box.midY < $0.maxY + $0.height * 4.5 }
            if underStaff, !onAStaff, isLyricLine(text), !isChordRow(text) { lyricBoxes.append(box) }
        }
        for row in verseLines(lyricBoxes.map { Word(text: "", box: $0) }) {
            let top = row.map(\.box.minY).min()!, bottom = row.map(\.box.maxY).max()!
            let spare = (bottom - top) * CGFloat(image.height) / CGFloat(image.width)
            let left = max(0, row.map(\.box.minX).min()! - spare), right = min(1, row.map(\.box.maxX).max()! + spare)
            lines.lyricRows.append(CGRect(x: left, y: top, width: right - left, height: bottom - top))
        }
        return lines
    }

    /// A row of chord names — 「D A A/C♯ Bm」, with or without a measure
    /// number before it — rather than words: no Hangul, and most of its
    /// tokens spelt as a chord, as Vision spells one: a root letter, then
    /// nothing but what a chord holds — and its misreadings, 「DIA」 for
    /// D/A, 「Ctm7」 and 「DIF$」 for C♯m7 and D/F♯, 「Bm?」 for Bm7.
    static func isChordRow(_ text: String) -> Bool {
        guard !text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) else { return false }
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return false }
        return tokens.filter(isChordToken).count * 2 >= tokens.count
    }

    /// One token spelt as a chord, or as Vision misspells one.
    static func isChordToken(_ token: String) -> Bool {
        guard token.count <= 8, let root = token.first, ("A"..."G").contains(root) else { return false }
        return token.dropFirst().allSatisfy { $0.isNumber || "ABCDEFGabdgijmnosuSMU#♯b♭It$?/+-°ø()".contains($0) }
    }

    /// A part's mark as the 코드표 names the part — 「Verse 2」, 「Chorus」,
    /// 「Pre-Chorus」, 「후렴」, 「1절」, 「간주」 — or nil. The whole text must
    /// be the mark, so a lyric that holds 「절」 or 「bridge」 is not one; a
    /// road-map mark (D.S., Coda, Fine) says where to go, not what part
    /// this is, and is none. A letter alone — a boxed 「A」 — is a mark
    /// only `inMargin`, left of where any chord could stand: over the
    /// staff it is the chord A.
    static func sectionMark(_ text: String, inMargin: Bool = false) -> String? {
        let cleaned = text.trimmingCharacters(in: CharacterSet(charactersIn: " []()【】<>:.,|"))
        let words = #"(?i)^(verse|chorus|pre\s*-?\s*chorus|bridge|intro|interlude|instrumental|outro|ending|tag|refrain)\s*(\d?)$"#
        if let match = cleaned.range(of: words, options: .regularExpression), match == cleaned.startIndex..<cleaned.endIndex {
            let number = cleaned.filter(\.isNumber)
            let word = cleaned.filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces).lowercased()
            let name = word.hasPrefix("pre") ? "Pre-Chorus" : word.prefix(1).uppercased() + word.dropFirst()
            return number.isEmpty ? name : "\(name) \(number)"
        }
        let korean = #"^(\d\s*절|후렴|간주|전주|후주|브릿지|브리지|엔딩|태그|프리\s*코러스)\s*\d?$"#
        if cleaned.range(of: korean, options: .regularExpression) != nil {
            return cleaned.replacingOccurrences(of: " ", with: "")
        }
        if inMargin, cleaned.range(of: #"^[A-D]\s*\d?$"#, options: .regularExpression) != nil {
            return cleaned
        }
        if let fixed = misread(cleaned) { return sectionMark(fixed) }
        return nil
    }

    /// A mark's word as Vision gets it wrong by a letter — 「Choru」, the
    /// box's edge taking its 「s」; 「Crorus」 and 「Pre-Chonus」 printed
    /// small; 「lntro」 — put right. A letter wrong only in the long words
    /// no lyric is a letter from, with their own first letter: 「verse」 is
    /// a letter from 「versa」 and 「verge」, 「bridge」 from 「bride」,
    /// 「ending」 from 「sending」, and those are read only as printed.
    private static func misread(_ text: String) -> String? {
        guard let match = text.range(of: #"^([A-Za-z]+)(\s*-?\s*[A-Za-z]+)?\s*(\d?)$"#, options: .regularExpression),
              match == text.startIndex..<text.endIndex
        else { return nil }
        let number = text.filter(\.isNumber)
        var letters = text.filter(\.isLetter).lowercased()
        // 「l」 for 「I」, the commonest of Vision's misreadings.
        if letters.hasPrefix("l") { letters = "i" + letters.dropFirst() }
        var pre = false
        if letters.hasPrefix("pre"), letters.count > 6 { pre = true; letters.removeFirst(3) }
        let exact = pre ? ["chorus"] : ["verse", "chorus", "bridge", "intro", "interlude", "instrumental", "outro", "refrain"]
        let near = ["chorus", "interlude", "instrumental", "refrain"]
        guard let word = exact.first(where: { $0 == letters })
                ?? near.first(where: { $0.first == letters.first && oneApart($0, letters) })
        else { return nil }
        return (pre ? "pre-" : "") + word + (number.isEmpty ? "" : " \(number)")
    }

    /// One letter changed, missing or added.
    private static func oneApart(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 1 else { return false }
        var i = 0, j = 0, edits = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if a.count > b.count { i += 1 } else if b.count > a.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (a.count - i) + (b.count - j) <= 1
    }

    /// The marks of the song's parts on a page, each with the staff it
    /// heads and where across the page it stands (its middle). Read staff
    /// by staff, in the band over each — below the staff before it, where
    /// a printer puts them: read off the whole page, Vision on iOS left out
    /// the boxed 「Verse」 and 「Chorus」 of 거룩하신 전능의 주 that the Mac's
    /// read, and a band read alone is text twice the size to it.
    ///
    /// The band is read at a size where a staff's gap is 16 px: a chart
    /// scanned small (하나님의 나라, a 7 px gap) read 「Crorus」 and
    /// 「Pre-Chonus」 as it came and both whole at twice the size. Across
    /// the whole width, for a mark over a bar in the middle — 「Interlude」
    /// and 「Verse 3」 on the right of 주님 뜻대로 — but not out beside the
    /// staves, where a leader's note of the 진행 can stand (「Tag x2」).
    ///
    /// A mark is the whole line Vision reads, or the start of one it ran on
    /// into the chords after it, or one further along a line of nothing
    /// but chords and marks (「Intro G D/G C/G G Verse」) — never inside a
    /// line of lyrics.
    static func sectionMarks(in image: CGImage, staves: [CGRect]) -> [(staff: Int, x: CGFloat, label: String)] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        var out: [(staff: Int, x: CGFloat, label: String)] = []
        for (index, staff) in staves.enumerated() {
            let gap = staff.height / 4
            let top = max(index > 0 ? staves[index - 1].maxY + gap : 0, staff.minY - gap * 14)
            let band = CGRect(x: 0, y: top, width: 1, height: staff.minY - top)
            guard band.height > gap,
                  let piece = image.cropping(to: CGRect(x: 0, y: band.minY * height,
                                                         width: band.width * width, height: band.height * height).integral)
            else { continue }
            let scale = min(3, max(1, 16 / (gap * height)))
            for observation in recognisedLines(in: scale > 1.2 ? enlarged(piece, by: scale) : piece) {
                guard let candidate = observation.topCandidates(1).first else { continue }
                func place(_ local: CGRect) -> CGRect {
                    CGRect(x: local.minX * band.width, y: band.minY + local.minY * band.height,
                           width: local.width * band.width, height: local.height * band.height)
                }
                let box = place(flipped(observation.boundingBox))
                // Not out beside the staves: a note there is the leader's.
                guard box.maxX > staff.minX - gap * height / width * 6 else { continue }
                // Left of the staff, or over its clef: where no chord stands.
                let inMargin = box.maxX < staff.minX + 0.05
                let text = candidate.string
                let tokens = text.split(whereSeparator: \.isWhitespace)
                // The longest run of up to three words from `start` that is a mark:
                // 「Pre - Chorus」, its dash read apart.
                func mark(at start: Int) -> (label: String, count: Int)? {
                    for count in [3, 2, 1] where start + count <= tokens.count {
                        let words = tokens[start..<start + count].joined(separator: " ")
                        if let label = sectionMark(words, inMargin: inMargin && tokens.count == count) { return (label, count) }
                    }
                    return nil
                }
                if let first = mark(at: 0) { out.append((index, box.midX, first.label)) }
                // Further along: only in a line of chords and marks.
                var found: [(start: Int, count: Int, label: String)] = []
                var at = 0
                var chordsOnly = true
                while at < tokens.count {
                    if let next = mark(at: at) {
                        found.append((at, next.count, next.label))
                        at += next.count
                    } else {
                        let token = String(tokens[at])
                        if !(isChordToken(token) || token.allSatisfy({ $0.isNumber || ".|".contains($0) })) { chordsOnly = false }
                        at += 1
                    }
                }
                guard chordsOnly else { continue }
                for later in found where later.start > 0 {
                    let from = tokens[later.start].startIndex
                    let to = tokens[later.start + later.count - 1].endIndex
                    guard let part = try? candidate.boundingBox(for: from..<to) else { continue }
                    out.append((index, place(flipped(part.boundingBox)).midX, later.label))
                }
            }
        }
        return out
    }

    /// A picture drawn larger, for Vision to read small print.
    private static func enlarged(_ image: CGImage, by scale: CGFloat) -> CGImage {
        let size = CGSize(width: (CGFloat(image.width) * scale).rounded(), height: (CGFloat(image.height) * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage() ?? image
    }

    /// A mark of the song's shape or its road map, not a line of lyrics:
    /// whole words, so 「universe」 is not a verse — and short, so a lyric
    /// line that happens to hold 「bridge」 is not a label.
    static func isStructureLabel(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        guard !letters.isEmpty, letters.count <= 24 else { return false }
        let tokens = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "." }.map(String.init)
        let marks: Set<String> = ["intro", "verse", "chorus", "pre", "bridge", "outro", "ending", "interlude",
                                  "tag", "coda", "refrain", "vamp", "instrumental", "solo", "turnaround",
                                  "d.s", "d.s.", "d.c", "d.c.", "fine", "간주", "후렴", "전주", "후주", "브릿지"]
        return tokens.contains { token in
            marks.contains(token) || (token.hasSuffix("절") && token.dropLast().allSatisfy(\.isNumber) && token.count > 1)
        }
    }

    /// One line Vision read, as words — normalised to the picture read,
    /// origin top-left. For the 가사 reader, which places them itself.
    static func words(in observation: VNRecognizedTextObservation) -> [Word] {
        words(from: [observation], place: { flipped($0) })
    }

    /// `glyphs`, given a Korean word's box and how many syllables it has,
    /// returns each syllable's box from the ink, or nil to go by Vision's.
    static func words(from observations: [VNRecognizedTextObservation],
                      glyphs: ((CGRect, Int) -> [CGRect]?)? = nil,
                      place: (CGRect) -> CGRect?) -> [Word] {
        var words: [Word] = []
        for (source, observation) in observations.enumerated() {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let lineStart = words.count
            let text = candidate.string
            guard isLyricLine(text), !isStructureLabel(text) else { continue }

            var index = text.startIndex
            while index < text.endIndex {
                guard !text[index].isWhitespace else { index = text.index(after: index); continue }
                var end = index
                while end < text.endIndex, !text[end].isWhitespace { end = text.index(after: end) }
                let range = index..<end
                let token = text[range]
                // Korean is boxed syllable by syllable: Vision often runs
                // spaced syllables together, and 「거룩하」 as one box put
                // 「하」 in the bar before its own.
                if token.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) {
                    let tokenStart = words.count
                    let count = token.filter { $0.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }.count
                    // Only a word of syllables and dashes: a verse number
                    // before it, 「3.주」, is ink of its own — the syllables
                    // are found from after it.
                    var body = range
                    if let number = token.range(of: #"^\d+\."#, options: .regularExpression) {
                        body = number.upperBound..<range.upperBound
                    }
                    let plain = !body.isEmpty && text[body].allSatisfy { char in
                        Self.dashes.contains(char) || char.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
                    }
                    let inked = plain ? glyphs.flatMap { find in
                        (try? candidate.boundingBox(for: body)?.boundingBox).flatMap { find($0, count) }
                    } : nil
                    var syllable = 0
                    var c = range.lowerBound
                    while c < range.upperBound {
                        let next = text.index(after: c)
                        let isSyllable = text[c].unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) })
                        let found = isSyllable
                            ? (inked.map { $0[syllable] } ?? (try? candidate.boundingBox(for: c..<next)?.boundingBox))
                            : nil
                        if isSyllable { syllable += 1 }
                        if let found, let box = place(found) {
                            // A dash straight after it, in the same token: held.
                            let held = next < range.upperBound && Self.dashes.contains(text[next])
                            words.append(Word(text: String(text[c..<next]), box: box, held: held,
                                              source: source, order: words.count))
                        } else if Self.dashes.contains(text[c]), let last = words.indices.last,
                                  last >= lineStart, Self.isKorean(words[last].text) {
                            // A dash before a syllable — 「하 —며」 — holds the
                            // one before it, on the same line.
                            words[last].held = true
                        }
                        c = next
                    }
                    // Syllables Vision gave one box between them — 「나나나」
                    // all at one place — share the word's box out evenly.
                    let mine = tokenStart..<words.count
                    if mine.count > 1, zip(mine.dropLast(), mine.dropFirst()).contains(where: { a, b in
                        min(words[a].box.maxX, words[b].box.maxX) - max(words[a].box.minX, words[b].box.minX)
                            > min(words[a].box.width, words[b].box.width) * 0.5
                    }) {
                        let left = mine.map { words[$0].box.minX }.min()!, right = mine.map { words[$0].box.maxX }.max()!
                        let share = (right - left) / CGFloat(mine.count)
                        for (k, i) in mine.enumerated() {
                            words[i].box = CGRect(x: left + share * CGFloat(k), y: words[i].box.minY,
                                                  width: share, height: words[i].box.height)
                        }
                    }
                } else if token.allSatisfy({ Self.dashes.contains($0) }) {
                    // 「하 - 시네」: a dash on its own holds the syllable
                    // before it. As a word of its own it found no slot in
                    // the vote and the hold was lost.
                    if let last = words.indices.last, last >= lineStart, Self.isKorean(words[last].text) {
                        words[last].held = true
                    }
                } else if let found = try? candidate.boundingBox(for: range)?.boundingBox, let box = place(found) {
                    words.append(Word(text: String(token), box: box, source: source, order: words.count))
                }
                index = end
            }
        }
        return words
    }

    /// The marks a held syllable is printed with.
    /// 「•」: how Vision reads a short dash between two syllables,
    /// 「하 - 늘」 as 「하•늘」.
    static let dashes: Set<Character> = ["—", "–", "-", "_", "~", "ー", "ㅡ", "•"]

    /// A line of lyrics rather than an instruction, a credit or noise.
    static func isLyricLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        let notLyrics = ["go to", "d.s", "d.c", "coda", "fine", "ending", "intro", "outro", "ccli",
                         "copyright", "©", "ⓒ", "www.", "http", "repeat", "interlude", "간주", "반복",
                         "arrange", "words &", "words by", "music by", "scored by", "sheet music", "all rights",
                         "permission", "adm."]
        if notLyrics.contains(where: { lower.contains($0) }) { return false }
        let letters = text.filter(\.isLetter)
        // Korean lyrics — a syllable standing alone, 「앞」, is a lyric — or
        // words of Latin letters; not a run of symbols.
        let hangul = letters.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count
        if hangul > 0 { return true }
        return letters.count >= 2 && Double(letters.count) / Double(max(text.count, 1)) > 0.5
    }

    /// Words grouped into lines, top to bottom — one per verse.
    public static func verseLines(_ words: [Word]) -> [[Word]] {
        var lines: [[Word]] = []
        for word in words.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let last = lines.last, let anchor = last.first,
               abs(word.box.midY - anchor.box.midY) < max(anchor.box.height, word.box.height) * 0.6 {
                lines[lines.count - 1].append(word)
            } else {
                lines.append([word])
            }
        }
        return lines.map { line in
            // Across, by place; but two syllables read in one line of
            // Vision's keep the order they were read in — boxes a little off
            // turned 「사랑해」 into 「사해랑」.
            var sorted = line.sorted { $0.box.minX < $1.box.minX }
            for source in Set(sorted.map(\.source)) where source >= 0 {
                let slots = sorted.indices.filter { sorted[$0].source == source }
                let read = slots.map { sorted[$0] }.sorted { $0.order < $1.order }
                for (slot, word) in zip(slots, read) { sorted[slot] = word }
            }
            return sorted
        }
    }

    /// The rows under a staff that are sung: a chart in two languages —
    /// 주님 뜻대로, three English verses over two Korean — is sung in
    /// Korean (user, 2026-11-04: "보통 한글이야"), so where Korean rows
    /// stand under a staff the English ones beside them are left out, and
    /// its verses are the Korean ones. English alone under a staff — a tag
    /// sung in English on a Korean chart — stays.
    static func sungLines(_ lines: [[Word]]) -> [[Word]] {
        func korean(_ line: [Word]) -> Bool { line.filter { isKorean($0.text) }.count * 2 >= line.count }
        let latin: ([Word]) -> Bool = { line in line.contains { $0.text.contains(where: \.isLetter) && !isKorean($0.text) } }
        guard lines.contains(where: korean), lines.contains(where: { !korean($0) && latin($0) }) else { return lines }
        return lines.filter { korean($0) || !latin($0) }
    }

    /// Syllables as one run of words: extender dashes gone, a verse number
    /// at the start gone, Korean syllables joined, English words spaced —
    /// and an English syllable ending in a hyphen joined to the next.
    static func joined(_ words: [Word]) -> String {
        var out = ""
        var glue = true
        for (i, word) in words.enumerated() {
            var text = word.text
            if i == 0, let number = text.range(of: #"^\d+\."#, options: .regularExpression) {
                text.removeSubrange(number)
            }
            let hyphenated = text.hasSuffix("-")
            text = text.filter { !"—–-_~•".contains($0) }
            guard !text.isEmpty else { continue }
            let korean = text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
            if !out.isEmpty, !glue, !korean { out += " " }
            out += text
            glue = korean || hyphenated
        }
        return out
    }

    private static func flipped(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}
