//
//  ScoreLyrics.swift
//  SolaPraise
//
//  The lyrics printed on a score page, line by line and syllable by
//  syllable, each with its box on the page — for 가사 고치기 on the 악보,
//  and for the 코드표.
//
//  HOW: every line of text under every staff is cut out — as the voted
//  reader's line pass cuts it (ScoreChart.lyricWords) — and the lines are
//  stacked, a band of white between them, into one tall picture, enlarged.
//  Vision reads that picture once, and each line it finds is put back
//  where it was cut from.
//
//  WHY ONE PICTURE: the voted reader makes 15 to 51 Vision calls a page —
//  the page, each strip, each line, each half-line — and takes 1.4–3.7 s
//  a page on a Mac. Stacked, one call reads the same lines in 0.18–0.35 s,
//  and on 5 of 6 real charts got as many syllables right or more: a line
//  read on its own, with white all round it, is what Vision reads best,
//  and the call's fixed cost is paid once. Normalising every line to one
//  height read no better; language correction read worse and slower.
//  Tools/bench-lyrics.swift measures it against the voted reader.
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
import Vision

enum ScoreLyrics {

    /// Raised whenever the reading changes what it returns: a page kept
    /// from an older reader is read again.
    static let version = 1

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
    static func read(_ image: CGImage, staves: [CGRect]) -> [Line] {
        let staves = staves.sorted { $0.minY < $1.minY }
        let cuts = lineCuts(in: image, staves: staves)
        guard !cuts.isEmpty, let stack = stacked(image, cuts: cuts) else { return [] }

        let gray = ScoreRecognition.grayscale(image) ?? []
        // Each observation, back on the page, under the cut it came from.
        var found: [[(words: [ScoreChart.Word], confidence: Float, length: Int)]] = Array(repeating: [], count: cuts.count)
        for observation in recognised(stack.image) {
            guard let candidate = observation.topCandidates(1).first,
                  ScoreChart.isLyricLine(candidate.string), !ScoreChart.isChordRow(candidate.string),
                  !isMisreadChord(candidate.string) else { continue }
            let mid = 1 - observation.boundingBox.midY
            guard let slot = stack.slots.firstIndex(where: { mid > $0.minY && mid < $0.maxY }) else { continue }
            let words = ScoreChart.words(in: observation).compactMap { stack.toPage($0, slot: slot) }
                .compactMap { fitted($0, band: stack.cuts[slot].band, gray: gray, width: image.width, height: image.height) }
            found[slot].append((words, candidate.confidence, candidate.string.count))
        }

        var lines: [Line] = []
        for (slot, observations) in found.enumerated() {
            // Vision now and then reads a stretch twice, as two lines that
            // overlap — 「세상욕심멀」 and 「멀리하 니 …」. The surer, longer
            // reading keeps its syllables; the other gives way where they
            // overlap.
            var kept: [ScoreChart.Word] = []
            for observation in observations.sorted(by: { ($0.confidence, $0.length) > ($1.confidence, $1.length) }) {
                for word in observation.words where !kept.contains(where: { overlaps($0.box, word.box) }) {
                    kept.append(word)
                }
            }
            // Nothing printed on a staff, and no chord symbol, is a lyric.
            kept.removeAll { word in
                ScoreChart.isChordSymbol(word.text)
                    || staves.contains { word.box.midY > $0.minY - $0.height * 0.125 && word.box.midY < $0.maxY + $0.height * 0.075 }
            }
            // Two rows in one cut — a chart that prints its verses close,
            // one over the other — are two lines, not one read across both.
            for row in ScoreChart.verseLines(kept) {
                lines.append(Line(band: cuts[slot].band, words: levelled(row)))
            }
        }

        // On a Korean chart a Latin word under the staff is a chord read
        // badly — 「DSUS4」, 「D9E」 — or an instruction, not a lyric.
        let all = lines.flatMap(\.words)
        if Double(all.filter { ScoreChart.isKorean($0.text) }.count) >= Double(all.count) * 0.7 {
            lines = lines.compactMap { line in
                let words = line.words.filter { ScoreChart.isKorean($0.text) }
                return words.isEmpty ? nil : Line(band: line.band, words: words)
            }
        }
        return lines
    }

