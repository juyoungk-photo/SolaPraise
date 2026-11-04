//
//  ChordProSheet.swift
//  SolaPraise
//
//  A chart's 코드표 as ChordPro sees a song: sections — 1절, 2절, 후렴 —
//  of lines, each line words, each chord set before the syllable it is
//  played on. What the 코드표 shows, and what goes out as a .chordpro file.
//
//  WHY CHORDPRO: it is how chord charts are written down everywhere else —
//  a plain text format that chord apps on any phone open, transpose and
//  print — and its way of laying a song out is the one musicians read
//  fastest: each verse whole, its chords over its own words, the chorus
//  once and named after. The 코드표 used to set every verse under one chord
//  line, note by note with dashes, as a hymnal does; a band reading it
//  mid-song had to find their verse's row in each line.
//
//  PARTS FROM THE BARS: how many verses are sung under each bar decides
//  where a part of the song begins — not the staff, since a printer starts
//  a new part mid-staff (two verses, then a chorus of three, on one line).
//  A part with several verses is written out once per verse. A song with
//  one such part and the rest sung once is a hymn: each verse, the refrain
//  once and named after the others. Anything else goes in the printed order.
//
//  LINES ARE PHRASES, NOT STAVES: a staff ends where the printer ran out
//  of room — mid-word (「하나 / 님」), or with the first words of the next
//  phrase hanging on its end. A verse is spaced as one run of Korean
//  (LyricSpacing), then broken where a singer breathes — after an ending
//  that closes a phrase (…네, …며), at a held note or a rest, at a repeat
//  — into lines that fit the width they are shown at (`layout`).
//
//  Foundation only: Tools/check-chordpro.swift runs it, and
//  Tools/bench-chord-chart.swift scores it on real charts.
//

import Foundation
import CoreGraphics

enum ChordProSheet {

    /// A chord and the lyrics it is played over, up to the next chord.
    struct Piece: Equatable {
        var chord: String?
        var text: String
    }

    /// One word as sung — the unit a line wraps at — with any chords that
    /// change inside it.
    struct Word: Equatable {
        var pieces: [Piece]
        /// The staff it was read from, for 가사 고치기.
        var system = 0
        /// How good a place this is to start a line: 0 inside a phrase,
        /// about 1 where one has just ended.
        var pause: Double = 0
        var repeatStart = false
        var repeatEnd = false
    }

    struct Line: Equatable {
        var words: [Word]
        /// The staff its first word was read from, for 가사 고치기.
        var system: Int
        var repeatStart = false
        var repeatEnd = false
        /// Chords only: an intro, an interlude.
        var isInstrumental: Bool { words.allSatisfy { $0.pieces.allSatisfy { $0.text.isEmpty } } }
    }

    struct Section: Equatable {
        enum Kind: Equatable { case verse, chorus, chorusAgain, plain }
        var kind: Kind
        var label: String?
        var lines: [Line]
    }

    struct Song: Equatable {
        var title: String?
        var key: String?
        var sections: [Section]
    }

    /// How wide a line of these words is drawn.
    typealias Measure = ([Word]) -> CGFloat

    /// A phone's 코드표 width, for a song laid out with no screen in view —
    /// the .chordpro file.
    static let defaultWidth: CGFloat = 370

    // MARK: - From the reading

    private struct Placed {
        let system: Int
        let bar: ScoreChart.Bar
        let verses: Int
    }

