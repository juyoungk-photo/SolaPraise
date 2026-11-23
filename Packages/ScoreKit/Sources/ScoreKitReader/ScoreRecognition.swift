//
//  ScoreRecognition.swift
//  SolaPraise
//
//  Finding the chord symbols on one page image, and where each one sits.
//
//  Kept to Vision and CoreGraphics — no UIKit — so the same code that runs
//  in the app can be run against a rendered test page on the Mac. See
//  Tools/check-score-ocr.swift. A recogniser that quietly misses chords
//  looks exactly like a score that has none, so it needs a check that can
//  fail.
//

import Foundation
import Vision
import CoreGraphics

public enum ScoreRecognition {

    /// Raised whenever recognition changes what it finds. A chart read by
    /// an older version and never corrected by hand is read again, so an
    /// improvement reaches charts already opened — not only new ones.
    /// 10: an optional chord keeps its brackets, 「(E7)」. 11: a small ♭
    /// glued to its letter, 「B♭」 read as 「B」, is read as a flat.
    /// 12: a bold 「b」-shaped ♭ is a flat, not a ♯; a bass alone, 「/C」,
    /// is read; 「C/B♭」 keeps its flat. 13: the strip above each staff read
    /// by a learned model (ChordReader), not by shape rules. 14: a wide-set
    /// 「B ♭ /D」 stays one chord, not 「B♭」 and a lone 「/D」. 15: notes
    /// written left of a staff are not read with its chords. 16: a small
    /// page read enlarged keeps the staves its thick lines made. 17: the
    /// lower staff of a system — a hymnal's bass — has no chords above it.
    /// 18: staves found on small, dense pages — lines run together under
    /// note heads, a row of chords taken for a line, lyrics taken for a
    /// staff. 19: the model retrained (r8: hollow notes, slurs, a raised
    /// 9, credit lines; Tools/ml/RUNS.md), and two chords with a box
    /// between them both read. 20: a page's line spacing no longer depends
    /// on the launch — a tie went to whichever gap the dictionary gave first.
    /// 21: what the model read is not dropped for standing near the clef or
    /// touching the staff, nor given a ♭ for a stem beside it.
    /// 22: staves found under dense notes — lines also found from thin
    /// runs of ink, at the spacing the page's columns measure. 23: a
    /// chord's box no longer runs along a beam rising into its row.
    /// 24: the model retrained on stacked chords — a small quality low
    /// and its number high at one place (Gmaj7, F♯m7, Cadd9; r9b).
    /// 25: the model's pooling no longer aliases, so a strip moved a pixel
    /// is read more alike — a hymnal's 「Am」 is no longer 「A」 (r10a).
    /// 27: a PDF page is read with what the PDF says (ScorePDF) — chords
    /// set as text taken from the text, each picture read alone, without
    /// the page round it. (26 was a change to the strip above a staff,
    /// measured and not adopted.)
    /// 28: a chord with its tensions in brackets — 「C♯m7(9)」,
    /// 「E♭7(sus4)」 — is a chord (ScoreChordText), not a word.
    /// 29: the strip above an English lyric line is read again, as above a
    /// Korean one, and a chord row Vision folded into the lyric under it is
    /// looked for above the lyric, not above the fold.
    /// 30: symbols as charts print them — 「E-7」 a minor, 「F7-9」 a ♭9,
    /// 「CΔ7」 「Bø7」 — spelled, no longer guessed into a ♯.
    /// 31: the model retrained on dash minors — a scanned 「F♯-7」 is
    /// F♯m7, not F♯7 (r13).
    public static let version = 31

    /// One chord found on a page.
    public struct Found: Identifiable, Equatable {
        /// Kept when a read's box is refitted or its text repaired: what
        /// read it — the model, or a page-wide pass — goes by this id.
        public let id: UUID
        public let original: String
        /// Normalised image coordinates, origin top-left.
        public let box: CGRect
        public let confidence: Float

        public init(id: UUID = UUID(), original: String, box: CGRect, confidence: Float) {
            self.id = id
            self.original = original
            self.box = box
            self.confidence = confidence
        }

        public static func == (l: Found, r: Found) -> Bool { l.id == r.id }
    }

    /// Every chord symbol on the page.
    ///
    /// Several passes, merged. Vision is unreliable on a lone capital —
    /// a "C" by itself on a line is often not reported as text at all, and
    /// which lone letters it drops changes with the language order and the
    /// size of the image around them. Measured on a rendered page: one
    /// full-page pass missed every isolated C; the Korean-first order found
    /// some; a strip cropped to a single chord line found the rest. So:
    ///
    /// 1. the whole page, English first, then Korean first;
    /// 2. a strip across every chord line found so far, and across the
    ///    space just above every lyric line — where chords sit on a lead
    ///    sheet even when the first passes found none on that line.
    ///
    /// Results are merged by position, so a chord found twice is kept once.
    public static func chords(in image: CGImage) -> [Found] { chords(in: image, enlargedBy: 1) }