    /// A syllable's box fitted to its ink. Vision boxes each syllable of
    /// a line with a share of the space beside it — after it on one,
    /// before it on the next — and on a hymnal's spaced syllables that
    /// put the box's middle over the gap, a correction drawn half off its
    /// syllable; and now and then as tall as two verses. Within its line's
    /// `band`, the inked columns inside the box, the widest run of them (a
    /// gap of a fifth of the height or more ends a run: 「아」's two
    /// strokes are one syllable, a neighbour's edge is not), and the inked
    /// rows of those columns, likewise, are where it is printed. Nil where
    /// nothing is: Vision now and then reads a syllable into the white
    /// between two — 「불봣어」 for 「불 어」.
    static func fitted(_ word: ScoreChart.Word, band: CGRect, gray: [UInt8], width: Int, height: Int) -> ScoreChart.Word? {
        guard word.text.count == 1, ScoreChart.isKorean(word.text), gray.count == width * height else { return word }
        let within = word.box.intersection(CGRect(x: 0, y: band.minY, width: 1, height: band.height))
        let area = within.isNull || within.height <= 0 ? CGRect(x: word.box.minX, y: band.minY, width: word.box.width, height: band.height) : within
        let x0 = max(0, Int(area.minX * CGFloat(width))), x1 = min(width - 1, Int(area.maxX * CGFloat(width)))
        let y0 = max(0, Int(area.minY * CGFloat(height))), y1 = min(height - 1, Int(area.maxY * CGFloat(height)))
        guard x1 > x0, y1 > y0 else { return word }
        let gap = max(2, (y1 - y0) / 5)
        let columns = (x0...x1).map { x in (y0...y1).contains { gray[$0 * width + x] < 160 } }
        guard let across = widestRun(columns, gap: gap) else { return nil }
        guard across.count > 1 else { return word }
        let left = x0 + across.lowerBound, right = x0 + across.upperBound
        let rows = (y0...y1).map { y in (left...right).contains { gray[y * width + $0] < 160 } }
        let down = widestRun(rows, gap: gap) ?? 0...(y1 - y0)
        return ScoreChart.Word(text: word.text,
                               box: CGRect(x: CGFloat(left) / CGFloat(width), y: CGFloat(y0 + down.lowerBound) / CGFloat(height),
                                           width: CGFloat(across.count) / CGFloat(width),
                                           height: CGFloat(down.count) / CGFloat(height)),
                               held: word.held)
    }

    /// A syllable just under the staff takes in the stem or head of a
    /// note above it, and stands twice as tall as its neighbours: it sits
    /// where they sit, as tall as they are — a line's syllables share one
    /// baseline.
    static func levelled(_ row: [ScoreChart.Word]) -> [ScoreChart.Word] {
        let korean = row.filter { ScoreChart.isKorean($0.text) }
        guard korean.count >= 3 else { return row }
        let usual = korean.map(\.box.height).sorted()[korean.count / 2]
        let level = korean.filter { $0.box.height <= usual * 1.3 }.map(\.box.maxY).sorted()
        guard !level.isEmpty else { return row }
        let bottom = level[level.count / 2]
        return row.map { word in
            guard word.box.height > usual * 1.3 else { return word }
            return ScoreChart.Word(text: word.text, box: CGRect(x: word.box.minX, y: bottom - usual, width: word.box.width, height: usual),
                                   held: word.held)
        }
    }

    /// The longest run of `true`, gaps of up to `gap` bridged.
    private static func widestRun(_ flags: [Bool], gap: Int) -> ClosedRange<Int>? {
        var runs: [ClosedRange<Int>] = []
        var start: Int?, last = 0
        for (i, on) in flags.enumerated() where on {
            if let s = start, i - last > gap { runs.append(s...last); start = i } else if start == nil { start = i }
            last = i
        }
        if let s = start { runs.append(s...last) }
        return runs.max { $0.count < $1.count }
    }

    /// A chord line read with its root as a syllable — 「E/G♯」 as
    /// 「티/G#」, 「F♯m」 as 「Ffm」 — rather than a lyric: a syllable or two,
    /// and the rest of it a slash, a sharp or a capital A to G.
    static func isMisreadChord(_ text: String) -> Bool {
        let syllables = text.filter { ScoreChart.isKorean(String($0)) }.count
        guard syllables <= 2 else { return false }
        return text.contains { "/#♯".contains($0) || ("A"..."G").contains($0) }
    }

