//
//  check-lyric-fixes.swift
//  SolaPraise
//
//  Checks lyric corrections on the 코드표 and on the 악보 page itself
//  (가사 고치기): kept, laid over a reading, and left alone where the
//  reading has changed.
//
//  WHY THIS EXISTS: a correction that lands on the wrong syllable puts a
//  word where nobody sings it, and one that silently drops after a chord
//  is moved makes the fix look as if it never saved. Neither shows until
//  the page is in front of somebody on Sunday.
//
//  The syllables here are made up — never a song's real words.
//
//  Run:
//      swiftc -O -o /tmp/lyricfixes \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreChart.swift \
//          Sources/Chords/ScoreLyrics.swift Sources/Chords/LyricFixes.swift Tools/check-lyric-fixes.swift
//      /tmp/lyricfixes
//

import Foundation

@main
struct CheckLyricFixes {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ message: String) {
            if !ok { failures += 1; print("FAIL: \(message)") }
        }

        func cell(_ syllables: String...) -> ScoreChart.Cell {
            ScoreChart.Cell(chord: nil, syllables: syllables)
        }
        func line(_ bars: [[ScoreChart.Cell]], verses: Int = 2) -> ScoreChart.System {
            ScoreChart.System(bars: bars.map { ScoreChart.Bar(segments: [], cells: $0) }, verses: verses)
        }
        func text(_ system: ScoreChart.System, verse: Int) -> String {
            system.bars.flatMap(\.cells).map { $0.syllables.indices.contains(verse) ? $0.syllables[verse] : "" }
                .joined(separator: "|")
        }

        // Two verses, two bars; the reader took 「다」 for 「타」 in verse 1.
        let read = line([[cell("가", "마"), cell("나", "바")], [cell("타", "사"), cell("라", "")]])

        // 1. One syllable corrected.
        var edited = read
        edited.bars[1].cells[0].syllables[0] = "다"
        var fixes = LyricFixes.merge([], system: 0, shown: read, edited: edited)
        expect(fixes == [LyricFix(system: 0, bar: 1, cell: 0, verse: 0, from: "타", to: "다")],
               "one fix kept: \(fixes)")
        var shown = LyricFixes.apply(fixes, to: [read])[0]
        expect(text(shown, verse: 0) == "가|나|다|라", "fix laid over the reading: \(text(shown, verse: 0))")
        expect(text(shown, verse: 1) == "마|바|사|", "the other verse untouched: \(text(shown, verse: 1))")

        // 2. Corrected again: still from what was read, not from the first fix.
        edited = shown
        edited.bars[1].cells[0].syllables[0] = "더"
        fixes = LyricFixes.merge(fixes, system: 0, shown: shown, edited: edited)
        expect(fixes == [LyricFix(system: 0, bar: 1, cell: 0, verse: 0, from: "타", to: "더")],
               "a second fix replaces the first: \(fixes)")

        // 3. Put back as read: the fix goes.
        shown = LyricFixes.apply(fixes, to: [read])[0]
        edited = shown
        edited.bars[1].cells[0].syllables[0] = "타"
        fixes = LyricFixes.merge(fixes, system: 0, shown: shown, edited: edited)
        expect(fixes.isEmpty, "a fix undone by hand is dropped: \(fixes)")

        // 4. A syllable added where the reader saw none, past the verses it kept.
        let short = line([[ScoreChart.Cell(chord: nil, syllables: ["가"])]])
        edited = short
        edited.bars[0].cells[0].syllables = ["가", "하"]
        fixes = LyricFixes.merge([], system: 0, shown: short, edited: edited)
        expect(fixes == [LyricFix(system: 0, bar: 0, cell: 0, verse: 1, from: "", to: "하")],
               "added in a verse the cell lacked: \(fixes)")
        expect(text(LyricFixes.apply(fixes, to: [short])[0], verse: 1) == "하", "added syllable shown")

        // 5. Read again and the reader now gets it right, or lines up
        // differently: the fix does not land on another syllable.
        let fix = [LyricFix(system: 0, bar: 1, cell: 0, verse: 0, from: "타", to: "다")]
        let rightNow = line([[cell("가", "마"), cell("나", "바")], [cell("다", "사"), cell("라", "")]])
        expect(LyricFixes.apply(fix, to: [rightNow]) == [rightNow], "a reading now right is left alone")
        let shifted = line([[cell("가", "마")], [cell("나", "바"), cell("타", "사")]])
        expect(LyricFixes.apply(fix, to: [shifted]) == [shifted], "a shifted reading is left alone")
        // A line or bar that is no longer there.
        expect(LyricFixes.apply([LyricFix(system: 3, bar: 0, cell: 0, verse: 0, from: "", to: "가")], to: [read]) == [read],
               "a fix for a missing line is skipped")

        // 6. Fixes on another line stay when this one is edited.
        let other = [LyricFix(system: 1, bar: 0, cell: 0, verse: 0, from: "아", to: "어")]
        edited = read
        edited.bars[0].cells[1].syllables[1] = "버"
        fixes = LyricFixes.merge(other, system: 0, shown: read, edited: edited)
        expect(fixes.count == 2 && fixes.contains(other[0]), "other lines' fixes kept: \(fixes)")

        // 7. Another device split the page differently — the second bar a
        // line of its own, the first bar's notes in two bars — and the fix,
        // kept by the chord before it, still lands on its syllable.
        let x = UUID(), y = UUID()
        func chorded(_ chord: UUID?, _ syllables: String...) -> ScoreChart.Cell {
            ScoreChart.Cell(chord: chord, syllables: syllables)
        }
        let mine = line([[chorded(x, "가", "마"), chorded(nil, "나", "바")], [chorded(y, "타", "사"), chorded(nil, "라", "")]])
        edited = mine
        edited.bars[1].cells[1].syllables[0] = "러"
        fixes = LyricFixes.merge([], system: 0, shown: mine, edited: edited)
        expect(fixes.first?.chord == y && fixes.first?.step == 1, "kept by the chord before it: \(fixes)")
        let theirs = [line([[chorded(x, "가", "마")], [chorded(nil, "나", "바")]]),
                      line([[chorded(y, "타", "사"), chorded(nil, "라", "")]])]
        let laid = LyricFixes.apply(fixes, to: theirs)
        expect(text(laid[1], verse: 0) == "타|러", "found on the other device's own line: \(text(laid[1], verse: 0))")
        expect(laid[0] == theirs[0], "nothing else touched")
        // Words before a staff's first chord: counted back from it.
        let lead = line([[chorded(nil, "오", ""), chorded(x, "가", "")]], verses: 1)
        edited = lead
        edited.bars[0].cells[0].syllables[0] = "우"
        fixes = LyricFixes.merge([], system: 0, shown: lead, edited: edited)
        expect(fixes.first?.chord == x && fixes.first?.step == -1, "before the first chord: \(fixes)")
        let leadThere = [line([[chorded(nil, "아", "")]], verses: 1), line([[chorded(nil, "오", ""), chorded(x, "가", "")]], verses: 1)]
        expect(text(LyricFixes.apply(fixes, to: leadThere)[1], verse: 0) == "우|가", "found before its chord on another line")

        // ON THE PAGE: by the syllable's box, not by chords or bars.
        func word(_ text: String, _ x: CGFloat) -> ScoreChart.Word {
            ScoreChart.Word(text: text, box: CGRect(x: x, y: 0.30, width: 0.02, height: 0.015))
        }
        let asRead = ScoreLyrics.Line(band: CGRect(x: 0, y: 0.29, width: 1, height: 0.03),
                                    words: [word("가", 0.10), word("냐", 0.15), word("다", 0.20)])
        let below = ScoreLyrics.Line(band: CGRect(x: 0, y: 0.33, width: 1, height: 0.03),
                                     words: [ScoreChart.Word(text: "냐", box: CGRect(x: 0.15, y: 0.34, width: 0.02, height: 0.015))])
        var pageFixes = LyricFixes.merge([], page: 1, read: asRead, shown: asRead, edited: ["가", "나", "다"])
        expect(pageFixes == [.onPage(1, box: asRead.words[1].box, from: "냐", to: "나")], "one syllable corrected: \(pageFixes)")
        var shownPage = LyricFixes.apply(pageFixes, toPage: 1, lines: [asRead, below])
        expect(shownPage[0].words.map(\.text) == ["가", "나", "다"], "laid on its syllable: \(shownPage[0].words.map(\.text))")
        expect(shownPage[1] == below, "not on the same misread a line below")
        expect(LyricFixes.apply(pageFixes, toPage: 0, lines: [asRead]) == [asRead], "nor on another page")
        // Another stand's reading boxes the syllable a little differently.
        let nudged = ScoreLyrics.Line(band: asRead.band, words: [word("가", 0.101), word("냐", 0.152), word("다", 0.199)])
        expect(LyricFixes.apply(pageFixes, toPage: 1, lines: [nudged])[0].words[1].text == "나", "found on another stand's reading")
        // Read right there: left alone.
        let right = ScoreLyrics.Line(band: asRead.band, words: [word("가", 0.10), word("라", 0.15), word("다", 0.20)])
        expect(LyricFixes.apply(pageFixes, toPage: 1, lines: [right])[0] == right, "a reading that differs there is left alone")
        // Corrected again: still from what was read; put back: gone.
        pageFixes = LyricFixes.merge(pageFixes, page: 1, read: asRead, shown: shownPage[0], edited: ["가", "너", "다"])
        expect(pageFixes.count == 1 && pageFixes[0].from == "냐" && pageFixes[0].to == "너", "corrected twice, one fix: \(pageFixes)")
        shownPage = LyricFixes.apply(pageFixes, toPage: 1, lines: [asRead])
        pageFixes = LyricFixes.merge(pageFixes, page: 1, read: asRead, shown: shownPage[0], edited: ["가", "냐", "다"])
        expect(pageFixes.isEmpty, "put back as read, no fix: \(pageFixes)")
        // Cleared — a mark read as a syllable — stays, empty, to fill again.
        pageFixes = LyricFixes.merge([], page: 1, read: asRead, shown: asRead, edited: ["", "냐", "다"])
        expect(LyricFixes.apply(pageFixes, toPage: 1, lines: [asRead])[0].words.map(\.text) == ["", "냐", "다"], "cleared")
        // The 코드표's own fixes and the page's: neither touches the other.
        let both = pageFixes + LyricFixes.merge([], system: 0, shown: lead, edited: edited)
        expect(both.count == 2 && LyricFixes.apply(both, to: [lead]) == LyricFixes.apply(Array(both.dropFirst()), to: [lead]),
               "a page fix does nothing to the 코드표's lines")
        expect(!both[0].samePlace(both[1]) && !both[1].samePlace(both[0]), "nor is it at a 코드표 fix's place")
        let kept = (try? JSONEncoder().encode(both)).flatMap { try? JSONDecoder().decode([LyricFix].self, from: $0) }
        expect(kept == both, "kept on disk and read back")
        let old = #"[{"system":0,"bar":1,"cell":0,"verse":0,"from":"가","to":"나"}]"#
        expect((try? JSONDecoder().decode([LyricFix].self, from: Data(old.utf8)))?.first?.isOnPage == false,
               "a fix kept before page fixes still reads")

        // Two stands fixing words at once: neither wipes the other.
        let f1 = LyricFix(system: 0, bar: 0, cell: 0, verse: 0, from: "가", to: "나")
        let f2 = LyricFix(system: 0, bar: 1, cell: 0, verse: 0, from: "다", to: "라")
        let f2b = LyricFix(system: 0, bar: 1, cell: 0, verse: 0, from: "다", to: "마")
        let base: [LyricFix] = []
        let one = LyricFixes.merged(mine: [f1], theirs: [f2], base: base)
        expect(one.count == 2 && one.contains(f1) && one.contains(f2), "both fixes kept: \(one)")
        // Theirs changed a place this device has as it was: theirs.
        expect(LyricFixes.merged(mine: [f2], theirs: [f2b], base: [f2]) == [f2b], "their later word wins")
        // Both changed the same place: theirs, the one that came last.
        expect(LyricFixes.merged(mine: [f2], theirs: [f2b], base: []) == [f2b], "both changed: theirs")
        // Taken out by them, unchanged here: out.
        expect(LyricFixes.merged(mine: [f1, f2], theirs: [f2], base: [f1, f2]) == [f2], "taken out by them, out")
        // Taken out here, as it was there: stays out.
        expect(LyricFixes.merged(mine: [f2], theirs: [f1, f2], base: [f1, f2]) == [f2], "taken out here, stays out")
        // Changed here, theirs as it was: ours.
        expect(LyricFixes.merged(mine: [f2b], theirs: [f2], base: [f2]) == [f2b], "changed here only: ours")
        // No base yet: a place only here is kept, theirs wins where both.
        let loose = LyricFixes.merged(mine: [f1, f2], theirs: [f2b], base: nil)
        expect(loose.count == 2 && loose.contains(f1) && loose.contains(f2b), "no base: union, theirs first: \(loose)")
        // The same list both ways: nothing to send back.
        expect(LyricFixes.merged(mine: [f1], theirs: [f1], base: [f1]) == [f1], "settled stays settled")

        if failures == 0 {
            print("all lyric fix checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