    /// `factor`: how many times the page has been enlarged already — the
    /// staves are found with lines that much thicker. Whoever enlarged it
    /// says so: the stand enlarges a small image to 1600 px across before
    /// reading it, and a hymnal page 373 px across, its lines thickened
    /// four times over, lost every staff (2026-11-09).
    public static func chords(in image: CGImage, enlargedBy factor: CGFloat) -> [Found] {
        // A page whose staves are small — a photo, a thumbnail-sized
        // upload — is read at twice the size: glyphs of ten pixels are
        // shapes neither the text engine nor the shape rules can tell
        // apart, and every measure below is in staff spacings. Boxes are
        // normalised, so nothing else knows.
        if let spacing = staves(in: image, enlargedBy: factor).first.map({ $0.staff.height * CGFloat(image.height) / 4 }),
           spacing < 12, image.width < 2400, let larger = enlarged(image, by: 2) {
            return chords(in: larger, enlargedBy: factor * 2)
        }
        var found: [Found] = []
        var lyricLines: [CGRect] = []
        var koreanWords: [CGRect] = []

        for languages in [["en-US", "ko-KR"], ["ko-KR", "en-US"]] {
            let pass = recognise(image, languages: languages)
            merge(pass.chords, into: &found)
            lyricLines += pass.lyricLines
            koreanWords += pass.koreanWords
        }

        for band in bands(chords: found, lyricLines: lyricLines) {
            let pixels = CGRect(x: 0,
                                y: band.minY * CGFloat(image.height),
                                width: CGFloat(image.width),
                                height: band.height * CGFloat(image.height)).integral
            guard let crop = image.cropping(to: pixels) else { continue }
            let pass = recognise(crop, languages: ["ko-KR", "en-US"])
            // Back from the strip's coordinates to the page's.
            let mapped = pass.chords.map { item in
                Found(original: item.original,
                      box: CGRect(x: item.box.minX,
                                  y: band.minY + item.box.minY * band.height,
                                  width: item.box.width,
                                  height: item.box.height * band.height),
                      confidence: item.confidence)
            }
            merge(mapped, into: &found)
        }
        // STAFF NOTATION: chords sit above each five-line staff, with the
        // notes between them and the lyrics — not just above the lyrics,
        // which is all the strips above have looked at. On a real lead
        // sheet (거룩하신 전능의 주) the passes above found 16 of 46
        // chords: Vision does not see a row of chords between staves as a
        // line of text. So each staff is found by its lines, and the strip
        // above it is read on its own, enlarged.
        let staves = staves(in: image, enlargedBy: factor)
        // A SYSTEM OF STAVES — a hymnal's treble and bass, tied at the left
        // by one line — prints its chords above its upper staff only. The
        // strip above the lower one holds the verses sung between them,
        // and read for chords it gave a syllable's 「G」 (2026-11-09). Those
        // strips are not read, and nothing found in them is kept; the
        // staves themselves stay, for what is notation and what is not.
        let lower = lowerStaves(staves, in: image)
        let chordStaves = staves.indices.filter { !lower.contains($0) }.map { staves[$0] }
        if ProcessInfo.processInfo.environment["CHORDGLYPHS_DEBUG"] != nil, !lower.isEmpty {
            print("  lower staves of a system, not read: \(lower.sorted()) of \(staves.count)")
        }
        // STAFF NOTATION: chords sit above each five-line staff. The strip
        // above each staff is read glyph by glyph (ChordGlyphs): its ink
        // cut into symbols, a ♯, a ♭ and a raised digit told by their
        // shape, the letters alone given to the text engine. What it reads
        // replaces anything the page-wide passes read in that strip —
        // those saw 「F♯m」 as 「Fm」 and 「C9」 as 「C°」, and a row between
        // staves often not at all.
        // What the glyph reader read, by id: it saw the strip's ink itself,
        // so the page-wide guesses below about lyrics and key signatures
        // do not apply to it.
        var glyphRead = Set<UUID>()
        // The learned reader (ChordReader), when there is one, reads every
        // strip whole; the shape rules are what it replaced, kept for a
        // build without the model.
        let learned = readByModel(image, chordStaves)
        if !chordStaves.isEmpty, let gray = grayscale(image) {
            let ink = ChordGlyphs.threshold(gray)
            for (index, (band, staff)) in chordStaves.enumerated() {
                let pixels = CGRect(x: 0, y: band.minY * CGFloat(image.height),
                                    width: CGFloat(image.width),
                                    height: band.height * CGFloat(image.height)).integral
                guard pixels.height >= 4, let strip = image.cropping(to: pixels) else { continue }
                let unit = staff.height * CGFloat(image.height) / 4
                let read = learned?[index] ?? ChordGlyphs.read(strip: strip, unit: unit, threshold: ink).map { item in
                    Found(original: item.text,
                          box: CGRect(x: item.box.minX / CGFloat(image.width),
                                      y: band.minY + item.box.minY / CGFloat(image.height),
                                      width: item.box.width / CGFloat(image.width),
                                      height: item.box.height / CGFloat(image.height)),
                          confidence: item.confidence)
                }
                let trace = ProcessInfo.processInfo.environment["CHORDGLYPHS_DEBUG"] != nil
                found.removeAll { item in
                    // The model read the strip's every column: what the
                    // page-wide passes read in it is a guess it has seen.
                    if learned != nil, band.minY <= item.box.midY, item.box.midY <= band.maxY { return true }
                    let gone = read.contains { $0.box.minX < item.box.maxX && item.box.minX < $0.box.maxX
                                               && abs($0.box.midY - item.box.midY) < band.height }
                    if gone, trace { print("  replaced \(item.original)@\(String(format: "%.2f,%.2f", item.box.minX, item.box.midY))") }
                    return gone
                }
                let before = found.count
                merge(read, into: &found)
                for item in read { glyphRead.insert(item.id) }
                if trace {
                    print("  band \(String(format: "%.2f", band.midY)): read " + read.map { "\($0.original)@\(String(format: "%.2f", $0.box.minX))" }.joined(separator: " ")
                          + " — \(found.count - before) of \(read.count) new")
                }
            }
        }

        let trace = ProcessInfo.processInfo.environment["CHORDGLYPHS_DEBUG"] != nil
        func dropping(_ reason: String, _ gone: (Found) -> Bool) {
            found.removeAll { item in
                let out = gone(item)
                if out, trace { print("  dropped \(item.original)@\(String(format: "%.2f,%.2f", item.box.minX, item.box.midY)): \(reason)") }
                return out
            }
        }
        // On a staff page a chord stands above a staff, nowhere else: what
        // the page-wide passes read in a lyric line or a title — 「C#」 for
        // a syllable — goes.
        if !staves.isEmpty {
            dropping("outside every band") { item in
                !glyphRead.contains(item.id) && !chordStaves.contains { $0.band.minY <= item.box.midY && item.box.midY <= $0.band.maxY }
            }
        }
        // A rehearsal mark is a letter in a box — 「A」 — and a letter is a
        // chord. Anything boxed is dropped.
        dropping("boxed") { isBoxed($0.box, in: image) }
        // Last: ink on a chord line that no pass read. Each unread blob is
        // cut out on its own, with white around it, enlarged and read
        // alone. A lone capital at the start of a line — 「C」 — went
        // unread by every whole-line pass, in either language order and
        // at twice the size; by itself it reads at once.
        if staves.isEmpty { merge(unreadBlobs(in: image, around: found), into: &found) }

        // On a staff page nothing left of the clef is a chord: the margin
        // holds segno marks and system brackets, and the unread-ink pass
        // read one as 「A」. Checked last, after every pass has added.
        if !staves.isEmpty {
            dropping("left margin") { $0.box.minX < 0.045 }
            // Nothing whose ink is all Korean lyrics. Printed in a serif
            // face, 「사랑」 was read as 「A6」 and 「살아」 as 「A」 by a pass
            // that saw only Latin there, while another pass read the same
            // words as the Hangul they are. Judged by the candidate's INK,
            // line by line, against the height of one line of lyrics at
            // the top of each Korean word: Vision often reads a lyric line
            // and the chord row under it as one line, two lines tall; and a
            // chord's box is often tall enough to take in the lyric above
            // it. A box with any line of ink outside the lyrics is kept.
            let lineHeight = median(koreanWords.map(\.height)) ?? 0
            if lineHeight > 0 {
                let glyphs = koreanWords.map { word in
                    CGRect(x: word.minX, y: word.minY, width: word.width, height: min(word.height, lineHeight * 1.15))
                }
                // Ink that runs into a staff — its lines, a beam on stems
                // rising from it — is notation, not text either way. Looked
                // for a box's height below it, so a beam the box only
                // grazes is followed down to its staff.
                let staffRows = staves.map { $0.staff.insetBy(dx: 0, dy: -$0.staff.height / 8) }
                dropping("lyric ink") { item in
                    // What a syllable is misread as is short and plain —
                    // 「A」, 「A6」 — never a slash chord or a 「sus4」.
                    guard !glyphRead.contains(item.id),
                          ScoreChordText.optionalMarks(item.original).bare.count <= 3,
                          !item.original.contains("/") else { return false }
                    let probe = CGRect(x: item.box.minX, y: item.box.minY,
                                       width: item.box.width, height: item.box.height * 2)
                    let lines = inkLines(probe, in: image).filter { run in
                        run.minY < item.box.maxY
                            && !staffRows.contains { $0.minY < run.maxY && run.minY < $0.maxY }
                    }.map(\.midY)
                    return !lines.isEmpty && lines.allSatisfy { ink in
                        glyphs.contains { glyph in
                            let overlap = min(glyph.maxX, item.box.maxX) - max(glyph.minX, item.box.minX)
                            return overlap > item.box.width * 0.5 && glyph.minY < ink && ink < glyph.maxY
                        }
                    }
                }
                // And a chord's box no taller than its own letters. A strip
                // read whole gives boxes tall enough to take in the lyric
                // line above; the white patch a transposed chord is drawn on
                // then hid the words above it. Cut to the chord's ink: what is
                // left once lyrics and staff are set aside.
                found = found.map { item in
                    let own = inkLines(item.box, in: image).filter { run in
                        !staffRows.contains { $0.minY < run.maxY && run.minY < $0.maxY }
                            && !glyphs.contains { glyph in
                                let overlap = min(glyph.maxX, item.box.maxX) - max(glyph.minX, item.box.minX)
                                return overlap > item.box.width * 0.5 && glyph.minY < run.midY && run.midY < glyph.maxY
                            }
                    }
                    guard let top = own.map(\.minY).min(), let bottom = own.map(\.maxY).max(),
                          bottom - top > item.box.height * 0.25 else { return item }
                    let margin = (bottom - top) * 0.12
                    let tight = CGRect(x: item.box.minX, y: top - margin, width: item.box.width,
                                       height: bottom - top + margin * 2).intersection(item.box)
                    guard !tight.isNull, tight.height < item.box.height * 0.9 else { return item }
                    return Found(id: item.id, original: item.original, box: tight, confidence: item.confidence)
                }
                // A box still taller than the chords beside it — its letters
                // touch the lyric above, so no blank row parts them — takes
                // the height of its row.
                let tightened = found
                found = tightened.map { item in
                    let peers = tightened.filter { peer in
                        peer.id != item.id && peer.box.height < item.box.height * 0.7
                            && item.box.minY < peer.box.midY && peer.box.midY < item.box.maxY
                    }
                    guard peers.count >= 2,
                          let top = median(peers.map(\.box.minY)), let bottom = median(peers.map(\.box.maxY)),
                          bottom > top else { return item }
                    return Found(id: item.id, original: item.original,
                                 box: CGRect(x: item.box.minX, y: top, width: item.box.width, height: bottom - top),
                                 confidence: item.confidence)
                }
            }
            // Nor anything at the very start of a staff, over the clef: that
            // is where the measure number goes, and an italic 「27」 read as
            // 「A」. A system's first chord sits over its first note, clear
            // of the clef by more than two line-gaps.
            //
            // Neither this nor the next rule judges what the model read:
            // it has learnt bar numbers and the staff, and these rules,
            // made for the page-wide passes, only took its right reads away
            // — a line's first chord near the clef at a small size, a chord
            // printed touching the top line (2026-11-10: 5 and 2 chords, no
            // false read gained).
            let byModel = { (item: Found) in learned != nil && glyphRead.contains(item.id) }
            for staff in staves.map(\.staff) {
                guard let start = staffStart(staff, in: image) else { continue }
                let gap = staff.height / 4
                let gapX = gap * CGFloat(image.height) / CGFloat(image.width)
                dropping("over the clef") { item in
                    !byModel(item) && item.original.count == 1
                        && item.box.midY > staff.minY - gap * 7 && item.box.midY < staff.minY + gap
                        && item.box.minX < start + gapX * 2
                }
            }
            // Chords sit ABOVE a staff. Anything centred between its lines
            // is notation: on the iPhone the key signature's ♯, on the top
            // line, was read as 「F」 and became a chord at every staff.
            dropping("inside a staff") { item in
                !byModel(item) && staves.contains { $0.staff.minY < item.box.midY && item.box.midY < $0.staff.maxY }
            }
            // The same sharp, read with its box cut off at the top line: by
            // its box it sits above the staff. By its ink it runs through
            // the line — but so does a note stem rising under the first
            // chord of a row, and testing that alone removed real chords.
            // What only a key signature does is repeat: the same columns
            // run through the top line of nearly EVERY staff on the page.
            dropping("key signature") { item in
                guard !glyphRead.contains(item.id), item.box.minX < 0.13 else { return false }
                // Probed where the letters are — the inked columns of the
                // box's upper part, middle half. A chord printed just right
                // of the signature can come back in one box with the ♯'s
                // top, and probing the whole box took the ♯ for the chord.
                let letters = letterColumns(item.box, in: image)
                let hits = staves.filter { staff in
                    let probe = CGRect(x: letters.midX - letters.width / 4,
                                       y: staff.staff.minY - staff.staff.height * 0.3,
                                       width: letters.width / 2, height: staff.staff.height * 0.25)
                    return runsIntoStaff(probe, staff: staff.staff, in: image)
                }.count
                return Double(hits) >= Double(staves.count) * 0.8
            }
        }

        // 「B♭」 with its small ♭ glued to the B, read by whichever pass as
        // the letter alone — or the ♭ as an l, repaired to a ♯. The glyph
        // reader sees it in a strip it reads; this is for the rest, read
        // page-wide or in a strip the reader skipped (2026-11-07). Not
        // what the model read: a note's stem just after its 「C」 was taken
        // for that ♭ (2026-11-10).
        found = found.map { item in
            if learned != nil, glyphRead.contains(item.id) { return item }
            guard let flat = gluedFlat(item, in: image) else { return item }
            if trace { print("  glued flat: \(item.original) → \(flat)") }
            return Found(id: item.id, original: flat, box: item.box, confidence: item.confidence)
        }

        return found.sorted {
            abs($0.box.minY - $1.box.minY) > 0.01 ? $0.box.minY < $1.box.minY
                                                   : $0.box.minX < $1.box.minX
        }
    }

