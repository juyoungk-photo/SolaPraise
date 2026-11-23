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
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift \
//          Packages/ScoreKit/Sources/ScoreKitReader/ScoreChart.swift Packages/ScoreKit/Sources/ScoreKitCore/LyricSpacing.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordProSheet.swift \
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

        // Parts as the chart marks them (ScoreChart.sectionMark): a new
        // part at each mark, named by it; a marked part of two verses
        // written out per verse; bars before the first mark unnamed.
        var markedIntro = bar(cell(g, ""))
        markedIntro.mark = nil
        var verseStart = bar(cell(a, "가", "나"), cell(nil, "다", "라"))
        verseStart.mark = "Verse"
        var chorusStart = bar(cell(b, "마"), cell(nil, "바"))
        chorusStart.mark = "Chorus"
        var bridgeStart = bar(cell(a, "사"))
        bridgeStart.mark = "Bridge"
        let markedSong = ChordProSheet.song(systems: [
            ScoreChart.System(bars: [markedIntro, verseStart], verses: 2),
            ScoreChart.System(bars: [chorusStart, bar(cell(a, "아"))], verses: 1),
            ScoreChart.System(bars: [bridgeStart], verses: 1),
        ], chord: { names2[$0] })
        expect(markedSong.sections.map { $0.label ?? "—" }, ["Verse 1", "Verse 2", "Chorus", "Bridge"],
               "parts at their marks, a verse of two written out twice")
        expect(markedSong.sections.map(\.kind), [.verse, .verse, .chorus, .plain], "a bridge is a part of its own")
        expect(markedSong.sections.map { $0.lines.map(ChordProSheet.text).joined(separator: " / ") },
               ["[A]가다", "[A]나라", "[E]마바[A]아", "[A]사"], "each part its own bars")
        expect(ChordProSheet.text(markedSong).contains("{comment: Bridge}"), true, "a bridge named in the .chordpro file")

        // What reads as a mark, and what does not.
        expect(ScoreChart.sectionMark("Verse"), "Verse", "Verse")
        expect(ScoreChart.sectionMark("VERSE 2"), "Verse 2", "VERSE 2, as printed in capitals")
        expect(ScoreChart.sectionMark("[Chorus]"), "Chorus", "a boxed Chorus, its box read as brackets")
        expect(ScoreChart.sectionMark("Pre Chorus"), "Pre-Chorus", "Pre Chorus")
        expect(ScoreChart.sectionMark("후렴"), "후렴", "후렴")
        expect(ScoreChart.sectionMark("2 절"), "2절", "2 절")
        expect(ScoreChart.sectionMark("절망속에도"), nil, "a lyric that starts with 절 is no mark")
        expect(ScoreChart.sectionMark("universe"), nil, "universe is no verse")
        expect(ScoreChart.sectionMark("D.S. al Coda"), nil, "a road-map mark names no part")
        expect(ScoreChart.sectionMark("A"), nil, "A over the staff is the chord A")
        expect(ScoreChart.sectionMark("A", inMargin: true), "A", "A in the margin is a part")
        expect(ScoreChart.sectionMark("B2", inMargin: true), "B2", "B2 in the margin")
        expect(ScoreChart.sectionMark("E", inMargin: true), nil, "past D, a letter is a chord even in the margin")
        // A chart in two languages is sung in Korean: under a staff with
        // both, the English rows are left out; English alone stays.
        func row(_ words: [String]) -> [ScoreChart.Word] {
            words.enumerated().map { ScoreChart.Word(text: $0.element, box: CGRect(x: 0.1 * Double($0.offset), y: 0.5, width: 0.02, height: 0.02)) }
        }
        let english = row(["I", "have", "de-", "ci-", "ded"]), korean = row(["주", "님", "뜻", "대", "로"])
        expect(ScoreChart.sungLines([english, row(["Though", "none", "go"]), korean, row(["세", "상", "등"])]).count, 2,
               "two English rows over two Korean: the Korean two are the verses")
        expect(ScoreChart.sungLines([english]).count, 1, "English alone under a staff is sung")
        expect(ScoreChart.sungLines([korean, row(["5", "주"])]).count, 2, "Korean rows are all kept")
        // As Vision reads them small or boxed (주님 뜻대로, 하나님의 나라,
        // 우리는 주의 백성이오니).
        expect(ScoreChart.sectionMark("Pre- Chorus"), "Pre-Chorus", "Pre- Chorus, read in two")
        expect(ScoreChart.sectionMark("Pre - Chorus"), "Pre-Chorus", "Pre - Chorus, read in three")
        expect(ScoreChart.sectionMark("Choru"), "Chorus", "Choru, the box taking its s")
        expect(ScoreChart.sectionMark("Crorus"), "Chorus", "Crorus")
        expect(ScoreChart.sectionMark("(Pre-Chonus]"), "Pre-Chorus", "Pre-Chonus")
        expect(ScoreChart.sectionMark("lntro"), "Intro", "lntro, an l for the I")
        expect(ScoreChart.sectionMark("Verse 3"), "Verse 3", "Verse 3")
        expect(ScoreChart.sectionMark("Versa"), nil, "versa is a word, not a misread verse")
        expect(ScoreChart.sectionMark("Bride"), nil, "bride is a word, not a misread bridge")
        // One column or two, for the width and the size of the words.
        expect(ChordProSheet.columns(width: 370, size: 1), 1, "a phone upright: one column")
        expect(ChordProSheet.columns(width: 802, size: 1.4), 1, "an iPad upright at the first size: one")
        expect(ChordProSheet.columns(width: 1162, size: 1.4), 2, "an iPad on its side: two")
        expect(ChordProSheet.columns(width: 802, size: 1.05), 2, "upright, the words made smaller: two")
        expect(ChordProSheet.columns(width: 1162, size: 2), 1, "on its side, the words made large: one")

        expect(ScoreChart.sectionMark("Sending"), nil, "sending is no ending")
        expect(ScoreChart.sectionMark("Chorale"), nil, "two letters from chorus is not chorus")

        // Lines of bars. A printed verse as printers set them, words made up:
        // a pickup bar with no chord, then bars of two chords whose last
        // beats lead into the next bar.
        func at(_ x: CGFloat, _ chord: UUID?, _ syllable: String) -> ScoreChart.Cell {
            ScoreChart.Cell(chord: chord, syllables: [syllable], at: x)
        }
        func bars(_ cells: [ScoreChart.Cell]...) -> ScoreChart.System {
            ScoreChart.System(bars: cells.map { ScoreChart.Bar(segments: [], cells: $0) }, verses: 1)
        }
        func leading(_ x: CGFloat, _ lead: [String]) -> [ScoreChart.Cell] {
            [at(x, c, ""), at(x + 0.03, g, "")] + lead.enumerated().map { at(x + 0.08 + CGFloat($0.offset) * 0.03, nil, $0.element) }
        }
        let wideEnough: CGFloat = 370
        let printed = [
            bars([at(0.10, nil, "하"), at(0.13, nil, "늘"), at(0.16, nil, "나")],
                 [at(0.20, g, "라"), at(0.23, nil, "로"), at(0.28, d, "")],
                 leading(0.40, ["바", "다", "로"]),
                 [at(0.60, g, "가"), at(0.63, nil, "네"), at(0.68, d, "")]),
            bars(leading(0.10, ["구", "름", "위"]),
                 [at(0.30, c, "로"), at(0.33, nil, "다"), at(0.38, d, "")],
                 leading(0.50, ["강", "물", "로"]),
                 [at(0.70, g, "흐"), at(0.73, nil, "르"), at(0.76, nil, "네"), at(0.80, d, "")]),
        ]
        let sheet = ChordProSheet.song(systems: printed, chord: { names[$0] }, width: wideEnough)
        let sheetLines = sheet.sections.flatMap(\.lines)
        expect(sheetLines.map(\.bars), [4, 3], "four bars to a line, the pickup not counted, the rest at the end")
        expect(sheetLines.map { $0.firstBar }, [1, 5], "the first line's first bar is the one after its pickup")
        expect(sheetLines.map { $0.words.first?.pieces.first?.text }, ["하늘", "구름"],
               "the words leading into a line's first bar start it")
        expect(sheetLines[1].words[1].pieces.map(\.text), ["위", "로다"], "a word across the barline, split at the bar")
        expect(sheetLines[1].words[1].pieces.map(\.bar), [4, 5], "the pickup's part in the bar before")
        // Short of room, two bars to a line rather than an uneven three.
        let tight = ChordProSheet.song(systems: printed, chord: { names[$0] }, width: 170)
        expect(tight.sections.flatMap(\.lines).map(\.bars), [2, 2, 2, 1], "two to a line where four do not fit")

        // Drawn: a sung line reads as a sentence — words at their usual
        // spacing, no barline through them, the pickup flowing into its bar
        // (user 2026-11-22: 「주님 뜻 | 대로」 did not read). All of it inside
        // the width, and no chord runs into the next.
        let metrics = ChordProSheet.Metrics(lyric: { CGFloat($0.count) * 18 }, chord: { CGFloat($0.count) * 12 },
                                            mark: 10, wordGap: 8, chordGap: 10, barPad: 6)
        func drawnChecks(_ lines: [ChordProSheet.Line], width: CGFloat, _ what: String) {
            let drawn = ChordProSheet.draw([lines], width: width, barLimit: 170, metrics: metrics)[0]
            for line in drawn {
                if line.width > width + 0.5 { failures += 1; print("FAIL: \(what): wider than the screen: \(line.width)") }
                if !line.line.isInstrumental, !line.barlines.isEmpty {
                    failures += 1; print("FAIL: \(what): a barline through the words")
                }
                let chords = line.items.filter { $0.chord != nil }
                for (one, next) in zip(chords, chords.dropFirst()) where next.x - one.x < CGFloat(one.chord!.count) * 12 + 10 - 0.01 {
                    failures += 1
                    print("FAIL: \(what): \(one.chord!) at \(one.x) too near \(next.chord!) at \(next.x)")
                }
                let words = line.items.filter { !$0.text.isEmpty }
                for (one, next) in zip(words, words.dropFirst()) where next.x < one.x + CGFloat(one.text.count) * 18 - 0.01 {
                    failures += 1
                    print("FAIL: \(what): \(one.text) runs into \(next.text)")
                }
                expect(ChordProSheet.naturalWidth(line.line.words, metrics: metrics), line.width,
                       "\(what): a line measured as it is drawn")
            }
        }
        drawnChecks(sheetLines, width: 700, "four bars, wide")
        let narrowDrawn = ChordProSheet.song(systems: printed, chord: { names[$0] }, width: 370, measure: { ChordProSheet.naturalWidth($0, metrics: metrics) })
        drawnChecks(narrowDrawn.sections.flatMap(\.lines), width: 370, "a phone")
        // 「하늘 나|[G]라로」: the pickup and its bar one word, touching; the
        // next word one word-gap on, not spread to fill a bar.
        let flowed = ChordProSheet.draw([sheetLines], width: 700, barLimit: 170, metrics: metrics)[0][0]
        let sung = flowed.items.filter { !$0.text.isEmpty }
        expect(sung.prefix(3).map(\.text), ["하늘", "나", "라로"], "the pickup first, then its bar")
        expect(sung[1].x, sung[0].x + 2 * 18 + 8, "one word-gap between the pickup's words")
        expect(sung[2].x, sung[1].x + 18, "the pickup runs into its bar's syllable with no gap: 나라로")
        expect(flowed.width < 400, true, "a sung line as wide as its words, not the room: \(flowed.width)")
        // A repeat starting inside a word: 「주님 뜻|𝄆[G]대로」 keeps 뜻대로
        // whole, the sign in the chords' row just before its chord.
        let repeated = ChordProSheet.Line(words: [
            ChordProSheet.Word(pieces: [ChordProSheet.Piece(chord: nil, text: "주님", bar: 0)]),
            ChordProSheet.Word(pieces: [ChordProSheet.Piece(chord: nil, text: "뜻", bar: 0),
                                        ChordProSheet.Piece(chord: "G", text: "대로", bar: 1, repeatStart: true)]),
        ], system: 0, firstBar: 1, bars: 1)
        let repeatDrawn = ChordProSheet.draw([[repeated]], width: 700, barLimit: 170, metrics: metrics)[0][0]
        expect(repeatDrawn.items.map(\.x), [0, 44, 62], "뜻대로 touching though the repeat starts between")
        expect(repeatDrawn.marks, [ChordProSheet.Drawn.Mark(symbol: "𝄆", x: 48, overChords: true)],
               "the repeat sign over the words, just before G")
        // A chord over no word holds the next word back only as far as the
        // chord needs: 「가네 [D] | 구름」, not a bar's width.
        let heldLine = ChordProSheet.Line(words: [
            ChordProSheet.Word(pieces: [ChordProSheet.Piece(chord: "G", text: "가네", bar: 0),
                                        ChordProSheet.Piece(chord: "D7", text: "", bar: 0)]),
            ChordProSheet.Word(pieces: [ChordProSheet.Piece(chord: nil, text: "구름", bar: 1)]),
        ], system: 0, firstBar: 0, bars: 2)
        let heldItems = ChordProSheet.draw([[heldLine]], width: 700, barLimit: 170, metrics: metrics)[0][0].items
        expect(heldItems.map(\.x), [0, 36, 8 + 36 + 24], "chord after the word, the next word just past it")

        // Lines of chords alone are counted in bars: they keep barlines, on
        // one set of columns, as wide as the sung lines.
        func measured(_ chords: Int, _ count: Int, from start: Int) -> [ChordProSheet.Line] {
            let words = (0..<count).map { k in
                ChordProSheet.Word(pieces: [ChordProSheet.Piece(chord: "G", text: "", bar: start + k)])
            }
            return stride(from: 0, to: count, by: count / 2).map { k in
                ChordProSheet.Line(words: Array(words[k..<(k + count / 2)]), system: 0, firstBar: start + k, bars: count / 2)
            }
        }
        let introLines = measured(1, 8, from: 0), interlude = measured(1, 4, from: 30)
        let barred = ChordProSheet.draw([introLines, sheetLines, interlude], width: 700, barLimit: 170, metrics: metrics)
        expect(barred[0].map(\.barlines.count), [5, 5], "an intro's four bars, five barlines")
        expect(barred[0][0].barlines, barred[0][1].barlines, "the intro's lines on the same columns")
        expect(Array(barred[0][0].barlines.prefix(3)), barred[2][0].barlines, "an interlude on the intro's columns")
        let widest = barred[1].map(\.width).max() ?? 0
        expect(abs(barred[0][0].width - widest) < 0.5, true, "the intro as wide as the sung lines: \(barred[0][0].width) vs \(widest)")
        // A bar too wide for the screen on its own still shows every word.
        let huge = ChordProSheet.song(systems: [bars((0..<12).map { at(0.1 + CGFloat($0) * 0.02, $0 == 0 ? g : nil, "가\($0)") })],
                                      chord: { names[$0] }, width: 100)
        expect(huge.sections.flatMap(\.lines).count > 1, true, "a bar wider than the screen breaks into lines of words")
        expect(huge.sections.flatMap(\.lines).allSatisfy { $0.firstBar == nil }, true, "and those lines are off the bars")

        // Printed bars that are one bar: a stem read as a barline, and notes
        // a staff could not finish. A narrow bar with its own chord stands.
        let stems = [bars([at(0.10, g, "가"), at(0.20, nil, "나"), at(0.30, nil, "다")],
                          [at(0.42, d, "앞")],
                          [at(0.44, nil, "도"), at(0.50, nil, "보"), at(0.60, c, "이")],
                          [at(0.70, g, "라"), at(0.78, nil, "마"), at(0.88, nil, "바")],
                          [at(0.90, c, "")]),
                     bars([at(0.10, nil, "선"), at(0.13, nil, "하")],
                          [at(0.20, d, "신"), at(0.30, nil, "목"), at(0.40, nil, "자")],
                          [at(0.45, g, "내"), at(0.55, nil, "아"), at(0.65, nil, "버")])]
        expect(ChordProSheet.barNumbers(stems), [0, 1, 1, 2, 3, 3, 4, 5],
               "a sliver joins its neighbour; a staff's first notes join the bar before; a chord's own bar stands")
        // A real bar with no chord of its own is a bar.
        let plain = [bars([at(0.10, g, "가"), at(0.25, nil, "나")], [at(0.35, nil, "다"), at(0.50, nil, "라")], [at(0.60, c, "마"), at(0.75, nil, "바")])]
        expect(ChordProSheet.barNumbers(plain), [0, 1, 2], "a whole bar with no chord stands")

        if failures == 0 {
            print("all chordpro checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
