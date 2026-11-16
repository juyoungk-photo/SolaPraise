//
//  LyricFixes.swift
//  SolaPraise
//
//  Lyrics corrected by hand on the 코드표, kept apart from the reading.
//
//  WHY: the reader misreads a syllable now and then, and the 코드표 is read
//  again whenever a chord is moved or added. A correction written into the
//  reading would be lost with it. So each one is kept as where it is —
//  by the chord it follows and how many notes after (the same on every
//  device), and by line, bar, note and verse — and what it replaced, and
//  laid over every
//  reading again; only where the same misread is still there, so a
//  reading that now gets it right, or lines up differently, is left alone
//  (Tools/check-lyric-fixes.swift).
//
//  On the 악보 page itself (편집 → 가사 고치기) a correction is kept by
//  where the syllable is printed: the page of the chart and the box the
//  reader found it in (ScoreLyrics) — not by the chords, which a hand
//  moves, nor by the 코드표's bars. The page's reading is the same on
//  every stand that reads the same page, so the box finds it there too.
//

import Foundation

struct LyricFix: Codable, Equatable {
    let system: Int
    let bar: Int
    let cell: Int
    let verse: Int
    /// As read.
    let from: String
    /// As corrected.
    let to: String
    /// The chord the syllable comes after, and how many notes after it —
    /// before it, when negative: a staff's first words come before its
    /// first chord. The place by the music rather than by the line, bar
    /// and note numbers of one device's reading, which another device —
    /// splitting the page into lines or bars a little differently — counts
    /// differently. Chords are one reading across the team (RehearsalLink,
    /// the 교정 tab), so their ids are the same everywhere. Nil for a fix
    /// kept before this.
    var chord: UUID? = nil
    var step: Int? = nil
    /// On the page (가사 고치기): which page of the chart, from 0, and the
    /// syllable's box there as read, normalised, origin top-left. Such a
    /// fix has -1 for its system, bar, cell and verse, which no 코드표
    /// has. Nil for a fix made on the 코드표.
    var page: Int? = nil
    var box: CGRect? = nil
    /// Where the syllable's ink is (ScoreLyrics.Line.inks): the correction
    /// is drawn there, over the print. Nil: drawn on `box`.
    var ink: CGRect? = nil

    /// A fix made on the page.
    static func onPage(_ page: Int, box: CGRect, ink: CGRect? = nil, from: String, to: String) -> LyricFix {
        LyricFix(system: -1, bar: -1, cell: -1, verse: -1, from: from, to: to, page: page, box: box, ink: ink)
    }

    var isOnPage: Bool { page != nil && box != nil }

    func samePlace(_ other: LyricFix) -> Bool {
        if isOnPage || other.isOnPage {
            guard let page, let box, let theirs = other.box, page == other.page else { return false }
            return LyricFixes.sameSyllable(box, theirs)
        }
        if let chord, let step, let theirs = other.chord, let their = other.step {
            return chord == theirs && step == their && verse == other.verse
        }
        return system == other.system && bar == other.bar && cell == other.cell && verse == other.verse
    }
}

enum LyricFixes {

    /// The reading with the corrections laid over it.
    static func apply(_ fixes: [LyricFix], to systems: [ScoreChart.System]) -> [ScoreChart.System] {
        var out = systems
        // The page's own are laid over its reading before the 코드표 is
        // made from it (`apply(_:toPage:lines:)`).
        for fix in fixes where !fix.isOnPage {
            // By the music first; by the numbers where that finds nothing.
            let places = [place(of: fix, in: out), numbered(fix, in: out)].compactMap { $0 }
            for (s, b, c) in places {
                var cell = out[s].bars[b].cells[c]
                let current = cell.syllables.indices.contains(fix.verse) ? cell.syllables[fix.verse] : ""
                // Only where the same misread is still there.
                guard current == fix.from else { continue }
                while cell.syllables.count <= fix.verse { cell.syllables.append("") }
                cell.syllables[fix.verse] = fix.to
                out[s].bars[b].cells[c] = cell
                break
            }
        }
        return out
    }

    private static func numbered(_ fix: LyricFix, in systems: [ScoreChart.System]) -> (Int, Int, Int)? {
        guard systems.indices.contains(fix.system),
              systems[fix.system].bars.indices.contains(fix.bar),
              systems[fix.system].bars[fix.bar].cells.indices.contains(fix.cell) else { return nil }
        return (fix.system, fix.bar, fix.cell)
    }

    /// Every note of a staff in order, with its bar and place in the bar.
    private static func notes(_ system: ScoreChart.System) -> [(bar: Int, cell: Int, chord: UUID?)] {
        system.bars.enumerated().flatMap { b, bar in bar.cells.enumerated().map { (b, $0.offset, $0.element.chord) } }
    }

    /// Where a fix's chord-and-step is in this reading, on whichever staff
    /// that chord is now.
    private static func place(of fix: LyricFix, in systems: [ScoreChart.System]) -> (Int, Int, Int)? {
        guard let chord = fix.chord, let step = fix.step else { return nil }
        for (s, system) in systems.enumerated() {
            let all = notes(system)
            guard let at = all.firstIndex(where: { $0.chord == chord }), all.indices.contains(at + step) else { continue }
            return (s, all[at + step].bar, all[at + step].cell)
        }
        return nil
    }