    /// A lone letter read where the ink is the letter with a ♭ glued to its
    /// right (ChordGlyphs.hasGluedFlat): the letter with its flat, else nil.
    private static func gluedFlat(_ item: Found, in image: CGImage) -> String? {
        let text = item.original
        guard (1...2).contains(text.count), let root = text.first, "ABCDEFG".contains(root),
              text.count == 1 || text.hasSuffix("#") else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let box = CGRect(x: item.box.minX * w, y: item.box.minY * h, width: item.box.width * w, height: item.box.height * h)
        // Room round the box, more to the right, for a ♭ it left off.
        let region = CGRect(x: box.minX - box.height * 0.2, y: box.minY - box.height * 0.2,
                            width: box.width + box.height * 0.9, height: box.height * 1.4)
            .integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !region.isNull, region.width >= 8, region.height >= 8,
              let crop = image.cropping(to: region), let gray = ChordGlyphs.grayscale(crop) else { return nil }
        let blobs = ChordGlyphs.components(gray, width: crop.width, height: crop.height,
                                           threshold: ChordGlyphs.threshold(gray))
        // The letter is the largest blob: what the box was read from.
        guard let letter = blobs.max(by: { $0.pixels < $1.pixels }), letter.height >= 8,
              ChordGlyphs.hasGluedFlat(letter, width: crop.width) else { return nil }
        return "\(root)b"
    }

    /// Chords read from the ink on each chord line that nothing covers yet.
    private static func unreadBlobs(in image: CGImage, around found: [Found]) -> [Found] {
        var out: [Found] = []
        for line in chordLines(found) {
            let h = line.maxY - line.minY
            let band = CGRect(x: 0, y: line.minY - h * 0.2, width: 1, height: h * 1.4)
            let pixels = CGRect(x: 0, y: band.minY * CGFloat(image.height),
                                width: CGFloat(image.width),
                                height: band.height * CGFloat(image.height)).integral
            guard let strip = image.cropping(to: pixels),
                  let ink = columnInk(strip) else { continue }

            // Words are ink separated by a gap wider than a letter gap.
            let gap = max(4, Int(Double(strip.height) * 0.35))
            for segment in segments(ink, minimumGap: gap) {
                let x0 = CGFloat(segment.lowerBound) / CGFloat(image.width)
                let x1 = CGFloat(segment.upperBound) / CGFloat(image.width)
                let covered = line.items.contains { $0.box.maxX > x0 && $0.box.minX < x1 }
                guard !covered else { continue }

                let pad = strip.height / 2
                let rect = CGRect(x: max(0, segment.lowerBound - pad), y: 0,
                                  width: min(strip.width, segment.upperBound + pad) - max(0, segment.lowerBound - pad),
                                  height: strip.height)
                guard let piece = strip.cropping(to: rect),
                      let alone = padded(piece, margin: strip.height, scale: 3) else { continue }
                var read = recognise(alone, languages: ["en-US"]).chords
                    + recognise(alone, languages: ["ko-KR", "en-US"]).chords
                if read.isEmpty, let echoed = readRepeated(piece) { read = [echoed] }
                guard let chord = read.first else { continue }
                out.append(Found(
                    original: chord.original,
                    box: CGRect(x: x0, y: band.minY + band.height * 0.15,
                                width: x1 - x0, height: band.height * 0.7),
                    confidence: chord.confidence))
            }
        }
        return out
    }

    /// The image scaled up, smoothly, for a second look at small text.
    /// Every staff's strip read by the learned reader, as Found in the
    /// page's coordinates, a list per staff — or nil without the model.
    ///
    /// Twice: once to learn the page's key from its chords, then again
    /// with it, so a glyph the model is unsure of is settled by the key
    /// (a smudged ♭ in F major is B♭) and spelled as the page spells.
    private static func readByModel(_ image: CGImage, _ staves: [(band: CGRect, staff: CGRect)]) -> [[Found]]? {
        guard ChordReader.isAvailable, !staves.isEmpty else { return nil }
        // Down past the staff's top line into its first space: a staff
        // found a space too high — a beam under the chords taken for its top
        // line — cut a row of chords in half on a team's chart (2026-11-09).
        // The model was trained on strips that end there.
        // Nothing left of where the staff's lines begin, less a spacing:
        // the notes a team writes left of its staves — 「8 마디 (key
        // 그대로)」 — were read with the row's chords and cost it two
        // (2026-11-09). The right is left alone: a chord over a line's
        // last beat runs past its last barline — 「B♭/D」 lost its 「/D」.
        let gray = grayscale(image)
        let columns: [ChordReader.Columns?] = staves.map { band, staff in
            let bottom = staff.minY + staff.height / 4
            let pixels = CGRect(x: 0, y: band.minY * CGFloat(image.height), width: CGFloat(image.width),
                                height: (bottom - band.minY) * CGFloat(image.height)).integral
            guard pixels.height >= 4, let strip = image.cropping(to: pixels) else { return nil }
            let spacing = Int((staff.height * CGFloat(image.height) / 4).rounded(.up))
            let start = gray.flatMap { staffStart(staff, gray: $0, width: image.width, height: image.height) }
            return ChordReader.columns(strip: strip, blank: start.map { $0 - spacing } ?? 0)
        }
        guard columns.contains(where: { $0 != nil }) else { return nil }
        let first = columns.flatMap { $0.map { ChordReader.read($0) } ?? [] }.map(\.text)
        let bare = first.map { ScoreChordText.optionalMarks($0).bare }
        let key = ScoreChordText.likelyRoot(of: bare)
        let flatsCount = bare.filter { $0.dropFirst().first == "b" }.count
        let sharpsCount = bare.filter { $0.dropFirst().first == "#" }.count
        let flats: Bool? = flatsCount == sharpsCount ? nil : flatsCount > sharpsCount
        return zip(staves, columns).map { staff, strip in
            guard let strip else { return [] }
            let top = (staff.band.minY * CGFloat(image.height)).rounded(.down)
            return ChordReader.read(strip, key: key, flats: flats).map { item in
                Found(original: item.text,
                      box: CGRect(x: item.box.minX / CGFloat(image.width),
                                  y: (top + item.box.minY) / CGFloat(image.height),
                                  width: item.box.width / CGFloat(image.width),
                                  height: item.box.height / CGFloat(image.height)),
                      confidence: item.confidence)
            }
        }
    }

