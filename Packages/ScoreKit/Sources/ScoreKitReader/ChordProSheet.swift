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
//  LINES ARE BARS TOO: a song is sung in fours, and a chart that keeps to
//  it reads at a glance (user, 2026-11-06: 4 or 8 bars to a line, plus the
//  pickup, chords by the bar). A line is as many bars as fit — four, eight
//  where a phrase runs that long, two on a phone that has no room for four
//  — cut at a bar, with the words that lead into the next bar carried over
//  to start the next line. `draw` sets them on columns, so a bar stands
//  under the bar above it. Which bars are real is judged here too: a stem
//  read as a barline splits a bar in two (`barNumbers`).
//
//  Foundation only: Tools/check-chordpro.swift runs it, and
//  Tools/bench-chord-chart.swift scores it on real charts.
//

import Foundation
import CoreGraphics

public enum ChordProSheet {

    /// A chord and the lyrics it is played over, up to the next chord.
    public struct Piece: Equatable {
        public var chord: String?
        public var text: String
        /// The bar of the song it is sung in (`barNumbers`).
        public var bar = 0
        /// The bar it starts opens a repeat.
        public var repeatStart = false
    }

    /// One word as sung — the unit a line wraps at — with any chords that
    /// change inside it.
    public struct Word: Equatable {
        public var pieces: [Piece]
        /// The staff it was read from, for 가사 고치기.
        public var system = 0
        /// How good a place this is to start a line: 0 inside a phrase,
        /// about 1 where one has just ended.
        public var pause: Double = 0
        public var repeatStart = false
        public var repeatEnd = false
    }

    public struct Line: Equatable {
        public var words: [Word]
        /// The staff its first word was read from, for 가사 고치기.
        public var system: Int
        /// The first bar it stands on, and how many: pieces before that bar
        /// are its pickup. Nil for a line that is not on bars — one bar too
        /// wide for the screen, broken into lines of words.
        public var firstBar: Int? = nil
        public var bars = 0
        /// Chords only: an intro, an interlude.
        public var isInstrumental: Bool { words.allSatisfy { $0.pieces.allSatisfy { $0.text.isEmpty } } }
    }

    public struct Section: Equatable {
        public enum Kind: Equatable { case verse, chorus, chorusAgain, plain }
        public var kind: Kind
        public var label: String?
        public var lines: [Line]
    }

    public struct Song: Equatable {
        public var title: String?
        public var key: String?
        public var sections: [Section]
    }

    /// How wide a line of these words is drawn.
    public typealias Measure = ([Word]) -> CGFloat

    /// A phone's 코드표 width, for a song laid out with no screen in view —
    /// the .chordpro file.
    public static let defaultWidth: CGFloat = 370

    // MARK: - From the reading

    private struct Placed {
        let system: Int
        let bar: ScoreChart.Bar
        let verses: Int
        /// The bar of the song it belongs to: printed bars that are one bar
        /// share a number.
        let number: Int
    }