    static func song(systems: [ScoreChart.System], chord: (UUID) -> String?,
                     title: String? = nil, key: String? = nil,
                     width: CGFloat = defaultWidth, measure: Measure? = nil) -> Song {
        let measure = measure ?? estimatedWidth
        let bars: [Placed] = systems.enumerated().flatMap { index, system in
            system.bars.map { Placed(system: index, bar: $0, verses: verseCount($0)) }
        }
        guard bars.contains(where: { $0.verses > 0 || $0.bar.cells.contains { $0.chord != nil } }) else {
            return Song(title: title, key: key, sections: [])
        }

        // Parts: runs of bars with the same number of verses. A bar with
        // none — chords alone — belongs to the part it stands in; one bar
        // that disagrees with the bars either side is a misread, not a part.
        var counts = bars.map(\.verses)
        let firstSung = counts.firstIndex { $0 > 0 }
        for i in counts.indices where counts[i] == 0 {
            counts[i] = i > (firstSung ?? 0) ? counts[i - 1] : (firstSung.map { counts[$0] } ?? 1)
        }
        if counts.count > 2 {
            for i in 1..<counts.count - 1 where counts[i] != counts[i - 1] && counts[i - 1] == counts[i + 1] {
                counts[i] = counts[i - 1]
            }
        }
        var parts: [(verses: Int, bars: [Int])] = []
        for i in bars.indices {
            if let last = parts.last, last.verses == counts[i] {
                parts[parts.count - 1].bars.append(i)
            } else {
                parts.append((counts[i], [i]))
            }
        }
        // Chords before the first word — an intro — go with the first
        // verse only: it is not played again before each verse.
        let intro = Set(0..<(firstSung ?? 0))
        func lines(_ indices: [Int], verse: Int) -> [Line] {
            let used = indices.filter { verse == 0 || !intro.contains($0) }.map { bars[$0] }
            return layout(paragraph(used, verse: verse, chord: chord), width: width, measure: measure)
        }

        // Parts as the chart marks them — 「Verse」, 「Chorus」, 「Bridge」 over
        // the bar each starts — when it marks them: the printer's own word
        // for where a part begins, and its name (user, 2026-11-03).
        if let firstMark = bars.firstIndex(where: { $0.bar.mark != nil }) {
            return Song(title: title, key: key,
                        sections: marked(bars, from: firstMark, lines: lines))
        }

        var sections: [Section] = []
        let multi = parts.indices.filter { parts[$0].verses > 1 }
        guard let first = multi.first, let last = multi.last else {
            // One verse throughout: the song as it goes, no labels.
            let all = lines(Array(bars.indices), verse: 0)
            if !all.isEmpty { sections.append(Section(kind: .plain, lines: all)) }
            return Song(title: title, key: key, sections: sections)
        }
        let before = parts.indices.filter { $0 < first }, after = parts.indices.filter { $0 > last }
        if multi.count == 1, before.isEmpty || after.isEmpty {
            // A hymn: each verse, and the part sung once — the refrain —
            // after the first, named after the rest.
            let chorus = lines((before + after).flatMap { parts[$0].bars }, verse: 0)
            let chorusFirst = !before.isEmpty && !chorus.isEmpty
            if chorusFirst { sections.append(Section(kind: .chorus, label: "후렴", lines: chorus)) }
            for verse in 0..<parts[first].verses {
                let mine = lines(parts[first].bars, verse: verse)
                guard !mine.isEmpty else { continue }
                sections.append(Section(kind: .verse, label: "\(verse + 1)절", lines: mine))
                if !chorus.isEmpty {
                    sections.append(sections.contains { $0.kind == .chorus }
                                    ? Section(kind: .chorusAgain, label: "후렴", lines: [])
                                    : Section(kind: .chorus, label: "후렴", lines: chorus))
                }
            }
            return Song(title: title, key: key, sections: sections)
        }
        // Several parts of several verses — or a part sung once on both
        // sides of one: the printed order, each part written out per verse.
        for (index, part) in parts.enumerated() {
            guard part.verses > 1 else {
                let mine = lines(part.bars, verse: 0)
                if !mine.isEmpty { sections.append(Section(kind: .plain, lines: mine)) }
                continue
            }
            for verse in 0..<part.verses {
                let mine = lines(part.bars, verse: verse)
                guard !mine.isEmpty else { continue }
                sections.append(Section(kind: .verse, label: index == first ? "\(verse + 1)절" : "후렴 \(verse + 1)",
                                        lines: mine))
            }
        }
        return Song(title: title, key: key, sections: sections)
    }

    /// The song cut at its marks. Bars before the first mark go as they
    /// are, unnamed. A marked part with several verses under it is written
    /// out once per verse — 「Verse 1」, 「Verse 2」 — as the hymn path does.
    private static func marked(_ bars: [Placed], from firstMark: Int,
                               lines: ([Int], Int) -> [Line]) -> [Section] {
        var sections: [Section] = []
        if firstMark > 0 {
            let before = lines(Array(0..<firstMark), 0)
            if !before.isEmpty { sections.append(Section(kind: .plain, lines: before)) }
        }
        let starts = bars.indices.filter { bars[$0].bar.mark != nil }
        for (k, start) in starts.enumerated() {
            let indices = Array(start..<(k + 1 < starts.count ? starts[k + 1] : bars.count))
            let label = bars[start].bar.mark!
            // As many verses as half its bars have: a pickup of the next
            // part's first words under an intro's last bar is not a second
            // intro (거룩하신 전능의 주, 「Intro & Outro」).
            let counts = indices.map { bars[$0].verses }
            let verses = max(1, (1...max(1, counts.max() ?? 1)).last { v in counts.filter { $0 >= v }.count * 2 >= counts.count } ?? 1)
            for verse in 0..<verses {
                let mine = lines(indices, verse)
                guard !mine.isEmpty else { continue }
                let numbered = verses > 1 && !label.contains(where: \.isNumber)
                sections.append(Section(kind: kind(ofMark: label),
                                        label: numbered ? "\(label) \(verse + 1)" : label, lines: mine))
            }
        }
        return sections
    }