    public static func enlarged(_ image: CGImage, by factor: Int) -> CGImage? {
        let width = image.width * factor, height = image.height * factor
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Which staves are the lower staff of a system: joined to the staff
    /// above by one vertical line where both begin — the system's line,
    /// as a hymnal ties its bass staff to its treble, or a chart its two
    /// voices. A lead sheet's staves stand apart. The line is looked for
    /// within half a spacing of where the two staves' lines begin, inked
    /// down nearly every row between them; a lyric or a verse number
    /// there leaves rows white.
    static func lowerStaves(_ staves: [(band: CGRect, staff: CGRect)], in image: CGImage) -> Set<Int> {
        guard staves.count >= 2, let gray = grayscale(image) else { return [] }
        let width = image.width, height = image.height
        var lower = Set<Int>()
        for i in 1..<staves.count {
            let upper = staves[i - 1].staff, staff = staves[i].staff
            let spacing = staff.height * CGFloat(height) / 4
            guard let a = staffStart(upper, gray: gray, width: width, height: height),
                  let b = staffStart(staff, gray: gray, width: width, height: height),
                  CGFloat(abs(a - b)) <= spacing else { continue }
            let y0 = Int((upper.maxY * CGFloat(height)).rounded()) + 1
            let y1 = Int((staff.minY * CGFloat(height)).rounded()) - 1
            guard y1 > y0 else { continue }
            let reach = max(2, Int((spacing / 2).rounded()))
            let x0 = max(1, min(a, b) - reach), x1 = min(width - 2, max(a, b) + reach)
            guard x1 >= x0 else { continue }
            var paper: UInt8 = 0
            for y in y0...y1 { for x in x0...x1 { paper = max(paper, gray[y * width + x]) } }
            let ink = Int(paper) - 60
            let joined = (x0...x1).contains { x in
                var inked = 0
                for y in y0...y1 where (x - 1...x + 1).contains(where: { Int(gray[y * width + $0]) < ink }) { inked += 1 }
                return inked * 10 >= (y1 - y0 + 1) * 9
            }
            if joined { lower.insert(i) }
        }
        return lower
    }

    /// Below this many pixels between a staff's lines, in the file as it
    /// came, a page is too small to read its chords well, and the reader
    /// is told so. Hymnal pages 373 and 397 px across (3.4 and 3.9) gave
    /// 59% and 79% of their chords even read as well as they could be;
    /// the next smallest, 4.6, 96%. Every chart of the bench is 5.9 or more
    /// (2026-11-09).
    public static let smallestReadableSpacing: CGFloat = 4

    /// How far apart a page's staff lines are, in pixels of the file as it
    /// came: `factor`, how many times it has been enlarged since.
    public static func staffSpacing(in image: CGImage, enlargedBy factor: CGFloat = 1) -> CGFloat? {
        staves(in: image, enlargedBy: factor).first.map { $0.staff.height * CGFloat(image.height) / 4 / factor }
    }

    /// Strips just above each five-line staff, normalised — where a lead
    /// sheet prints its chords.
    static func staffBands(in image: CGImage) -> [CGRect] {
        staves(in: image).map(\.band)
    }

    /// A page's staff lines measured down its columns, as optical music
    /// recognition measures them: in each column every run of ink and the
    /// run of paper after it. The commonest pair, ink and paper, is one
    /// line to the next — the spacing — and the commonest run of ink in
    /// those pairs is a line's thickness. Notes, beams and text make runs
    /// of every length, but none as often as five lines across a page do.
    /// Zero where no column has two runs of ink.
    static func lineRuns(_ gray: [UInt8], width: Int, height: Int, columns: Range<Int>) -> (pair: Int, thickness: Int) {
        let cap = 160
        var pairs = [Int](repeating: 0, count: 2 * cap + 1)
        // Runs of ink by the pair they begin: pair × (cap + 1) + ink.
        var inkOfPair = [Int](repeating: 0, count: (2 * cap + 1) * (cap + 1))
        for x in columns {
            var y = 0, ink = 0
            while y < height {
                var paper = 0
                while y < height, gray[y * width + x] >= 225 { paper += 1; y += 1 }
                if ink > 0, y < height, ink <= cap, paper <= cap {
                    pairs[ink + paper] += 1
                    inkOfPair[(ink + paper) * (cap + 1) + ink] += 1
                }
                ink = 0
                while y < height, gray[y * width + x] < 225 { ink += 1; y += 1 }
            }
        }
        var pair = 0
        for p in 3..<pairs.count where pairs[p] > pairs[pair] { pair = p }
        guard pair > 0 else { return (0, 0) }
        var thickness = 0, most = 0
        for ink in 1...cap {
            var n = 0
            for p in (pair - 1)...min(2 * cap, pair + 1) { n += inkOfPair[p * (cap + 1) + ink] }
            if n > most { most = n; thickness = ink }
        }
        return (pair, thickness)
    }

    /// Each five-line staff on the page — its lines, top to bottom — and
    /// the strip above it where its chords sit. Normalised.
    ///
    /// A staff line is a row inked across the page: at least half of
    /// sixteen windows across it 40% inked, or three windows solid (the
    /// short last staff of a hymn). Judged window by window so a scan's
    /// slight skew, which leaves no single row half inked, still shows
    /// every line; at a light threshold, for lines printed thin and grey.
    /// Rows are grouped into lines, a run longer than a line is a block
    /// of text and dropped, and a run with a dip in it is two lines a
    /// beam joined. The page's line spacing is the commonest gap, and a
    /// staff is four or five lines at that spacing — four, because one
    /// line of a faint scan often falls short. This replaced a detector
    /// that needed all five lines half inked across the whole width,
    /// which found four of the eight staves on a team's scanned chart.
    /// `factor`: how many times the page was enlarged to be read — a line
    /// printed 4 rows thick is 8 at twice the size, and still a line.
    ///
    /// UNDER DENSE NOTES every row of a staff is inked — note heads, beams,
    /// and a JPEG's grey around them — and its lines run together into
    /// one block, dropped as text: a blog page read 0 of its 24 chords,
    /// its five staves found as one, with a spacing of 3.8 px against 8.5
    /// (2026-11-14). So the lines are also looked for in thin ink only —
    /// runs down a column no thicker than a staff line (`lineRuns`),
    /// which a note head or a beam is not — and the lines found either way
    /// are taken together. On 763 blog pages, the chords lying in a strip
    /// that is read went from 91.9% to 95.4%.
    public static func staves(in image: CGImage, enlargedBy factor: CGFloat = 1) -> [(band: CGRect, staff: CGRect)] {
        guard let gray = grayscale(image) else { return [] }
        let width = image.width, height = image.height
        guard width >= 32, height >= 32 else { return [] }

        let windows = 16
        let left = width * 3 / 100, right = width * 97 / 100
        let step = max(1, (right - left) / windows)
        let runs = lineRuns(gray, width: width, height: height, columns: left..<right)
        // Ink in runs down its column no thicker than a line, and half as
        // thick again: a scan's line is a row thicker in places.
        let thinRun = runs.thickness + max(1, runs.thickness / 2)
        var thin = [Bool](repeating: false, count: width * height)
        if runs.pair > 0 {
            for x in left..<right {
                var y = 0
                while y < height {
                    while y < height, gray[y * width + x] >= 225 { y += 1 }
                    let start = y
                    while y < height, gray[y * width + x] < 225 { y += 1 }
                    if y > start, y - start <= thinRun { for k in start..<y { thin[k * width + x] = true } }
                }
            }
        }
        // Per row, how many windows are 40% inked and how many 70% — by
        // all its ink, and by its thin ink alone. Thin ink is a line less
        // the notes on it, so a quarter of a window is enough: between
        // the lines of the densest staff there is almost none.
        struct Rows {
            var candidate: [Bool], score: [Double], solidWindows: [Int]
            init(_ height: Int) {
                candidate = [Bool](repeating: false, count: height)
                score = [Double](repeating: 0, count: height)
                solidWindows = [Int](repeating: 0, count: height)
            }
            mutating func judge(_ y: Int, _ inked: [Int], step: Int, wide share: Double) {
                var wide = 0, solid = 0, total = 0
                for n in inked {
                    let fraction = Double(n) / Double(step)
                    if fraction >= share { wide += 1 }
                    if fraction >= 0.7 { solid += 1 }
                    total += n
                }
                solidWindows[y] = solid
                if wide >= inked.count / 2 || solid >= 3 {
                    candidate[y] = true
                    score[y] = Double(total) / Double(step * inked.count)
                }
            }
        }
        var all = Rows(height), thinOnly = Rows(height)
        var rowInk = [Double](repeating: 0, count: height)
        var inked = [Int](repeating: 0, count: windows), inkedThin = [Int](repeating: 0, count: windows)
        for y in 0..<height {
            let row = y * width
            for w in 0..<windows {
                let x0 = left + w * step, x1 = min(right, x0 + step)
                var n = 0, t = 0
                for x in x0..<x1 where gray[row + x] < 225 {
                    n += 1
                    if thin[row + x] { t += 1 }
                }
                inked[w] = n
                inkedThin[w] = t
            }
            all.judge(y, inked, step: step, wide: 0.4)
            if runs.pair > 0 { thinOnly.judge(y, inkedThin, step: step, wide: 0.25) }
            rowInk[y] = Double(inked.reduce(0, +)) / Double(step * windows)
        }

        // Candidate rows into lines.
        func lines(_ rows: Rows, maxThick: Int) -> [(line: CGFloat, strength: Double)] {
            let candidate = rows.candidate, score = rows.score, solidWindows = rows.solidWindows
            // How strongly each line is inked: its run's peak.
            var found: [(line: CGFloat, strength: Double)] = []
            func add(_ a: Int, _ b: Int) {
                found.append((centre(a, b), (a...b).map { score[$0] }.max() ?? 0))
            }
            // The rows of a run solid across half the page or more, in pieces
            // no thicker than a line; nil when any piece is thicker.
            func solidPieces(_ from: Int, _ to: Int) -> [(Int, Int)]? {
                var pieces: [(Int, Int)] = []
                var a = from
                while a <= to {
                    guard solidWindows[a] >= windows / 2 else { a += 1; continue }
                    var b = a
                    while b + 1 <= to, solidWindows[b + 1] >= windows / 2 { b += 1 }
                    guard b - a + 1 <= maxThick else { return nil }
                    pieces.append((a, b))
                    a = b + 1
                }
                return pieces
            }
            func centre(_ a: Int, _ b: Int) -> CGFloat {
                var num = 0.0, den = 0.0
                for y in a...b { num += Double(y) * (score[y] + 1e-6); den += score[y] + 1e-6 }
                return CGFloat(num / den)
            }
            var y = 0
            while y < height {
                guard candidate[y] else { y += 1; continue }
                var end = y
                while end + 1 < height, candidate[end + 1] { end += 1 }
                let n = end - y + 1
                if n <= maxThick * 2 {
                    // Two lines a beam joined read as one run with a dip in it.
                    var cut = -1
                    if n >= 4 {
                        var low = Double.infinity
                        for k in (y + 1)..<end where score[k] < low { low = score[k]; cut = k }
                        let leftPeak = (y..<cut).map { score[$0] }.max() ?? 0
                        let rightPeak = ((cut + 1)...end).map { score[$0] }.max() ?? 0
                        if !(n > maxThick && low < 0.7 * min(leftPeak, rightPeak)) { cut = -1 }
                    }
                    if cut > 0 {
                        if cut - 1 >= y { add(y, cut - 1) }
                        if end >= cut + 1 { add(cut + 1, end) }
                    } else if n > maxThick, let pieces = solidPieces(y, end), pieces.count >= 2 {
                        // Two lines a spacing apart on a tiny page, blurred
                        // into one by the enlargement, with no dip deep enough
                        // between them.
                        for (a, b) in pieces { add(a, b) }
                    } else {
                        add(y, end)
                    }
                } else {
                    // Too long for a line: a block of text — or a staff whose
                    // notes are so close that the rows between its lines are
                    // inked too, and its five lines run together. A hymnal's
                    // first system did, under a row of note heads. Its lines
                    // still show as rows solid across half the page or more,
                    // which a block of text does not.
                    for (a, b) in solidPieces(y, end) ?? [] { add(a, b) }
                }
                y = end + 1
            }
            return found
        }
        // A line is a few rows thick; at twice the size, a few more. The
        // width alone does not say so: a hymnal page 741 wide, read at
        // twice the size, drew its lines 8-10 rows thick, and with the
        // limit taken from the width alone three of its eight staves were
        // dropped as text — whole rows of chords with them.
        let maxThick = max(Int((4 * factor).rounded()), width / 300)
        var merged = lines(all, maxThick: maxThick)
        // The lines thin ink shows where all the ink showed none: the ones
        // dense notes ran together. Thin ink alone loses lines too — on a
        // small page a note head is hardly thicker than a line, and the
        // line under it goes — so it adds to what all the ink found.
        if runs.pair > 0 {
            let near = max(1.5, CGFloat(runs.pair) / 4)
            for line in lines(thinOnly, maxThick: max(2, thinRun)) where !merged.contains(where: { abs($0.line - line.line) < near }) {
                merged.append(line)
            }
            merged.sort { $0.line < $1.line }
        }
        let lines = merged.map(\.line)
        let strength = merged.map(\.strength)
        guard lines.count >= 4 else { return [] }

        // The spacing: the commonest gap between lines, refined.
        var gaps: [CGFloat] = []
        for i in 1..<lines.count {
            let g = lines[i] - lines[i - 1]
            if g >= 3, g <= 80 { gaps.append(g) }
        }
        guard !gaps.isEmpty else { return [] }
        var histogram: [Int: Int] = [:]
        for g in gaps { histogram[Int(g.rounded()), default: 0] += 1 }
        // A tie goes to the smaller gap, a staff's own spacing, not the
        // one between staves. Left to the dictionary's order — new each
        // launch — a small page's spacing came out 3 one run and 7 the next.
        var mode = CGFloat(histogram.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }!.key)
        // Unless the columns measured it: lines found in pieces — a staff
        // under dense notes — leave gaps of every size, and the commonest
        // was half the spacing (3.8 px against 8.5 on a blog page).
        let pair = CGFloat(runs.pair)
        if runs.pair > 0, gaps.contains(where: { abs($0 - pair) <= pair * 0.25 }) { mode = pair }
        let near = gaps.filter { abs($0 - mode) <= mode * 0.25 }
        let spacing = near.reduce(0, +) / CGFloat(near.count)
        let tolerance = max(1.5, spacing * 0.3)

        // Four or five lines at the spacing make a staff.
        var used = [Bool](repeating: false, count: lines.count)
        var found: [(top: CGFloat, bottom: CGFloat)] = []
        // The longest stroke along a line, in pixels: gaps of a pixel or
        // two — a scan's dropout — bridged.
        func stroke(_ line: CGFloat) -> CGFloat {
            let y0 = max(0, Int(line.rounded()) - 1), y1 = min(height - 1, Int(line.rounded()) + 1)
            let bridge = max(2, Int(spacing / 4))
            var best = 0, start = -1, lastInk = -1
            for x in 0..<width {
                var dark = false
                for y in y0...y1 where gray[y * width + x] < 225 { dark = true; break }
                guard dark else { continue }
                if start < 0 || x - lastInk > bridge + 1 { start = x }
                lastInk = x
                best = max(best, x - start + 1)
            }
            return CGFloat(best)
        }
        for (i, top) in lines.enumerated() where !used[i] {
            // The lines at the spacing from this one down, seven places.
            let chain: [Int?] = [i] + (1...6).map { k in
                let want = top + CGFloat(k) * spacing
                return lines.indices.filter { !used[$0] && abs(lines[$0] - want) < tolerance }
                    .min { abs(lines[$0] - want) < abs(lines[$1] - want) }
            }
            func window(_ offset: Int) -> [Int] { chain[offset..<offset + 5].compactMap { $0 } }
            var members = window(0)
            guard members.count >= 4 else { continue }
            // Six or seven lines in a row: a row of small chords just
            // above a staff inks enough of the page to pass for a line or
            // two, and the staff was found a spacing too high, the chords
            // cut in half (a hymnal, 2026-11-09). The five with clearly
            // the most ink are the staff. Only close under the staff
            // above, where the strip is cut halfway: below a wide gap the
            // strip hangs from the staff's top line, and a staff found
            // that high still reads its chords — moved down, the strip
            // lost a chord set high above it.
            func ink(_ m: [Int]) -> Double { m.map { strength[$0] }.reduce(0, +) }
            let tight = found.last.map { top - $0.bottom < spacing * 8.5 } ?? false
            for offset in 1...2 where tight && chain[offset] != nil {
                let other = window(offset)
                if other.count >= 4, ink(other) > ink(members) + 0.3 { members = other }
            }
            // And most of a staff's lines are drawn in one stroke ten
            // spacings long at least — clef, key and a bar, the shortest
            // staff a chart ends on. Lyrics set at a staff's spacing break
            // into strokes a letter wide; a chord box's little staves are
            // shorter (both found as staves on a hymnal page).
            guard members.filter({ stroke(lines[$0]) >= spacing * 10 }).count >= 3 else { continue }
            let first = lines[members[0]]
            for m in members { used[m] = true }
            if let last = found.last, first < last.bottom + spacing * 0.5 { continue }
            found.append((first, first + 4 * spacing))
        }

        var bands: [(band: CGRect, staff: CGRect)] = []
        var previousBottom: CGFloat = 0
        for staff in found {
            // From well above the staff down to just above it; never
            // above the previous staff, whose notes and lyrics would
            // come along. Five line-gaps: where chords sit.
            // From well above the staff down to just above it — and below
            // the previous staff's lyrics, which hang two to four spacings
            // under it. When the staves are closer than that, halfway.
            let gap = staff.top - previousBottom
            var upper = previousBottom == 0 ? max(0, staff.top - spacing * 5)
                : gap >= spacing * 8.5 ? max(previousBottom + spacing * 4, staff.top - spacing * 4.5)
                : previousBottom + gap / 2
            // Halfway must not cut through ink: a hymnal sets its chords
            // in a gap of three spacings, nearer the staff below than
            // halfway allows for, and their tops were cut off. Up to the
            // first blank row, a spacing at most.
            if previousBottom > 0, gap < spacing * 8.5 {
                let from = Int(upper.rounded())
                let limit = Int(max(previousBottom + spacing * 0.5, upper - spacing).rounded(.up))
                if from < height, from >= limit, rowInk[from] >= 0.02,
                   let blank = stride(from: from, through: limit, by: -1).first(where: { rowInk[$0] < 0.02 }) {
                    upper = CGFloat(blank)
                }
            }
            let lower = staff.top - spacing * 0.2
            if lower > upper {
                bands.append((CGRect(x: 0, y: upper / CGFloat(height), width: 1, height: (lower - upper) / CGFloat(height)),
                              CGRect(x: 0, y: staff.top / CGFloat(height), width: 1, height: (staff.bottom - staff.top) / CGFloat(height))))
            }
            previousBottom = staff.bottom
        }
        return bands
    }

