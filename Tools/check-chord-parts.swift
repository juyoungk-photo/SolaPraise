//
//  check-chord-parts.swift
//  SolaPraise
//
//  Checks the stand's 코드 추가 wheels against the reader that saves them.
//
//  WHY THIS EXISTS: a quality on the wheel that ScoreChordText does not
//  know would be offered, picked, and then refused on 저장 with 「코드로
//  읽을 수 없습니다」 — the wheel and the reader disagreeing, silently, until
//  somebody picks that one. And typed text that turns the wheels to the
//  wrong chord would save something other than what was typed.
//
//  Run:
//      swiftc -O -o /tmp/chordparts \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Sources/Chords/ChordParts.swift \
//          Tools/check-chord-parts.swift
//      /tmp/chordparts
//

import Foundation

@main
struct CheckChordParts {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ message: String) {
            if !ok { failures += 1; print("FAIL: \(message)") }
        }

        // Every chord the wheels can make is one the stand reads.
        for root in ChordParts.roots {
            for quality in ChordParts.qualities {
                for bass in [""] + ChordParts.roots {
                    let parts = ChordParts(root: root, quality: quality, bass: bass)
                    expect(ScoreChordText.parse(parts.text) != nil, "the reader refuses 「\(parts.text)」")
                    // And typed back, it turns the wheels to the same place.
                    expect(ChordParts(parts.text) == parts, "「\(parts.text)」 does not read back as itself")
                }
            }
        }

        // A bass note alone: made on the wheels, read and moved by the stand.
        for bass in ChordParts.roots {
            let parts = ChordParts(root: "", bass: bass)
            expect(parts.text == "/" + bass, "bass alone writes 「\(parts.text)」")
            expect(ScoreChordText.bassOnly(parts.text) != nil, "the stand refuses 「\(parts.text)」")
            expect(ChordParts(parts.text) == parts, "「\(parts.text)」 does not read back as itself")
        }
        expect(ScoreChordText.transposeBassOnly("/B", by: 2) == "/C#", "「/B」 up two")
        expect(ScoreChordText.transposeBassOnly("/Bb", by: 2) == "/C", "「/Bb」 up two, in flats")
        expect(ScoreChordText.transposeBassOnly("/F#", by: -1) == "/F", "「/F#」 down one")
        // Not by the page reader: a stray slash read off a page is no chord.
        expect(ScoreChordText.parse("/B") == nil, "the page reader takes 「/B」")
        expect(ScoreChordText.bassOnly("/H") == nil && ScoreChordText.bassOnly("B") == nil
               && ScoreChordText.bassOnly("/Bm") == nil, "bass alone is a note after a slash, and only that")

        // add2 and the worship chart's 「A2」: on the wheel.
        expect(ChordParts("Aadd2") == ChordParts(root: "A", quality: "add2"), "Aadd2 on the wheels")
        expect(ChordParts("A2") == ChordParts(root: "A", quality: "2"), "A2 on the wheels")

        // An optional chord, as printed: its brackets kept, read and moved.
        var optional = ChordParts(root: "E", quality: "7")
        optional.isOptional = true
        expect(optional.text == "(E7)", "optional writes 「\(optional.text)」")
        expect(ChordParts("(E7)") == optional, "「(E7)」 reads back as itself")
        expect(ScoreChordText.parse(optional.text) != nil, "the stand refuses 「(E7)」")
        expect(ChordParts("(A")?.opens == true && ChordParts("(A")?.closes == false, "「(A」 opens a run")
        expect(ChordParts("F#m)")?.closes == true && ChordParts("F#m)")?.opens == false, "「F#m)」 closes a run")
        expect(ChordParts("(/B)")?.isBassOnly == true && ChordParts("(/B)")?.text == "(/B)", "bass alone, optional")
        expect(ChordParts("G(sus4)") == nil || ChordParts("G(sus4)")?.isOptional == false, "a raised quality is no bracket")
        var plain = optional
        plain.isOptional = false
        expect(plain.text == "E7", "brackets off")

        // Typed the way people type.
        let typed: [(String, ChordParts?)] = [
            ("G", ChordParts(root: "G")),
            ("Em7", ChordParts(root: "E", quality: "m7")),
            ("D/F#", ChordParts(root: "D", bass: "F#")),
            ("C#m", ChordParts(root: "C#", quality: "m")),
            ("Bbsus4", ChordParts(root: "Bb", quality: "sus4")),
            ("F♯m7♭5", ChordParts(root: "F#", quality: "m7b5")),
            (" A7sus4 ", ChordParts(root: "A", quality: "7sus4")),
            ("Gmaj7/B", ChordParts(root: "G", quality: "maj7", bass: "B")),
            // Halfway through typing: the wheels wait.
            ("", nil),
            ("Em", ChordParts(root: "E", quality: "m")),
            ("Emaj", nil),
            ("D/", nil),
            ("/", nil),
            ("/B", ChordParts(root: "", bass: "B")),
            // Not chords.
            ("H", nil),
            ("사랑", nil),
        ]
        for (text, want) in typed {
            expect(ChordParts(text) == want, "「\(text)」 reads as \(String(describing: ChordParts(text)))")
        }

        expect(ChordParts.display("F#") == "F♯" && ChordParts.display("Bb") == "B♭"
               && ChordParts.display("E") == "E", "wheel spelling")

        if failures == 0 {
            print("all chord parts checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