    /// A verse or a chorus, as ChordPro files them; anything else — a
    /// bridge, an interlude — a part of its own, named.
    static func kind(ofMark label: String) -> Section.Kind {
        let lower = label.lowercased()
        if lower.hasPrefix("verse") || lower.hasSuffix("절") { return .verse }
        if lower.hasPrefix("chorus") || lower.hasPrefix("refrain") || label.hasPrefix("후렴") { return .chorus }
        return .plain
    }

    /// How many verses are sung under a bar — 0 for chords only.
    static func verseCount(_ bar: ScoreChart.Bar) -> Int {
        let verses = bar.cells.map(\.syllables.count).max() ?? 0
        return (0..<verses).filter { verse in
            bar.cells.contains { verse < $0.syllables.count && !$0.syllables[verse].trimmingCharacters(in: .whitespaces).isEmpty }
        }.count
    }

    /// One verse sung over some bars, as words: spaced as Korean is
    /// written, chords before the syllables they are played on, and each
    /// word with how good a place it is to start a line.
    private static func paragraph(_ bars: [Placed], verse: Int, chord: (UUID) -> String?) -> [Word] {
        struct Slot {
            var chord: String?
            var syllable: String
            var held: Bool
            var system: Int
            var barStart: Bool
            var repeatStart: Bool
            var repeatEnd: Bool
            var at: CGFloat?
            var startsWord = false
        }
        var slots: [Slot] = []
        for placed in bars {
            var first = true
            let kept = slots.count
            for cell in placed.bar.cells {
                let name = cell.chord.flatMap(chord)
                let syllable = verse < cell.syllables.count ? cell.syllables[verse].trimmingCharacters(in: .whitespaces) : ""
                if name == nil && syllable.isEmpty { continue }
                slots.append(Slot(chord: name, syllable: syllable, held: cell.isHeld(verse), system: placed.system,
                                  barStart: first, repeatStart: first && placed.bar.repeatStart, repeatEnd: false,
                                  at: cell.at))
                first = false
            }
            if placed.bar.repeatEnd, slots.count > kept { slots[slots.count - 1].repeatEnd = true }
        }
        guard !slots.isEmpty else { return [] }
        // Spaced as written, and corrected (LyricSpacing) — the verse as
        // one run, so a word a staff broke in two is whole again.
        let sung = slots.indices.filter { !slots[$0].syllable.isEmpty }
        let spaced = LyricSpacing.space(sung.map { slots[$0].syllable })
        for (k, index) in sung.enumerated() {
            slots[index].syllable = spaced.syllables[k]
            slots[index].startsWord = spaced.startsWord[k]
        }

        // A long way to the next syllable on the same staff — twice the
        // usual — is a long note or a rest: a phrase may end there even
        // where no dash or chord says so.
        var steps: [CGFloat] = []
        var lastSung: (at: CGFloat, system: Int)?
        var far = Set<Int>()
        for (index, slot) in slots.enumerated() where !slot.syllable.isEmpty {
            if let at = slot.at, let last = lastSung, last.system == slot.system { steps.append(at - last.at) }
            if let at = slot.at { lastSung = (at, slot.system) }
            _ = index
        }
        let usual = steps.isEmpty ? nil : steps.sorted()[steps.count / 2]
        lastSung = nil
        for (index, slot) in slots.enumerated() where !slot.syllable.isEmpty {
            if let usual, let at = slot.at, let last = lastSung, last.system == slot.system, at - last.at > usual * 2 {
                far.insert(index)
            }
            if let at = slot.at { lastSung = (at, slot.system) }
        }

        var words: [Word] = []
        // Since the last word sung: a held note, a rest, a chord over no word.
        var rested = false
        // The last word with words in it — what a phrase ends on.
        var lastSungWord: Word?
        // A chord over a note held inside a word — 「사—랑」, the chord on
        // the dash — stays in the word, over the syllable after it.
        var inWord = Set<Int>()
        // Not after an ending that closes a phrase: 「드리네 — 주님」 is two
        // words a rest apart, whatever the spacing made of them.
        var sungBefore: String?
        for (index, slot) in slots.enumerated() {
            if !slot.syllable.isEmpty { sungBefore = slot.syllable; continue }
            guard let before = sungBefore, !closing.contains(before),
                  let next = slots[(index + 1)...].first(where: { !$0.syllable.isEmpty }),
                  !next.startsWord else { continue }
            inWord.insert(index)
        }
        for (index, slot) in slots.enumerated() {
            if far.contains(index) { rested = true }
            if inWord.contains(index), let name = slot.chord, !words.isEmpty {
                words[words.count - 1].pieces.append(Piece(chord: name, text: ""))
                continue
            }
            let continuing = index > 0 && inWord.contains(index - 1) && !slot.syllable.isEmpty
            // A chord over no syllable — a held note, a bar's rest — is a
            // word of its own; a syllable that starts a word starts one.
            let startsNew = !continuing && (words.isEmpty || slot.syllable.isEmpty || slot.startsWord
                || (words.last?.pieces.last.map { $0.text.isEmpty } ?? true))
            if continuing, slot.chord == nil {
                let last = words[words.count - 1].pieces.count - 1
                words[words.count - 1].pieces[last].text += slot.syllable
            } else if startsNew {
                var word = Word(pieces: [Piece(chord: slot.chord, text: slot.syllable)], system: slot.system,
                                repeatStart: slot.repeatStart)
                if let previous = words.last {
                    // A chord over the held end of a phrase stays with it:
                    // a line starts after it, not on it.
                    // The first words after chords alone — an intro of two or
                    // more; one is the chord the first word comes in on — start
                    // a line: the intro is a line of its own.
                    word.pause = slot.syllable.isEmpty && !slot.repeatStart
                        ? 0.05
                        : lastSungWord == nil && words.count > 1 ? mustBreak
                        : pause(after: lastSungWord ?? previous, rested: rested, barStart: slot.barStart,
                                pickup: rested && !slot.barStart && slots[(index + 1)...].prefix(3).contains { $0.barStart },
                                repeats: slot.repeatStart || previous.repeatEnd, newStaff: slot.system != previous.system)
                }
                words.append(word)
                if !slot.syllable.isEmpty { rested = false }
            } else if let name = slot.chord {
                words[words.count - 1].pieces.append(Piece(chord: name, text: slot.syllable))
            } else {
                let last = words[words.count - 1].pieces.count - 1
                words[words.count - 1].pieces[last].text += slot.syllable
            }
            if slot.repeatEnd { words[words.count - 1].repeatEnd = true }
            if slot.held || slot.syllable.isEmpty { rested = true }
            if !slot.syllable.isEmpty { lastSungWord = words[words.count - 1] }
        }
        return words
    }