    /// Where a staff's lines begin, in pixels across: the first place,
    /// from the left, where eight spacings running show three of its five
    /// lines — the brace, the clef, the system's barline. Eight, because a
    /// Korean word beside the staff shows three for a spacing or two: its
    /// strokes stand at three heights. Each column is
    /// judged on its own, its lines anywhere within a spacing of where
    /// the staff was found (it was once found two thirds of a spacing
    /// off), and a line is a pixel well darker than the column's paper —
    /// its lightest pixel, which on a textured page or under a watermark
    /// is not white, and against which a scaled-down line is faint.
    /// Nil when nowhere does.
    static func staffStart(_ staff: CGRect, gray: [UInt8], width: Int, height: Int) -> Int? {
        let spacing = staff.height * CGFloat(height) / 4
        guard spacing >= 2 else { return nil }
        let top = staff.minY * CGFloat(height)
        let reach = Int(spacing.rounded(.up))
        let lines = (0..<5).map { Int((top + CGFloat($0) * spacing).rounded()) }
        let y0 = max(0, lines[0] - reach), y1 = min(height - 1, lines[4] + reach)
        func showsLines(_ x: Int) -> Bool {
            var paper: UInt8 = 0
            for y in y0...y1 { paper = max(paper, gray[y * width + x]) }
            let ink = Int(paper) - 25
            for shift in -reach...reach {
                var n = 0
                for line in lines {
                    let y = line + shift
                    if y >= 0, y < height, Int(gray[y * width + x]) < ink { n += 1 }
                }
                if n >= 3 { return true }
            }
            return false
        }
        let run = max(8, Int(spacing * 8))
        var shown = [Bool]()
        shown.reserveCapacity(width)
        var inRun = 0
        for x in 0..<width {
            shown.append(showsLines(x))
            if shown[x] { inRun += 1 }
            if x >= run, shown[x - run] { inRun -= 1 }
            if x >= run - 1, inRun * 5 >= run * 4 {
                // The run's first column that shows them.
                return (x - run + 1...x).first { shown[$0] }
            }
        }
        return nil
    }