    /// A note's place by the music: the chord before it on its staff and
    /// how many notes after — or the first chord after it, for the words
    /// before a staff's first chord.
    static func anchor(system: ScoreChart.System, bar: Int, cell: Int) -> (chord: UUID, step: Int)? {
        let all = notes(system)
        guard let here = all.firstIndex(where: { $0.bar == bar && $0.cell == cell }) else { return nil }
        if let before = all[...here].lastIndex(where: { $0.chord != nil }), let chord = all[before].chord {
            return (chord, here - before)
        }
        if let after = all[here...].firstIndex(where: { $0.chord != nil }), let chord = all[after].chord {
            return (chord, here - after)
        }
        return nil
    }

    /// The corrections after a line was edited: `shown` as it was on
    /// screen (corrections already laid over it), `edited` as it was saved.
    /// A place corrected before keeps what was first read there, and a
    /// correction put back to what was read goes.
    static func merge(_ existing: [LyricFix], system index: Int,
                      shown: ScoreChart.System, edited: ScoreChart.System) -> [LyricFix] {
        var fixes = existing
        for (b, bar) in edited.bars.enumerated() where shown.bars.indices.contains(b) {
            for (c, cell) in bar.cells.enumerated() where shown.bars[b].cells.indices.contains(c) {
                let before = shown.bars[b].cells[c].syllables
                for verse in 0..<max(before.count, cell.syllables.count) {
                    let was = before.indices.contains(verse) ? before[verse] : ""
                    let now = cell.syllables.indices.contains(verse) ? cell.syllables[verse] : ""
                    guard was != now else { continue }
                    let anchor = anchor(system: shown, bar: b, cell: c)
                    let place = LyricFix(system: index, bar: b, cell: c, verse: verse, from: was, to: now,
                                         chord: anchor?.chord, step: anchor?.step)
                    let read = fixes.first(where: { $0.samePlace(place) })?.from ?? was
                    fixes.removeAll { $0.samePlace(place) }
                    if read != now {
                        fixes.append(LyricFix(system: index, bar: b, cell: c, verse: verse, from: read, to: now,
                                              chord: anchor?.chord, step: anchor?.step))
                    }
                }
            }
        }
        return fixes
    }

    // MARK: - On the page

    /// One printed syllable, as two readings box it: overlapping by more
    /// than half the smaller box. Readings of one page on two stands box a
    /// syllable alike; its neighbours, a syllable's width away, do not.
    static func sameSyllable(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        guard !shared.isNull, shared.width > 0, shared.height > 0 else { return false }
        return shared.width * shared.height > min(a.width * a.height, b.width * b.height) * 0.5
    }

    /// A page's reading with the corrections laid over it — only where
    /// the same misread is still there. A syllable cleared stays, empty, so
    /// it can be filled again; whoever lays words out leaves it out.
    static func apply(_ fixes: [LyricFix], toPage page: Int, lines: [ScoreLyrics.Line]) -> [ScoreLyrics.Line] {
        var out = lines
        for fix in fixes where fix.page == page {
            guard let box = fix.box else { continue }
            outer: for l in out.indices {
                for w in out[l].words.indices where sameSyllable(out[l].words[w].box, box) {
                    let word = out[l].words[w]
                    guard word.text == fix.from else { continue }
                    out[l].words[w] = ScoreChart.Word(text: fix.to, box: word.box, held: word.held)
                    break outer
                }
            }
        }
        return out
    }

    /// The corrections after a line was edited on the page: `read` the
    /// line as the reader gave it, `shown` with the corrections over it,
    /// `edited` one text per syllable as saved. A place corrected before
    /// keeps what was first read there, and a correction put back to what
    /// was read goes.
    static func merge(_ existing: [LyricFix], page: Int, read: ScoreLyrics.Line, shown: ScoreLyrics.Line,
                      edited: [String]) -> [LyricFix] {
        var fixes = existing
        for (index, word) in shown.words.enumerated() where edited.indices.contains(index) {
            let now = edited[index].trimmingCharacters(in: .whitespaces)
            guard now != word.text else { continue }
            let place = LyricFix.onPage(page, box: word.box, from: "", to: now)
            let first = fixes.first(where: { $0.samePlace(place) })?.from
                ?? (read.words.indices.contains(index) ? read.words[index].text : word.text)
            fixes.removeAll { $0.samePlace(place) }
            if first != now { fixes.append(.onPage(page, box: word.box, ink: shown.inks.flatMap { $0.indices.contains(index) ? $0[index] : nil },
                                                    from: first, to: now)) }
        }
        return fixes
    }

    /// The room's fixes laid over this device's — not in place of them.
    /// Every message carries its sender's whole list, and taken whole, two
    /// teammates fixing words at once wiped each other's (audit,
    /// 2026-11-15). Three-way, by place, against `base` — the list this
    /// device last shared with the room or took from it:
    /// - a place changed here and not by them: ours stays;
    /// - a place they changed, or both did: theirs, the later word;
    /// - a fix taken out here that they still have as it was: stays out.
    /// With no base (kept before there was one), a place only this device
    /// has is kept, and theirs wins wherever both have one.
    static func merged(mine: [LyricFix], theirs: [LyricFix], base: [LyricFix]?) -> [LyricFix] {
        func at(_ list: [LyricFix], _ fix: LyricFix) -> LyricFix? { list.first { $0.samePlace(fix) } }
        var out = theirs
        for fix in mine {
            let their = at(theirs, fix)
            guard let base else {
                if their == nil { out.append(fix) }
                continue
            }
            let before = at(base, fix)
            // Not changed here: theirs, or taken out by them.
            guard before != fix, their == before else { continue }
            out.removeAll { $0.samePlace(fix) }
            out.append(fix)
        }
        // Taken out here, left as it was by them.
        for gone in base ?? [] where at(mine, gone) == nil {
            if let their = at(theirs, gone), their == gone { out.removeAll { $0.samePlace(gone) } }
        }
        return out
    }
}