    /// Endings after which a phrase is over — 「드리네」, 「합니다」, 「살리라」 —
    /// and those after which it often pauses — 「하며」, 「하나」.
    static let closing: Set<String> = ["네", "다", "라", "서", "요", "세", "멘", "까", "죠", "오"]
    static let pausing: Set<String> = ["며", "고", "니", "나", "도", "면", "리", "지", "해", "어", "아", "게", "로"]
    /// A pause at which a line must start: the first words after an intro.
    static let mustBreak = 2.0

    /// - pickup: after a rest, a note or two before the bar — the first
    ///   words of the next phrase, 「주님」 before the bar of 「사랑해」.
    private static func pause(after previous: Word, rested: Bool, barStart: Bool, pickup: Bool,
                              repeats: Bool, newStaff: Bool) -> Double {
        var score = 0.0
        let ending = previous.pieces.last { !$0.text.isEmpty }?.text.last.map(String.init) ?? ""
        if closing.contains(ending) { score += 1 } else if pausing.contains(ending) { score += 0.5 }
        if rested { score += 0.5 }
        if barStart { score += 0.2 }
        if pickup { score += 0.4 }
        if repeats { score += 0.6 }
        if newStaff { score += 0.15 }
        return score
    }

    // MARK: - Lines

    /// Words into lines no wider than `width`, broken where phrases end:
    /// a full line is not worth breaking a phrase for, and a short one is
    /// fine where a phrase ends. A word wider than the width has a line to
    /// itself.
    static func layout(_ words: [Word], width: CGFloat, measure: Measure) -> [Line] {
        let n = words.count
        guard n > 0 else { return [] }
        var best = [Double](repeating: .infinity, count: n + 1)
        var from = [Int](repeating: 0, count: n + 1)
        best[0] = 0
        for end in 1...n {
            for start in stride(from: end - 1, through: 0, by: -1) where best[start] < .infinity {
                // Never across a line that must start — after an intro.
                if start + 1 < end, words[start + 1].pause >= mustBreak { break }
                let wide = measure(Array(words[start..<end]))
                if wide > width && end - start > 1 { break }
                let fill = Double(min(wide / width, 1))
                // A line left short costs; the last of a verse may be short.
                var cost = end < n ? (1 - fill) * (1 - fill) : (fill < 0.25 ? 0.4 : 0)
                // Breaking here: cheap at the end of a phrase, dear inside one.
                if end < n { cost += 1.4 - min(words[end].pause, 1.6) }
                if best[start] + cost < best[end] {
                    best[end] = best[start] + cost
                    from[end] = start
                }
            }
        }
        var lines: [Line] = []
        var end = n
        while end > 0 {
            let start = from[end]
            let mine = Array(words[start..<end])
            lines.append(Line(words: mine, system: mine[0].system,
                              repeatStart: mine.first?.repeatStart ?? false,
                              repeatEnd: mine.last?.repeatEnd ?? false))
            end = start
        }
        return lines.reversed()
    }

