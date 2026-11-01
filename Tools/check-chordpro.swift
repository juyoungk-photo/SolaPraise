//
//  check-chordpro.swift
//  SolaPraise
//
//  Checks the 코드표 as ChordPro: each verse its own section with its own
//  chords, syllables made into words, a chord set before the syllable it
//  is played on — inside a word too — a refrain written once and named
//  after, an instrumental staff as chords alone. Words here are made up.
//
//  WHY THIS EXISTS: a chord a syllable off, or a verse's words under
//  another verse's chords, is what the band plays from. Neither looks
//  wrong until someone sings it.
//
//  Run:
//      swiftc -O -o /tmp/chordpro \
//          Sources/Chords/ScoreChordText.swift Sources/Chords/ScoreRecognition.swift Sources/Chords/ChordGlyphs.swift \
//          Sources/Chords/ScoreChart.swift Sources/Chords/LyricSpacing.swift Sources/Chords/ChordProSheet.swift \
//          Tools/check-chordpro.swift
//      /tmp/chordpro
//

import Foundation

@main
struct CheckChordPro {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ got: T, _ want: T, _ message: String) {
            if got != want { failures += 1; print("FAIL: \(message):\n\(got)") }
        }
        let g = UUID(), c = UUID(), d = UUID(), e = UUID()
        let names = [g: "G", c: "C", d: "D", e: "Em"]
        func cell(_ chord: UUID?, _ syllables: String...) -> ScoreChart.Cell {
            ScoreChart.Cell(chord: chord, syllables: syllables)
        }
        func bar(_ cells: ScoreChart.Cell...) -> ScoreChart.Bar {
            ScoreChart.Bar(segments: [], cells: cells)
        }
        // Two verses under one staff; the second staff's words once.
        let verses = ScoreChart.System(bars: [
            bar(cell(g, "하", "바"), cell(nil, "늘", "다"), cell(c, "노", "노")),
            bar(cell(nil, "래", "래"), cell(d, "", ""))
        ], verses: 2)
        let refrain = ScoreChart.System(bars: [
            bar(cell(e, "주", ""), cell(nil, "님", "")), bar(cell(c, "찬", ""), cell(nil, "양", ""))
        ], verses: 1)
        let intro = ScoreChart.System(bars: [bar(cell(g, "")), bar(cell(d, ""))], verses: 1)

        let song = ChordProSheet.song(systems: [intro, verses, refrain], chord: { names[$0] }, title: "시험 노래", key: "G")
        expect(song.sections.map(\.label), ["1절", "후렴", "2절", "후렴"], "each verse, the refrain once and named again")
        expect(song.sections.map(\.kind), [.verse, .chorus, .verse, .chorusAgain], "kinds")
        expect(song.sections[0].lines.first?.isInstrumental, true, "the intro with the first verse, chords alone")
        expect(song.sections[2].lines.count, 1, "the intro not repeated in the second verse")

        let text = ChordProSheet.text(song)
        expect(text.contains("{title: 시험 노래}\n{key: G}"), true, "title and key")
        expect(text.contains("{start_of_verse: 1절}\n[G] [D]\n[G]하늘 [C]노래 [D]\n{end_of_verse}"), true,
               "verse 1: its words, chords before their syllables, a held chord on its own")
        expect(text.contains("{start_of_verse: 2절}\n[G]바다 [C]노래 [D]\n{end_of_verse}"), true, "verse 2: its own words under the same chords")
        expect(text.contains("{start_of_chorus: 후렴}\n[Em]주님 [C]찬양\n{end_of_chorus}"), true, "the refrain once")
        expect(text.contains("{chorus: 후렴}"), true, "and named after the second verse")

        // A chord that changes inside a word.
        let inside = ScoreChart.System(bars: [bar(cell(g, "사"), cell(c, "랑"), cell(nil, "해"))], verses: 1)
        let one = ChordProSheet.song(systems: [inside], chord: { names[$0] })
        expect(ChordProSheet.text(one), "[G]사[C]랑해\n", "inside a word, one verse, no labels")

        // A word a staff broke in two reads whole, and a line starts after
        // the ending that closes a phrase — not where the staff ended.
        let a = UUID(), b = UUID()
        let names2 = [a: "A", b: "E"]
        let first = ScoreChart.System(bars: [bar(cell(a, "주"), cell(nil, "님"), cell(nil, "께"), cell(nil, "드"),
                                                 cell(nil, "리"), cell(nil, "네"), cell(nil, "사"))], verses: 1)
        let second = ScoreChart.System(bars: [bar(cell(b, "랑"), cell(nil, "하"), cell(nil, "며"))], verses: 1)
        let narrow = ChordProSheet.song(systems: [first, second], chord: { names2[$0] }, width: 120)
        let narrowLines = narrow.sections.flatMap(\.lines).map(ChordProSheet.text)
        expect(narrowLines, ["[A]주님께 드리네", "사[E]랑하며"], "phrases, not staves: 사|랑 joined, a line after 드리네")

        // A chord over a note held inside a word stays in the word.
        let held = ScoreChart.System(bars: [bar(cell(a, "말"), cell(b, ""), cell(nil, "씀"))], verses: 1)
        expect(ChordProSheet.text(ChordProSheet.song(systems: [held], chord: { names2[$0] })), "[A]말[E]씀\n",
               "a held note's chord inside the word")

        // Two verses, then a part of three printed on the same staff: the
        // parts go by the bars, each written out per verse.
        let mixed = ScoreChart.System(bars: [
            bar(cell(a, "가", "나", ""), cell(nil, "다", "라", "")),
            bar(cell(b, "마", "바", "사"), cell(nil, "아", "자", "차"))
        ], verses: 3)
        let parts = ChordProSheet.song(systems: [mixed], chord: { names2[$0] })
        expect(parts.sections.map(\.label), ["1절", "2절", "후렴 1", "후렴 2", "후렴 3"], "parts by the bars")
        expect(parts.sections.map { $0.lines.map(ChordProSheet.text) },
               [["[A]가다"], ["[A]나라"], ["[E]마아"], ["[E]바자"], ["[E]사차"]], "each part's verses in order")

        // A chord goes to the syllable under its note: half a syllable in
        // from its left edge, not the syllable its edge is nearest.
        func word(_ text: String, _ x: CGFloat) -> ScoreChart.Word {
            ScoreChart.Word(text: text, box: CGRect(x: x, y: 0.5, width: 0.02, height: 0.02))
        }
        let chordId = UUID()
        let placed = ScoreChart.cells(chords: [ScoreChart.ChordMark(id: chordId, box: CGRect(x: 0.118, y: 0.4, width: 0.06, height: 0.02))],
                                      words: [[word("가", 0.10), word("나", 0.125), word("다", 0.15)]], typical: 0.02)
        expect(placed.first { $0.chord == chordId }?.syllables, ["나"], "a long chord over the syllable under its start")
        // Over a held note — no syllable near — a column of its own, in its place.
        let alone = ScoreChart.cells(chords: [ScoreChart.ChordMark(id: chordId, box: CGRect(x: 0.2, y: 0.4, width: 0.02, height: 0.02))],
                                     words: [[word("가", 0.10), word("나", 0.125), word("다", 0.3)]], typical: 0.02)
        expect(alone.map { $0.chord == chordId ? "*" : $0.syllables[0] }, ["가", "나", "*", "다"], "a chord over a held note")

        if failures == 0 {
            print("all chordpro checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