    /// Two boxes of one syllable: overlapping by more than 40% of the
    /// narrower, on one line.
    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return shared > min(a.width, b.width) * 0.4
            && abs(a.midY - b.midY) < max(a.height, b.height) * 0.6
    }

    /// A line cut out of the page: `pixels`, in the page's pixels, origin
    /// top-left; `band`, the same normalised.
    struct Cut {
        let pixels: CGRect
        let band: CGRect
    }

    /// Every line of text under each staff, down to near the next staff,
    /// padded by a quarter of its height — as the voted reader's line pass
    /// cuts them, short of the lines beside it — which reads a hymn's stacked verses one by one where the
    /// strip read whole gave 「1111」.
    static func lineCuts(in image: CGImage, staves: [CGRect]) -> [Cut] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        var cuts: [Cut] = []
        for (index, staff) in staves.enumerated() {
            let gap = staff.height / 4
            let top = staff.maxY + gap * 0.3
            let bottom = index + 1 < staves.count ? staves[index + 1].minY - gap * 1.5
                                                  : min(1, staff.maxY + staff.height * 4)
            guard bottom > top + gap else { continue }
            let strip = CGRect(x: 0, y: top * height, width: width, height: (bottom - top) * height).integral
            guard let crop = image.cropping(to: strip),
                  let gray = ScoreRecognition.grayscale(crop) else { continue }
            let lines = ScoreChart.textLines(gray: gray, width: crop.width, rows: 0..<crop.height)
            for (n, line) in lines.enumerated() {
                // Padded, but never past halfway to the line above or
                // below: three verses printed close had each cut holding
                // the tops of the next verse's syllables, which Vision
                // read as a line of its own, 「세즈요심」. The white round
                // each line is the stack's to give.
                let pad = max(2, line.count / 4)
                let above = n > 0 ? (lines[n - 1].upperBound + line.lowerBound) / 2 : 0
                let below = n + 1 < lines.count ? (line.upperBound + lines[n + 1].lowerBound) / 2 : crop.height
                let y0 = max(above, line.lowerBound - pad), y1 = min(below, line.upperBound + pad)
                guard y1 - y0 > 4 else { continue }
                let pixels = CGRect(x: 0, y: strip.minY + CGFloat(y0), width: width, height: CGFloat(y1 - y0))
                cuts.append(Cut(pixels: pixels, band: CGRect(x: 0, y: pixels.minY / height, width: 1,
                                                             height: pixels.height / height)))
            }
        }
        return cuts
    }

    /// The cut lines stacked into one picture, and how to find each back.
    struct Stack {
        let image: CGImage
        /// Where each cut lies in the picture, normalised, origin top-left.
        let slots: [CGRect]
        let cuts: [Cut]
        let scale: CGFloat
        let margin: CGFloat
        let pageSize: CGSize

        /// A word read in the picture — normalised to it, origin top-left —
        /// on the page, normalised to the page.
        func toPage(_ word: ScoreChart.Word, slot: Int) -> ScoreChart.Word? {
            guard slots.indices.contains(slot) else { return nil }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let x = (word.box.minX * w - margin) / scale
            let y = cuts[slot].pixels.minY + (word.box.minY - slots[slot].minY) * h / scale
            let box = CGRect(x: x / pageSize.width, y: y / pageSize.height,
                             width: word.box.width * w / scale / pageSize.width,
                             height: word.box.height * h / scale / pageSize.height)
            return ScoreChart.Word(text: word.text, box: box, held: word.held)
        }
    }

    /// Twice the page's size — never wider than 2400 px, which Vision reads
    /// no better and takes longer over — with 40 px of white each side and
    /// four fifths of a line's height between lines. Grey: Vision reads it
    /// as well, from a third of the memory.
    static func stacked(_ image: CGImage, cuts: [Cut]) -> Stack? {
        let scale = min(2, 2400 / CGFloat(image.width))
        let margin: CGFloat = 40
        let heights = cuts.map(\.pixels.height).sorted()
        let line = (heights.isEmpty ? 30 : heights[heights.count / 2]) * scale
        let gap = max(24, line * 0.8)
        let width = CGFloat(image.width) * scale + margin * 2
        let height = cuts.reduce(gap) { $0 + $1.pixels.height * scale + gap }
        guard let context = CGContext(data: nil, width: Int(width.rounded(.up)), height: Int(height.rounded(.up)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let w = CGFloat(context.width), h = CGFloat(context.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.interpolationQuality = .high
        var y = gap
        var slots: [CGRect] = []
        for cut in cuts {
            let tall = cut.pixels.height * scale
            if let piece = image.cropping(to: cut.pixels) {
                // CoreGraphics draws from the bottom up.
                context.draw(piece, in: CGRect(x: margin, y: h - y - tall, width: CGFloat(image.width) * scale, height: tall))
            }
            slots.append(CGRect(x: 0, y: y / h, width: 1, height: tall / h))
            y += tall + gap
        }
        guard let made = context.makeImage() else { return nil }
        return Stack(image: made, slots: slots, cuts: cuts, scale: scale, margin: margin,
                     pageSize: CGSize(width: image.width, height: image.height))
    }

    /// One Vision pass: accurate, Korean then English, no language
    /// correction — which made 「주님」 of a misread more often than it
    /// mended one.
    private static func recognised(_ image: CGImage) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.minimumTextHeight = 0
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } catch { return [] }
        return request.results ?? []
    }
}