    public static func song(systems: [ScoreChart.System], chord: (UUID) -> String?,
                     title: String? = nil, key: String? = nil,
                     width: CGFloat = defaultWidth, measure: Measure? = nil) -> Song {
        let measure = measure ?? estimatedWidth
        let numbers = barNumbers(systems)
        let printed = systems.enumerated().flatMap { index, system in system.bars.map { (index, $0) } }
        let bars: [Placed] = printed.enumerated().map { k, entry in
            Placed(system: entry.0, bar: entry.1, verses: verseCount(entry.1), number: numbers[k])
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
            var bar: Int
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
                                  bar: placed.number, barStart: first, repeatStart: first && placed.bar.repeatStart, repeatEnd: false,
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
                words[words.count - 1].pieces.append(Piece(chord: name, text: "", bar: slot.bar))
                continue
            }
            let continuing = index > 0 && inWord.contains(index - 1) && !slot.syllable.isEmpty
            // A chord over no syllable — a held note, a bar's rest — is a
            // word of its own; a syllable that starts a word starts one.
            let startsNew = !continuing && (words.isEmpty || slot.syllable.isEmpty || slot.startsWord
                || (words.last?.pieces.last.map { $0.text.isEmpty } ?? true))
            // Within a word a new bar starts a new piece: the line may be
            // cut at that bar, and the bar drawn between the two.
            func sing(_ slot: Slot) {
                let last = words[words.count - 1].pieces.count - 1
                if words[words.count - 1].pieces[last].bar == slot.bar {
                    words[words.count - 1].pieces[last].text += slot.syllable
                } else {
                    words[words.count - 1].pieces.append(Piece(chord: nil, text: slot.syllable, bar: slot.bar,
                                                               repeatStart: slot.repeatStart))
                }
            }
            if continuing, slot.chord == nil {
                sing(slot)
            } else if startsNew {
                var word = Word(pieces: [Piece(chord: slot.chord, text: slot.syllable, bar: slot.bar,
                                               repeatStart: slot.repeatStart)], system: slot.system,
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
                words[words.count - 1].pieces.append(Piece(chord: name, text: slot.syllable, bar: slot.bar,
                                                           repeatStart: slot.repeatStart))
            } else {
                sing(slot)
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

    /// Which bar of the song each printed bar is, staff by staff in order.
    /// The same number where print or reading split one bar in two: a stem
    /// taken for a barline leaves a sliver — 「[D/F#]앞 | 도 보이지」 — and
    /// a bar a staff could not finish carries its last notes to the next —
    /// 「…다 ‖ 선 하 | [A]신」. Those are too narrow to be a bar, and start
    /// with no chord of their own. A narrow bar with a chord stands: 「Intro」
    /// is often set small.
    static func barNumbers(_ systems: [ScoreChart.System]) -> [Int] {
        var numbers: [Int] = []
        var number = -1
        var previous: (bar: ScoreChart.Bar, narrow: Bool)?
        for system in systems {
            let narrow = narrowBars(system)
            for (index, bar) in system.bars.enumerated() {
                let sung = bar.cells.first { $0.chord != nil || $0.syllables.contains { !$0.isEmpty } }
                let joins: Bool
                if let previous, let sung, sung.chord == nil, bar.mark == nil, !bar.repeatStart, !previous.bar.repeatEnd {
                    joins = (!bar.cells.contains { $0.chord != nil } && narrow[index]) || previous.narrow
                } else {
                    joins = false
                }
                if !joins { number += 1 }
                numbers.append(number)
                previous = (bar, narrow[index])
            }
        }
        return numbers
    }

    /// The bars of a staff less than half as wide as its usual bar, by where
    /// their notes stand: a bar reaches to the next bar's first note.
    private static func narrowBars(_ system: ScoreChart.System) -> [Bool] {
        let starts = system.bars.map { $0.cells.compactMap(\.at).first }
        let notes = system.bars.flatMap { $0.cells.compactMap(\.at) }
        let steps = zip(notes.dropFirst(), notes).map { $0 - $1 }.sorted()
        let step = steps.isEmpty ? 0 : steps[steps.count / 2]
        let spans: [CGFloat?] = system.bars.indices.map { index in
            guard let start = starts[index] else { return nil }
            if let next = starts[(index + 1)...].compactMap({ $0 }).first { return next - start }
            return (system.bars[index].cells.compactMap(\.at).last ?? start) - start + step
        }
        let known = spans.compactMap { $0 }.sorted()
        guard !known.isEmpty else { return system.bars.map { _ in false } }
        let usual = known[known.count / 2]
        return spans.map { $0.map { $0 < usual / 2 } ?? false }
    }

    /// Words into lines of bars no wider than `width`: four to a line, or
    /// eight where the line between would break a phrase; two where four do
    /// not fit, and whatever is left over at the end of a part. A bar too
    /// wide alone is broken into lines of words.
    static func layout(_ words: [Word], width: CGFloat, measure: Measure) -> [Line] {
        let n = words.count
        let numbers = words.flatMap(\.pieces).map(\.bar)
        guard n > 0, var first = numbers.min(), let last = numbers.max() else { return [] }
        // The part's first bar, with words and no chord: its pickup.
        let opening = words.flatMap(\.pieces).filter { $0.bar == first }
        if last > first, opening.allSatisfy({ $0.chord == nil }), opening.contains(where: { !$0.text.isEmpty }) {
            first += 1
        }
        let cuts = Array(first...last + 1)
        let starts = cuts.map { cut in
            cut == first ? 0 : cut == last + 1 ? n : lineStart(words, at: cut)
        }
        // A line never runs past a repeat's end, or the end of an intro.
        var must = Set<Int>()
        for (index, word) in words.enumerated() {
            if word.repeatEnd, let bar = word.pieces.last?.bar { must.insert(bar + 1) }
            if word.pause >= mustBreak, let k = starts.firstIndex(of: index) { must.insert(cuts[k]) }
        }

        func solve(limit: Int) -> [(start: Int, end: Int)]? {
            var best = [Double](repeating: .infinity, count: cuts.count)
            var from = [Int](repeating: 0, count: cuts.count)
            best[0] = 0
            for end in cuts.indices.dropFirst() {
                for start in stride(from: end - 1, through: max(0, end - limit), by: -1) {
                    if start + 1 < end, must.contains(cuts[start + 1]) { break }
                    guard best[start] < .infinity, starts[start] < starts[end] else { continue }
                    let count = end - start
                    if count > 1, measure(Array(words[starts[start]..<starts[end]])) > width { continue }
                    var cost = barsCost[count] ?? 2
                    if end == cuts.count - 1 {
                        // The end of a part comes out as it comes out.
                        if count < 4 { cost = min(cost, 0.2) }
                    } else if !must.contains(cuts[end]) {
                        cost += (1.4 - min(words[starts[end]].pause, 1.6)) / 2
                    }
                    if best[start] + cost < best[end] {
                        best[end] = best[start] + cost
                        from[end] = start
                    }
                }
            }
            guard best[cuts.count - 1] < .infinity else { return nil }
            var spans: [(start: Int, end: Int)] = []
            var end = cuts.count - 1
            while end > 0 {
                spans.insert((from[end], end), at: 0)
                end = from[end]
            }
            return spans
        }
        guard var spans = solve(limit: 8) else { return wrap(words, width: width, measure: measure) }
        // A part too tight for four goes in twos throughout, not a four
        // wherever one happens to fit: it is the same from line to line. One
        // short line among fours is a phrase, not a tight part; a lone bar
        // before a repeat, or a part's last line, does not count.
        if spans.dropLast().filter({ (2..<4).contains($0.end - $0.start) }).count * 3 > spans.count,
           let twos = solve(limit: 2) {
            spans = twos
        }
        return spans.flatMap { span -> [Line] in
            let mine = Array(words[starts[span.start]..<starts[span.end]])
            return measure(mine) > width
                ? wrap(mine, width: width, measure: measure)
                : [Line(words: mine, system: mine[0].system, firstBar: cuts[span.start], bars: span.end - span.start)]
        }
    }

    /// What a line of so many bars costs: four is the norm, eight a long
    /// phrase, two half of one; the odd counts only where nothing else fits.
    private static let barsCost: [Int: Double] = [1: 1.2, 2: 0.35, 3: 1.2, 4: 0, 5: 1.5, 6: 1.1, 7: 1.5, 8: 0.5]

    /// The word a line starting at this bar starts with. A word reaching
    /// into the bar comes whole, and so do the words before it that lead
    /// in — the pickup, sung with no chord after a rest at the end of the
    /// bar before: 「[G] 주님 뜻|[G]대로」. Not a word that closes a phrase,
    /// and not the bar's whole contents: that is the bar.
    private static func lineStart(_ words: [Word], at bar: Int) -> Int {
        let reaching = words.firstIndex { ($0.pieces.last?.bar ?? 0) >= bar } ?? words.count
        var lead = reaching
        while lead > 0, leadsIn(words[lead - 1], bar: bar - 1) { lead -= 1 }
        for index in lead..<max(lead, reaching) {
            guard index > 0, words[index - 1].pieces.last?.bar == bar - 1 else { continue }
            if words[index - 1].pieces.allSatisfy(\.text.isEmpty) || words[index].pause >= 0.5 { return index }
        }
        return reaching
    }

    private static func leadsIn(_ word: Word, bar: Int) -> Bool {
        let ending = word.pieces.last { !$0.text.isEmpty }?.text.last.map(String.init)
        return word.pieces.allSatisfy { $0.bar == bar && $0.chord == nil && !$0.text.isEmpty }
            && !word.repeatEnd && !closing.contains(ending ?? "")
    }

    /// A line of these words as a screen with these sizes draws it: a sung
    /// line as it flows, a line of chords alone in bars at their narrowest.
    public static func naturalWidth(_ words: [Word], metrics: Metrics) -> CGFloat {
        let bars = words.flatMap(\.pieces).map(\.bar)
        let line = Line(words: words, system: 0, firstBar: bars.min(), bars: (bars.max() ?? 0) - (bars.min() ?? 0) + 1)
        guard line.isInstrumental else { return flowing(line, metrics: metrics).width }
        return barEntries(line).reduce(0) { $0 + placed($1, metrics: metrics, gap: metrics.wordGap).width + metrics.barPad * 2 }
    }

    /// Words into lines no wider than `width`, broken where phrases end:
    /// a full line is not worth breaking a phrase for, and a short one is
    /// fine where a phrase ends. A word wider than the width has a line to
    /// itself.
    private static func wrap(_ words: [Word], width: CGFloat, measure: Measure) -> [Line] {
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
            lines.append(Line(words: mine, system: mine[0].system))
            end = start
        }
        return lines.reversed()
    }

    // MARK: - On the page

    /// What a screen measures text with, and how far apart it wants things.
    public struct Metrics {
        public var lyric: (String) -> CGFloat
        public var chord: (String) -> CGFloat
        /// A repeat sign.
        public var mark: CGFloat
        public var wordGap: CGFloat
        /// The least between one chord and the next.
        public var chordGap: CGFloat
        /// Inside a bar, from each of its barlines.
        public var barPad: CGFloat

        public init(lyric: @escaping (String) -> CGFloat, chord: @escaping (String) -> CGFloat,
                    mark: CGFloat, wordGap: CGFloat, chordGap: CGFloat, barPad: CGFloat) {
            self.lyric = lyric
            self.chord = chord
            self.mark = mark
            self.wordGap = wordGap
            self.chordGap = chordGap
            self.barPad = barPad
        }
    }

    /// A line placed: x from the block's left edge, in points.
    public struct Drawn: Equatable {
        public struct Item: Equatable {
            public var chord: String?
            public var text: String
            public var x: CGFloat
        }
        public struct Mark: Equatable {
            public var symbol: String
            public var x: CGFloat
            /// In the chords' row rather than the words': a repeat that
            /// starts inside a word, 「뜻𝄆대로」, kept out of the word.
            public var overChords = false
        }
        public var line: Line
        public var items: [Item] = []
        public var marks: [Mark] = []
        public var barlines: [CGFloat] = []
        public var width: CGFloat = 0
    }

    /// One bar's worth of a line, in order.
    private struct Entry {
        var chord: String?
        var text: String
        var startsWord: Bool
        var repeatStart: Bool
        var repeatEnd: Bool
    }

    /// A line's pieces by bar — the pickup first where it has one, then its
    /// bars, an empty one where nothing is written in it. Off bars, or for
    /// measuring, whatever bars its pieces happen to be in.
    private static func barEntries(_ line: Line, bars count: Int? = nil) -> [[Entry]] {
        var byBar: [Int: [Entry]] = [:]
        for word in line.words {
            for (p, piece) in word.pieces.enumerated() {
                let closes = word.repeatEnd && p == word.pieces.count - 1
                byBar[piece.bar, default: []].append(
                    Entry(chord: piece.chord, text: piece.text, startsWord: p == 0,
                          repeatStart: piece.repeatStart, repeatEnd: closes))
            }
        }
        guard let count, let first = line.firstBar else {
            return byBar.keys.sorted().compactMap { byBar[$0] }
        }
        let pickup = byBar.filter { $0.key < first }.keys.sorted().flatMap { byBar[$0] ?? [] }
        return [pickup] + (0..<count).map { byBar[first + $0] ?? [] }
    }

    /// A bar's pieces from its left edge, each chord clear of the one before
    /// and any word clear of a chord over no word. `gap` between words.
    /// `hang`: a repeat's start goes in the chords' row, just before its
    /// chord and over the words before it where there is room, so a word
    /// it starts inside stays whole.
    private static func placed(_ entries: [Entry], metrics: Metrics, gap: CGFloat, hang: Bool = false)
        -> (xs: [CGFloat], marks: [Drawn.Mark], width: CGFloat) {
        var xs: [CGFloat] = []
        var marks: [Drawn.Mark] = []
        var lyricEnd: CGFloat = 0, chordEnd: CGFloat = 0
        for (index, entry) in entries.enumerated() {
            var x = lyricEnd + (entry.startsWord && index > 0 ? gap : 0)
            if entry.repeatStart, hang {
                x = max(x, chordEnd + metrics.mark + 4)
                marks.append(Drawn.Mark(symbol: "𝄆", x: x - metrics.mark - 4, overChords: true))
                chordEnd = max(chordEnd, x)
            } else if entry.repeatStart {
                marks.append(Drawn.Mark(symbol: "𝄆", x: x))
                x += metrics.mark + 4
            }
            if entry.chord != nil { x = max(x, chordEnd) }
            xs.append(x)
            lyricEnd = x + metrics.lyric(entry.text)
            if let chord = entry.chord {
                let wide = metrics.chord(chord)
                chordEnd = x + wide + metrics.chordGap
                if entry.text.isEmpty { lyricEnd = x + wide }
            }
            if entry.repeatEnd {
                marks.append(Drawn.Mark(symbol: "𝄇", x: lyricEnd + 4))
                lyricEnd += metrics.mark + 4
            }
        }
        let chords = entries.contains { $0.chord != nil } ? chordEnd - metrics.chordGap : 0
        return (xs, marks, max(lyricEnd, chords))
    }

    /// Columns for these lines: the pickups' width, then the bars — as even
    /// as their words let them, sharing the room `count` bars would have,
    /// each no wider than `barLimit`. Nil if they do not fit in `width`.
    private static func columns(_ lines: [Line], pickup least0: CGFloat = 0, count: Int,
                                width: CGFloat, barLimit: CGFloat, metrics: Metrics)
        -> (pickup: CGFloat, bars: [CGFloat])? {
        var pickup = least0
        var least: [CGFloat] = []
        for line in lines where line.firstBar != nil {
            let entries = barEntries(line, bars: line.bars)
            if !entries[0].isEmpty {
                pickup = max(pickup, placed(entries[0], metrics: metrics, gap: metrics.wordGap).width + metrics.barPad)
            }
            for (index, bar) in entries.dropFirst().enumerated() {
                let wide = placed(bar, metrics: metrics, gap: metrics.wordGap).width + metrics.barPad * 2
                if index < least.count { least[index] = max(least[index], wide) } else { least.append(wide) }
            }
        }
        guard !least.isEmpty else { return (pickup, []) }
        guard pickup + least.reduce(0, +) <= width + 0.5 else { return nil }
        // The room shared evenly, a bar that needs more taking it first. A
        // part of fewer bars keeps a full line's measure, not all the width.
        let drawnBars = least.count
        least += [CGFloat](repeating: 0, count: max(0, count - drawnBars))
        var bars = least
        var open = Array(least.indices)
        var room = min(width - pickup, barLimit * CGFloat(least.count))
        while !open.isEmpty {
            let share = room / CGFloat(open.count)
            let wide = open.filter { least[$0] > share }
            if wide.isEmpty {
                for index in open { bars[index] = share }
                break
            }
            room -= wide.reduce(0) { $0 + least[$1] }
            open.removeAll { wide.contains($0) }
        }
        return (pickup, Array(bars.prefix(drawnBars)))
    }

    /// Parts' lines set out. A sung line reads as a sentence: its words one
    /// after another at their usual spacing, each chord over the syllable it
    /// is played on, the words pushed apart only where chords need the room
    /// (user, 2026-11-22, from a chord sheet that "reads naturally, giving
    /// up a little of the bar-by-bar accuracy"). Bars still decide where a
    /// line breaks; no barline cuts through the words, and nothing is spread
    /// to a grid. A line of chords alone — an intro, an interlude — is
    /// counted in bars, so it keeps them: one set of columns for all of
    /// them, as wide as the sung lines.
    public static func draw(_ parts: [[Line]], width: CGFloat, barLimit: CGFloat, metrics: Metrics) -> [[Drawn]] {
        let all = parts.flatMap { $0 }
        let counted = all.filter { $0.isInstrumental && $0.firstBar != nil }
        let sung = all.filter { !($0.isInstrumental && $0.firstBar != nil) }.map { flowing($0, metrics: metrics).width }
        let count = counted.map(\.bars).max() ?? 0
        let grid = columns(counted, count: count, width: min(width, sung.max() ?? width), barLimit: barLimit, metrics: metrics)
            ?? columns(counted, count: count, width: width, barLimit: barLimit, metrics: metrics)
        return parts.map { lines in
            lines.map { line in
                guard line.isInstrumental, line.firstBar != nil,
                      let grid = grid ?? columns([line], count: line.bars, width: width, barLimit: barLimit, metrics: metrics) else {
                    return flowing(line, metrics: metrics)
                }
                return drawn(line, grid: grid, metrics: metrics)
            }
        }
    }

    private static func drawn(_ line: Line, grid: (pickup: CGFloat, bars: [CGFloat]), metrics: Metrics) -> Drawn {
        var out = Drawn(line: line)
        let entries = barEntries(line, bars: line.bars)
        // The pickup right up against the bar it leads into.
        let pickup = placed(entries[0], metrics: metrics, gap: metrics.wordGap)
        let start = grid.pickup - metrics.barPad - pickup.width
        for (entry, x) in zip(entries[0], pickup.xs) {
            out.items.append(Drawn.Item(chord: entry.chord, text: entry.text, x: start + x))
        }
        var left = grid.pickup
        out.barlines.append(left)
        for (index, bar) in entries.dropFirst().enumerated() {
            let wide = index < grid.bars.count ? grid.bars[index] : 0
            let tight = placed(bar, metrics: metrics, gap: metrics.wordGap)
            // The bar's spare room between its words and after the last.
            let words = bar.indices.filter { $0 > 0 && bar[$0].startsWord }.count
            let spare = max(0, wide - metrics.barPad * 2 - tight.width)
            let spread = placed(bar, metrics: metrics, gap: metrics.wordGap + spare / CGFloat(words + 1))
            for (entry, x) in zip(bar, spread.xs) {
                out.items.append(Drawn.Item(chord: entry.chord, text: entry.text, x: left + metrics.barPad + x))
            }
            out.marks += spread.marks.map { mark in
                // A repeat's end stands at the bar's end.
                Drawn.Mark(symbol: mark.symbol,
                           x: mark.symbol == "𝄇" ? left + wide - metrics.barPad - metrics.mark : left + metrics.barPad + mark.x)
            }
            left += wide
            out.barlines.append(left)
        }
        out.width = left
        return out
    }

    /// A line as words one after another, chords over their syllables —
    /// across its bars as within one, so no chord runs into the next.
    private static func flowing(_ line: Line, metrics: Metrics) -> Drawn {
        var out = Drawn(line: line)
        let run = placed(barEntries(line).flatMap { $0 }, metrics: metrics, gap: metrics.wordGap, hang: !line.isInstrumental)
        for (entry, x) in zip(barEntries(line).flatMap { $0 }, run.xs) {
            out.items.append(Drawn.Item(chord: entry.chord, text: entry.text, x: x))
        }
        out.marks = run.marks
        out.width = run.width
        return out
    }

    /// A section's lines laid out again for another width — the 코드표 on
    /// an iPad, or at a larger size.
    public static func reflow(_ section: Section, width: CGFloat, measure: Measure) -> Section {
        var out = section
        out.lines = layout(section.lines.flatMap(\.words), width: width, measure: measure)
        return out
    }

    public static let columnGap: CGFloat = 28

    /// How many columns of sections a 코드표 this wide takes, its words at
    /// `size` times their first size: two where each still holds what a
    /// phone's line holds, about 19 syllables. An iPad on its side at the
    /// first size, or upright with the words made smaller; a phone upright
    /// never.
    public static func columns(width: CGFloat, size: CGFloat) -> Int {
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

    public static func text(_ song: Song) -> String {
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

    public static func text(_ line: Line) -> String {
        line.words.map { word in
            let sung = word.pieces.map { piece in (piece.chord.map { "[\($0)]" } ?? "") + piece.text }.joined()
            return (word.repeatStart ? "𝄆 " : "") + sung + (word.repeatEnd ? " 𝄇" : "")
        }.joined(separator: " ")
    }
}