    /// Every separate word of ink in a strip, read on its own.
    ///
    /// Long horizontal strokes — a volta bracket, a tie — are taken out
    /// first, or they join every chord under them into one word; and note
    /// stems rising from below, which change what a letter reads as.
    private static func readWordsAlone(in image: CGImage, band: CGRect) -> [Found] {
        let pixels = CGRect(x: 0, y: band.minY * CGFloat(image.height),
                            width: CGFloat(image.width),
                            height: band.height * CGFloat(image.height)).integral
        guard let crop = image.cropping(to: pixels) else { return [] }
        let width = crop.width, height = crop.height
        var gray = [UInt8](repeating: 255, count: width * height)
        guard let context = CGContext(
            data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return [] }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Erase long horizontal runs.
        let longRun = max(height * 2, width / 25)
        for y in 0..<height {
            var x = 0
            while x < width {
                guard gray[y * width + x] < 160 else { x += 1; continue }
                var end = x
                while end < width, gray[y * width + end] < 160 { end += 1 }
                if end - x >= longRun { for i in x..<end { gray[y * width + i] = 255 } }
                x = end
            }
        }
        // Erase note stems: thin strokes that cross the strip's bottom edge
        // from the staff below. One rising into the opening of a 「C」 made
        // it a 「G」 — 「C♯m」 read as 「G#m」 on a hymn page.
        if let page = grayscale(image) {
            let below = Int(pixels.maxY) + 1
            let stemWidth = max(2, height / 8)
            var x = 0
            while x < width {
                func crosses(_ x: Int) -> Bool {
                    below < image.height && gray[(height - 1) * width + x] < 160
                        && page[below * image.width + x] < 160
                }
                guard crosses(x) else { x += 1; continue }
                var end = x
                while end < width, crosses(end) { end += 1 }
                if end - x <= stemWidth {
                    for column in x..<end {
                        var y = height - 1
                        while y >= 0, gray[y * width + column] < 160 { gray[y * width + column] = 255; y -= 1 }
                    }
                }
                x = end
            }
        }
        guard let cleaned = context.makeImage() else { return [] }

        var ink = [Int](repeating: 0, count: width)
        for y in 0..<height { for x in 0..<width where gray[y * width + x] < 160 { ink[x] += 1 } }
        let gap = max(3, Int(Double(height) * 0.18))

        var out: [Found] = []
        // A segment thinner than a letter is a stem or a barline.
        for segment in segments(ink, minimumGap: gap) where segment.count >= max(3, height / 4) {
            let pad = height / 3
            let x0 = max(0, segment.lowerBound - pad), x1 = min(width, segment.upperBound + pad)
            guard let piece = cleaned.cropping(to: CGRect(x: x0, y: 0, width: x1 - x0, height: height)),
                  let ready = padded(piece, margin: height / 2, scale: 3) else { continue }
            var read = recognise(ready, languages: ["en-US"], strict: true).chords
            if read.isEmpty, let echoed = readRepeated(piece) { read = [echoed] }
            guard let chord = read.max(by: { $0.original.count < $1.original.count }) else { continue }
            // Where the ink is, vertically, in the strip.
            var top = height, bottom = 0
            for y in 0..<height {
                for x in segment where gray[y * width + x] < 160 { top = min(top, y); bottom = max(bottom, y); break }
            }
            guard bottom > top else { continue }
            out.append(Found(
                original: chord.original,
                box: CGRect(x: CGFloat(segment.lowerBound) / CGFloat(image.width),
                            y: band.minY + band.height * CGFloat(top) / CGFloat(height),
                            width: CGFloat(segment.count) / CGFloat(image.width),
                            height: band.height * CGFloat(bottom - top) / CGFloat(height)),
                confidence: chord.confidence))
        }
        return out
    }

    /// Whether a found symbol sits inside a drawn box — a rehearsal mark.
    private static func isBoxed(_ box: CGRect, in image: CGImage) -> Bool {
        guard let gray = grayscale(image) else { return false }
        let w = image.width, h = image.height
        let pad = box.height * 0.45
        let r = CGRect(x: (box.minX - pad * 0.6) * CGFloat(w), y: (box.minY - pad) * CGFloat(h),
                       width: (box.width + pad * 1.2) * CGFloat(w), height: (box.height + pad * 2) * CGFloat(h))
        let x0 = max(0, Int(r.minX)), x1 = min(w - 1, Int(r.maxX))
        let y0 = max(0, Int(r.minY)), y1 = min(h - 1, Int(r.maxY))
        guard x1 - x0 > 4, y1 - y0 > 4 else { return false }
        // A side counts as drawn when a line of ink runs most of its length
        // within a few pixels of it.
        func side(_ points: [(Int, Int)]) -> Bool {
            let inked = points.filter { gray[$0.1 * w + $0.0] < 140 }.count
            return Double(inked) / Double(max(points.count, 1)) > 0.7
        }
        func horizontal(near y: Int) -> Bool {
            (max(0, y - 3)...min(h - 1, y + 3)).contains { yy in side((x0...x1).map { ($0, yy) }) }
        }
        func vertical(near x: Int) -> Bool {
            (max(0, x - 3)...min(w - 1, x + 3)).contains { xx in side((y0...y1).map { (xx, $0) }) }
        }
        return horizontal(near: y0) && horizontal(near: y1) && vertical(near: x0) && vertical(near: x1)
    }

    /// The span of a box's columns holding ink in its upper 60% — where a
    /// chord's letters are, and what pokes up from below is not.
    /// Each line of ink inside a box, top to bottom — rows with ink, split
    /// where blank rows part them — as its top and bottom heights.
    static func inkLines(_ box: CGRect, in image: CGImage) -> [(minY: CGFloat, maxY: CGFloat, midY: CGFloat)] {
        guard let gray = grayscale(image) else { return [] }
        let w = image.width, h = image.height
        let x0 = max(0, Int(box.minX * CGFloat(w))), x1 = min(w - 1, Int(box.maxX * CGFloat(w)))
        let y0 = max(0, Int(box.minY * CGFloat(h))), y1 = min(h - 1, Int(box.maxY * CGFloat(h)))
        guard x1 > x0, y1 > y0 else { return [] }
        var lines: [(minY: CGFloat, maxY: CGFloat, midY: CGFloat)] = []
        var start: Int?
        for y in y0...(y1 + 1) {
            let inked = y <= y1 && (x0...x1).contains { gray[y * w + $0] < 128 }
            if inked, start == nil { start = y }
            if !inked, let s = start {
                lines.append((CGFloat(s) / CGFloat(h), CGFloat(y) / CGFloat(h), CGFloat(s + y) / 2 / CGFloat(h)))
                start = nil
            }
        }
        return lines
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    static func letterColumns(_ box: CGRect, in image: CGImage) -> CGRect {
        guard let gray = grayscale(image) else { return box }
        let w = image.width, h = image.height
        let x0 = max(0, Int(box.minX * CGFloat(w))), x1 = min(w - 1, Int(box.maxX * CGFloat(w)))
        let y0 = max(0, Int(box.minY * CGFloat(h))), y1 = min(h - 1, Int((box.minY + box.height * 0.6) * CGFloat(h)))
        guard x1 > x0, y1 > y0 else { return box }
        let inked = (x0...x1).filter { x in (y0...y1).contains { gray[$0 * w + x] < 128 } }
        guard let first = inked.first, let last = inked.last else { return box }
        return CGRect(x: CGFloat(first) / CGFloat(w), y: box.minY,
                      width: CGFloat(last - first + 1) / CGFloat(w), height: box.height)
    }

    /// Where a staff begins across the page: the left end of the longest
    /// stretch where at least three of its five lines are inked.
    public static func staffStart(_ staff: CGRect, in image: CGImage) -> CGFloat? {
        guard let gray = grayscale(image) else { return nil }
        let w = image.width, h = image.height
        let top = staff.minY * CGFloat(h), gap = staff.height * CGFloat(h) / 4
        let rows = (0..<5).map { Int((top + gap * CGFloat($0)).rounded()) }
        func onStaff(_ x: Int) -> Bool {
            rows.filter { y in (y - 1...y + 1).contains { $0 >= 0 && $0 < h && gray[$0 * w + x] < 200 } }.count >= 3
        }
        var best = (start: 0, length: 0), runStart = -1, missed = 0
        for x in 0...w {
            if x < w, onStaff(x) {
                if runStart < 0 { runStart = x }
                missed = 0
            } else if runStart >= 0 {
                missed += 1
                if missed > 3 || x == w {
                    let length = x - missed + 1 - runStart
                    if length > best.length { best = (runStart, length) }
                    runStart = -1; missed = 0
                }
            }
        }
        guard best.length > w / 4 else { return nil }
        return CGFloat(best.start) / CGFloat(w)
    }

    /// Whether the ink under a chord's box carries on, unbroken, from above
    /// a staff's top line to below it — a key-signature ♯ or ♭ does; a
    /// chord, printed above the staff with white under it, does not.
    static func runsIntoStaff(_ box: CGRect, staff: CGRect, in image: CGImage) -> Bool {
        guard let gray = grayscale(image) else { return false }
        let w = image.width, h = image.height
        let gap = staff.height / 4
        // Only a box that ends near this staff's top line.
        guard box.maxY > staff.minY - gap * 1.5, box.minY < staff.minY else { return false }
        let line = Int(staff.minY * CGFloat(h))
        let y0 = max(0, Int((staff.minY - gap * 0.4) * CGFloat(h)))
        let y1 = min(h - 1, Int((staff.minY + gap * 0.8) * CGFloat(h)))
        let x0 = max(0, Int(box.minX * CGFloat(w))), x1 = min(w - 1, Int(box.maxX * CGFloat(w)))
        guard y1 - y0 > 4, x1 > x0 else { return false }
        var rows = 0, inked = 0
        for y in y0...y1 where abs(y - line) > 2 {
            rows += 1
            if (x0...x1).contains(where: { gray[y * w + $0] < 128 }) { inked += 1 }
        }
        return rows > 0 && Double(inked) / Double(rows) >= 0.9
    }

    /// The last page's pixels, read many times per page. Keyed by the image
    /// itself, held: keyed by its address, a freed page's address was
    /// reused by the next one and handed back the old page's pixels — no
    /// staves found on a page full of them.
    private static var grayCache: (image: CGImage, pixels: [UInt8])?
    /// Two charts can be read at once — the one on the stand and the rest
    /// of a set being exported.
    private static let grayLock = NSLock()

    public static func grayscale(_ image: CGImage) -> [UInt8]? {
        grayLock.lock()
        let cached = grayCache
        grayLock.unlock()
        if let cached, cached.image === image { return cached.pixels }
        let width = image.width, height = image.height
        var gray = [UInt8](repeating: 255, count: width * height)
        guard let context = CGContext(
            data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        grayLock.lock(); grayCache = (image, gray); grayLock.unlock()
        return gray
    }

    private struct ChordLine { var items: [Found]; var minY: CGFloat; var maxY: CGFloat }

    /// Found chords grouped into lines by vertical overlap.
    private static func chordLines(_ found: [Found]) -> [ChordLine] {
        var lines: [ChordLine] = []
        for item in found.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let index = lines.lastIndex(where: { item.box.midY > $0.minY && item.box.midY < $0.maxY }) {
                lines[index].items.append(item)
                lines[index].minY = min(lines[index].minY, item.box.minY)
                lines[index].maxY = max(lines[index].maxY, item.box.maxY)
            } else {
                lines.append(ChordLine(items: [item], minY: item.box.minY, maxY: item.box.maxY))
            }
        }
        return lines
    }

    /// How many dark pixels each column of an image holds.
    private static func columnInk(_ image: CGImage) -> [Int]? {
        let width = image.width, height = image.height
        var gray = [UInt8](repeating: 255, count: width * height)
        guard let context = CGContext(
            data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var ink = [Int](repeating: 0, count: width)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where gray[row + x] < 128 { ink[x] += 1 }
        }
        return ink
    }

    /// Runs of inked columns, joined across gaps narrower than `minimumGap`.
    private static func segments(_ ink: [Int], minimumGap: Int) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start: Int?
        var lastInk = -minimumGap - 1
        for (x, count) in ink.enumerated() where count > 0 {
            if let s = start, x - lastInk > minimumGap {
                out.append(s..<(lastInk + 1))
                start = x
            } else if start == nil {
                start = x
            }
            lastInk = x
        }
        if let s = start { out.append(s..<(lastInk + 1)) }
        return out
    }