    /// The row each word of a drawn line goes on, words `widths` wide with
    /// `spacing` between: a new row only when the next word does not fit.
    /// A line `layout` fitted stays one row when given back its own width —
    /// its gaps (9 × 1.35) sum a hair over that width in floating point,
    /// and its last word used to drop onto the next line's first.
    static func rows(_ widths: [CGFloat], width: CGFloat, spacing: CGFloat) -> [Int] {
        let slack: CGFloat = 0.5
        var rows: [Int] = []
        var row = 0, x: CGFloat = 0
        for wide in widths {
            if x > 0, x + wide > width + slack {
                row += 1
                x = 0
            }
            rows.append(row)
            x += wide + spacing
        }
        return rows
    }

    /// A section's lines laid out again for another width — the 코드표 on
    /// an iPad, or at a larger size.
    static func reflow(_ section: Section, width: CGFloat, measure: Measure) -> Section {
        var out = section
        out.lines = layout(section.lines.flatMap(\.words), width: width, measure: measure)
        return out
    }

    static let columnGap: CGFloat = 28

    /// How many columns of sections a 코드표 this wide takes, its words at
    /// `size` times their first size: two where each still holds what a
    /// phone's line holds, about 19 syllables. An iPad on its side at the
    /// first size, or upright with the words made smaller; a phone upright
    /// never.
    static func columns(width: CGFloat, size: CGFloat) -> Int {
        width >= 2 * 340 * size + columnGap ? 2 : 1
    }

    /// A line's width as the 코드표 draws it at its first size, from
    /// typical glyph widths — for when no screen measures it.
    static func estimatedWidth(_ words: [Word]) -> CGFloat {
        let gap: CGFloat = 9
        func text(_ s: String) -> CGFloat {
            s.reduce(0) { sum, c in
                sum + (c.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } ? 17 : (c == " " ? 5 : 10))
            }
        }
        var total: CGFloat = 0
        for (w, word) in words.enumerated() {
            for (p, piece) in word.pieces.enumerated() {
                var wide = text(piece.text)
                if let chord = piece.chord {
                    let needed = CGFloat(chord.count) * 12 + 6
                    wide = max(wide, p == word.pieces.count - 1 ? needed - gap : needed)
                }
                total += wide
            }
            if w < words.count - 1 { total += gap }
        }
        return total
    }

    // MARK: - As a .chordpro file

    static func text(_ song: Song) -> String {
        var out: [String] = []
        if let title = song.title { out.append("{title: \(title)}") }
        if let key = song.key { out.append("{key: \(key)}") }
        for section in song.sections {
            if !out.isEmpty { out.append("") }
            switch section.kind {
            case .verse: out.append("{start_of_verse: \(section.label ?? "")}")
            case .chorus: out.append("{start_of_chorus: \(section.label ?? "")}")
            case .chorusAgain:
                out.append("{chorus: \(section.label ?? "")}")
                continue
            case .plain: if let label = section.label { out.append("{comment: \(label)}") }
            }
            for line in section.lines { out.append(text(line)) }
            switch section.kind {
            case .verse: out.append("{end_of_verse}")
            case .chorus: out.append("{end_of_chorus}")
            default: break
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    static func text(_ line: Line) -> String {
        let words = line.words.map { word in
            word.pieces.map { piece in (piece.chord.map { "[\($0)]" } ?? "") + piece.text }.joined()
        }
        var text = words.joined(separator: " ")
        if line.repeatStart { text = "𝄆 " + text }
        if line.repeatEnd { text += " 𝄇" }
        return text
    }
}