    /// The image enlarged and set on a white margin, the way a single
    /// symbol is easiest to read.
    /// The lines at the top of a page, largest type first: where a chart
    /// names its song. For splitting a 콘티 file onto the 순서.
    public static func titleLines(in image: CGImage) -> [String] {
        let top = CGRect(x: 0, y: 0, width: image.width, height: image.height * 35 / 100)
        guard let crop = image.cropping(to: top) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.minimumTextHeight = 0
        do { try VNImageRequestHandler(cgImage: crop, options: [:]).perform([request]) } catch { return [] }
        return (request.results ?? [])
            .compactMap { observation -> (String, CGFloat)? in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                // A chord line is no title.
                let words = text.split(separator: " ").map(String.init)
                if !words.isEmpty, words.allSatisfy({ ScoreChordText.parse(repairedChordWord($0)) != nil }) { return nil }
                // Nor a tempo mark or a row of symbols — 「♩= 68」 read as
                // 「68111/777」: a title is mostly letters.
                let letters = text.filter(\.isLetter).count
                guard letters >= 2, Double(letters) / Double(max(text.filter { !$0.isWhitespace }.count, 1)) >= 0.6
                else { return nil }
                return (text, observation.boundingBox.height)
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    /// A lone glyph read by showing it three times: 「F F F」.
    ///
    /// Vision reads words, and a single capital with nothing beside it —
    /// the 「F」 that opens a bar — often comes back as nothing at all, in
    /// either language, at any size. Three copies in a row are a line of
    /// text, and it reads them. Accepted only when the copies agree.
    public static func readRepeated(_ piece: CGImage) -> Found? {
        let gap = max(4, piece.height / 2)
        let margin = piece.height
        let scale = 3
        let width = (piece.width * 3 + gap * 2 + margin * 2) * scale
        let height = (piece.height + margin * 2) * scale
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        for copy in 0..<3 {
            let x = (margin + copy * (piece.width + gap)) * scale
            context.draw(piece, in: CGRect(x: x, y: margin * scale,
                                           width: piece.width * scale, height: piece.height * scale))
        }
        guard let image = context.makeImage() else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = 0
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } catch { return nil }
        var words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .flatMap { $0.split(separator: " ").map(String.init) }
            .map(repairedChordWord)
        // Read run together — 「CCC」 — the copies are still three.
        if words.count == 1, let only = words.first, only.count % 3 == 0, only.count >= 3 {
            let third = only.count / 3
            let pieces = (0..<3).map { String(only.dropFirst($0 * third).prefix(third)) }
            if Set(pieces).count == 1 { words = pieces }
        }
        guard words.count >= 2, let first = words.first,
              words.filter({ $0 == first }).count >= 2,
              ScoreChordText.parse(first) != nil else { return nil }
        return Found(original: first, box: CGRect(x: 0, y: 0, width: 1, height: 1), confidence: 0.5)
    }

    private static func padded(_ image: CGImage, margin: Int, scale: Int) -> CGImage? {
        let width = (image.width + margin * 2) * scale
        let height = (image.height + margin * 2) * scale
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: margin * scale, y: margin * scale,
                                       width: image.width * scale, height: image.height * scale))
        return context.makeImage()
    }

    /// One recognition pass: the chords it read, and the lines of Hangul,
    /// which mark where lyrics are and so where chords should be above.
    private static func recognise(_ image: CGImage, languages: [String],
                                  strict: Bool = false) -> (chords: [Found], lyricLines: [CGRect], koreanWords: [CGRect]) {
        let request = VNRecognizeTextRequest()
        // Accurate, not fast: chord symbols are small and this runs once
        // per page rather than per frame.
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false   // "Am" must not become "An"
        request.recognitionLanguages = languages
        request.minimumTextHeight = 0

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return ([], [], []) }

        var chords: [Found] = []
        var lyrics: [CGRect] = []
        var korean: [CGRect] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            if text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) {
                let b = observation.boundingBox
                lyrics.append(CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
            }
            let words = wordRanges(in: text)
            // Words of a line that is mostly Hangul, with two syllables or
            // more. A chord row read through Korean eyes picks up a stray
            // syllable — 「Em D9태」 — and judged word by word, 「태」 alone
            // was a lyric sitting on D9/F#, which was then dropped.
            let lineLetters = text.filter(\.isLetter)
            let lineHangul = lineLetters.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count
            let lyricLine = lineHangul >= 2 && Double(lineHangul) >= Double(lineLetters.count) * 0.6
            for range in words where lyricLine {
                let letters = text[range].filter(\.isLetter)
                let hangul = letters.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count
                guard hangul > 0, Double(hangul) >= Double(letters.count) * 0.6 else { continue }
                if let b = (try? candidate.boundingBox(for: range))?.boundingBox {
                    korean.append(CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
                }
            }
            // Reading one word cut out on its own, the whole read must be
            // that one chord. 「: C」 from a cut-out slur is not a C.
            if strict, words.count != 1 { continue }
            // Judged after repair: 「DIE」 is D/E and 「11.G」 is G, and the
            // checks below took them for an English word and for noise.
            let repaired = words.map { repairedChordWord(String(text[$0])) }
            // A phrase, not a chord line: 「Go to A」 — the A is a word
            // there. A Latin word of two letters or more that is not a
            // chord means the line is prose.
            let prose = repaired.contains { raw in
                let word = raw.trimmingCharacters(in: .punctuationCharacters)
                return word.count >= 2 && word.allSatisfy(\.isLetter)
                    && word.unicodeScalars.allSatisfy { $0.isASCII }
                    && ScoreChordText.parse(word) == nil
                    && !["intro", "outro", "ending", "verse", "chorus", "bridge", "coda"].contains(word.lowercased())
            }
            if prose {
                // An English lyric line, as a Hangul one is above: the
                // strip over it is read again (`bands`). Only Hangul lines
                // were, and on an English lead sheet a chord row Vision
                // passed over was never looked for.
                if words.count >= 3 {
                    let b = observation.boundingBox
                    lyrics.append(CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
                }
                continue
            }
            // A garbled line — 「A ä - d -」, Korean read as Latin — may
            // still contain a token that parses as a lone letter. On such a
            // line a single letter is noise, not a chord.
            let garbled = repaired.contains { word in
                ScoreChordText.parse(word) == nil && word.contains { $0.isLetter }
            }
            for (range, fixed) in zip(words, repaired) {
                var word = fixed
                // A lone lowercase letter standing on its own is a chord
                // Vision has lowered — "c" for C — since a Korean chart
                // has no English one-letter words. Never "b", which is a
                // flat sign as often as anything.
                if words.count == 1, word.count == 1, "acdefg".contains(word) {
                    word = word.uppercased()
                }
                guard ScoreChordText.parse(word) != nil else { continue }
                if garbled, word.count == 1 { continue }
                let box = (try? candidate.boundingBox(for: range))?.boundingBox
                    ?? estimatedBox(of: range, in: text, line: observation.boundingBox)
                chords.append(Found(
                    original: word,
                    // Vision's origin is bottom-left; flip it so the box
                    // can be drawn straight onto the image.
                    box: CGRect(x: box.minX, y: 1 - box.maxY,
                                width: box.width, height: box.height),
                    confidence: candidate.confidence))
            }
        }
        return (chords, lyrics, korean)
    }

    /// What OCR does to chord symbols on a lead sheet, undone:
    ///
    /// - a volta or its bracket in front — 「1.G」, 「11.G」, 「||2.G」,
    ///   「I3.G」 — or a stray dash, 「-D/E」;
    /// - the slash read as an I, l or | — 「DIE」 for D/E;
    /// - F♯ read as E♯ — the F's lower bar taken for an E's. E♯ and B♯
    ///   are spellings no worship chart uses, so a chord written that way
    ///   is a misreading, and F♯ / C♯ are what was printed.
    ///
    /// Measured on a real lead sheet: these alone were five of the missed
    /// chords on one page.
    static func repairedChordWord(_ raw: String) -> String {
        // 「(Fim)」: an optional chord is repaired inside its brackets, and
        // keeps them (ScoreChordText.optionalMarks).
        let marks = ScoreChordText.optionalMarks(raw)
        guard marks.opens || marks.closes else { return repairedBareWord(raw) }
        return ScoreChordText.marked(repairedBareWord(marks.bare), like: raw)
    }

    private static func repairedBareWord(_ raw: String) -> String {
        var word = raw
        if let match = word.range(of: #"^(?:[|Il1]*\d*\.|[-–|])+(?=[A-G])"#, options: .regularExpression) {
            word.removeSubrange(match)
        }
        // Symbols as charts print them, spelled before anything is
        // guessed: a dash after the root is a minor and a minus before a
        // number a flat — the guesses below took both for a ♯, 「E-7」 for
        // E♯7 (an F7) and 「C7-5」 for C7♯5.
        word = ScoreChordText.conventional(word)
        // The volta's number with its dot lost — 「11Am」 for 「1.Am」 —
        // when what follows is a chord on its own.
        if let match = word.range(of: #"^(?:[|Il1]{1,3}\d?|\d)\.?(?=[A-G])"#, options: .regularExpression),
           ScoreChordText.parse(String(word[match.upperBound...])) != nil {
            word.removeSubrange(match)
        }
        if word.range(of: #"^[A-G][#b]?(?:m|maj|sus|add|dim|aug|\d)*[Il|][A-G][#b]?$"#,
                      options: .regularExpression) != nil,
           let bar = word.lastIndex(where: { "Il|".contains($0) }) {
            word.replaceSubrange(bar...bar, with: "/")
        }
        // A printed ♯ the reader could not name: 「Gt」, 「G‡」, 「G＃」. No
        // chord is spelled with these, and 「G♯」 is what the page has — a
        // phone missed the G♯ on a hymn's third line every time.
        word = word.replacingOccurrences(of: #"^([A-G])[t‡†＃♯](?=$|m|7|/|sus|maj|dim|aug|add|\d)"#,
                                         with: "$1#", options: .regularExpression)
        word = word.replacingOccurrences(of: "E#", with: "F#").replacingOccurrences(of: "B#", with: "C#")
        // 「AM」: the engine's capital for 「Am」 — no chart writes A major
        // that way; 「M7」, major seventh, is left alone.
        word = word.replacingOccurrences(of: #"^([A-G][#b]?)M(?=$|/)"#, with: "$1m", options: .regularExpression)
        // A ♯ the engine named as some other letter — 「Fim」, 「E/GF」,
        // 「CF7/F」: one character right after a root that leaves nothing
        // a chord could be, where a ♯ makes one. The grammar decides.
        if ScoreChordText.parse(word) == nil {
            let chars = Array(word)
            // The letters the engine gives a ♯ — an F, an H, a t — and
            // marks that are no letter; never another chord letter.
            for i in chars.indices where i > 0 && "ABCDEFG".contains(chars[i - 1]) && (i == 1 || chars[i - 2] == "/")
                && (!chars[i].isLetter || "FHTtfil".contains(chars[i])) && !"#b/0123456789".contains(chars[i]) {
                var repaired = chars
                repaired[i] = "#"
                if ScoreChordText.parse(String(repaired)) != nil { return String(repaired) }
            }
            // Elsewhere — 「G/B_」, 「ma]7」 — a character no chord holds:
            // a stray mark, else the j, the slash or the ♯ that was printed.
            for i in chars.indices where i > 0 && !chars[i].isLetter && !chars[i].isNumber && !"#b/".contains(chars[i]) {
                for guess in ["", "j", "/", "#"] {
                    var repaired = chars
                    repaired.replaceSubrange(i...i, with: Array(guess))
                    if ScoreChordText.parse(String(repaired)) != nil { return String(repaired) }
                }
            }
        }
        return word
    }

    /// Adds what is new, by position: a box whose centre falls inside one
    /// already found is the same chord read again.
    private static func merge(_ incoming: [Found], into found: inout [Found]) {
        for item in incoming {
            let centre = CGPoint(x: item.box.midX, y: item.box.midY)
            let duplicate = found.firstIndex { existing in
                existing.box.insetBy(dx: -0.004, dy: -0.004).contains(centre)
                    || item.box.contains(CGPoint(x: existing.box.midX, y: existing.box.midY))
            }
            guard let duplicate else { found.append(item); continue }
            // The same chord, one read with its brackets: kept with them —
            // 「(E7)」 is an optional chord, and the first read lost that.
            let mine = ScoreChordText.optionalMarks(found[duplicate].original)
            let theirs = ScoreChordText.optionalMarks(item.original)
            if mine.bare == theirs.bare, !mine.opens, !mine.closes, theirs.opens || theirs.closes {
                found[duplicate] = Found(original: item.original, box: found[duplicate].box.union(item.box),
                                         confidence: found[duplicate].confidence)
            }
        }
    }

    /// Horizontal strips worth a second look, in normalised page space.
    private static func bands(chords: [Found], lyricLines: [CGRect]) -> [CGRect] {
        var strips: [CGRect] = []
        for chord in chords {
            let h = chord.box.height
            strips.append(CGRect(x: 0, y: chord.box.minY - h * 0.8,
                                 width: 1, height: h * 2.6))
        }
        // A line twice the height of the page's others is a chord row Vision
        // took into the lyric under it — 「G  D/F#  Em」 set tight above an
        // English line came back as one line of lyric, twice as tall, and
        // the strip above it read the blank over the chords. The lyric is
        // its foot, as tall as the others; the strip goes above that.
        let heights = lyricLines.map(\.height).sorted()
        let usual = heights.isEmpty ? 0 : heights[heights.count / 2]
        let lyricLines = lyricLines.map { line -> CGRect in
            guard heights.count >= 3, line.height > usual * 1.6 else { return line }
            return CGRect(x: line.minX, y: line.maxY - usual, width: line.width, height: usual)
        }
        for line in lyricLines {
            let h = line.height
            strips.append(CGRect(x: 0, y: line.minY - h * 1.7,
                                 width: 1, height: h * 1.9))
        }
        // Merge overlapping strips so one chord line is read once.
        let sorted = strips
            .map { $0.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
            .filter { !$0.isNull && $0.height > 0 }
            .sorted { $0.minY < $1.minY }
        var merged: [CGRect] = []
        for strip in sorted {
            if let last = merged.last, strip.minY < last.maxY - last.height * 0.3 {
                merged[merged.count - 1] = last.union(strip)
            } else {
                merged.append(strip)
            }
        }
        return merged
    }

    /// Ranges of the space-separated words in a line.
    static func wordRanges(in text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == " " {
                if let s = start { out.append(s..<index); start = nil }
            } else if start == nil {
                start = index
            }
            index = text.index(after: index)
        }
        if let s = start { out.append(s..<text.endIndex) }
        return out
    }

    /// The fallback when Vision has no box for a range: the word's share of
    /// the line by character count.
    private static func estimatedBox(of range: Range<String.Index>,
                                     in text: String,
                                     line: CGRect) -> CGRect {
        let total = CGFloat(max(text.count, 1))
        let from = CGFloat(text.distance(from: text.startIndex, to: range.lowerBound)) / total
        let width = CGFloat(text.distance(from: range.lowerBound, to: range.upperBound)) / total
        return CGRect(x: line.minX + line.width * from, y: line.minY,
                      width: line.width * width, height: line.height)
    }

    // MARK: - Key

    /// The semitones from the key a score is written in to the key the team
    /// plays it in, or nil when either cannot be told.
    ///
    /// The score's key is estimated as its most common chord root, which
    /// is right for the ordinary worship song and wrong for one that lives
    /// on its IV chord — so the result is shown as a starting point the
    /// reader can see and change, never applied silently.
    ///
    /// The shift is kept within −5…+6: G to F is −2, not +10, because a
    /// chart moved ten steps up reads the same and a person thinks of it as
    /// two down.
    public static func shift(fromScoreChords symbols: [String], toKey teamKey: String?) -> Int? {
        ScoreChordText.likelyRoot(of: symbols).flatMap { shift(fromRoot: $0, toKey: teamKey) }
    }

    /// The same, from a chart key already known — read from the file name,
    /// say — as a relative-major root.
    public static func shift(fromRoot source: Int, toKey teamKey: String?) -> Int? {
        guard let teamKey, var target = keyRoot(teamKey) else { return nil }
        // likelyRoot answers in major; a minor team key is compared as its
        // relative major — 「Em」 means the chart should sound in G's chords.
        if isMinorKey(teamKey) { target = (target + 3) % 12 }
        var shift = ((target - source) % 12 + 12) % 12
        if shift > 6 { shift -= 12 }
        return shift
    }

    /// Whether a key as typed names a minor key: 「Em」, 「F#m」, 「C minor」.
    static func isMinorKey(_ raw: String) -> Bool {
        let first = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "키", with: "").split(separator: " ")
        guard let token = first.first else { return false }
        if first.count > 1, ["minor", "min", "단조"].contains(first[1].lowercased()) { return true }
        return token.count > 1 && token.hasSuffix("m")
    }

    /// The root of a key as a leader types it — "A", "Bb", "F#m", "E major",
    /// "D키" — or nil.
    public static func keyRoot(_ raw: String) -> Int? {
        let cleaned = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "키", with: "")
            .replacingOccurrences(of: "♯", with: "#")
            .replacingOccurrences(of: "♭", with: "b")
        guard let first = cleaned.split(separator: " ").first else { return nil }
        var token = String(first)
        // "F#m" names a minor key, whose chords are spelled from F#.
        if token.count > 1, token.hasSuffix("m") { token.removeLast() }
        return ScoreChordText.parse(token).flatMap { $0.suffix.isEmpty ? $0.root : nil }
    }
}
