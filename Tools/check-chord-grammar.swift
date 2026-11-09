//
//  check-chord-grammar.swift
//  SolaPraise
//
//  Checks what the learned chord reader's decoder lets a row spell
//  (ChordGrammar in ChordReader.swift).
//
//  WHY THIS EXISTS: the decoder grows a row a character at a time and
//  throws away any prefix the grammar refuses. A grammar that refuses too
//  much silently drops real chords — 「G(sus4)」, 「C6/9」, a lone 「/C」 —
//  and one that allows too much lets 「Gm7)F」 through. Neither shows
//  anywhere but on a page, as a chord missing or wrong.
//
//  Run:
//      swiftc -O -o /tmp/chordgrammar \
//          Sources/Chords/ScoreChordText.swift Sources/Chords/ChordReader.swift \
//          Tools/check-chord-grammar.swift
//      /tmp/chordgrammar
//

import Foundation

@main
struct CheckChordGrammar {
    static var failures = 0

    static func check(_ name: String, _ ok: Bool) {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    static func main() {
        // Whole rows, as charts print them.
        let rows = [
            "C", "C#m7", "Bb/D", "/C", "(E7)", "G(sus4)", "C6/9", "C6/E", "(A", "F#m)",
            "Fsus F", "Bbmaj7 Bb6 C6 C", "Db+", "Bdim", "Gm7/C", "C(add9)", "D(M7)", "Gm7b5",
            "C/Bb", "F(add2) Bb/F F", "Am9 A9 Am/D D7", "(C/D)", "E/G# F#m7 B7 Esus4", "C°",
            "Bbm6/Db", "A2 D2", "Esus4 E", "",
        ]
        for row in rows {
            check("「\(row)」 is a row of chords", ChordGrammar.isComplete(Array(row)))
            // And every prefix of it may still become one.
            let chars = Array(row)
            let prefixesOK = (0...chars.count).allSatisfy { ChordGrammar.allows(Array(chars[0..<$0])) }
            check("「\(row)」 can be grown a character at a time", prefixesOK)
        }
        // What must not come out.
        let refused = [
            "Gm7)F", "H", "Cx", "C  D", " C", "Hm", "C/H", "Cmaj7x", "C7 ", "Faith", "Bead",
            "C//E", "((C", "Am)(", "x2",
        ]
        for row in refused {
            check("「\(row)」 is not a row of chords", !ChordGrammar.isComplete(Array(row)))
        }
        // A closing bracket alone closes a run opened chords before: 「(A … F#m)」.
        check("「C)」 closes an optional run", ChordGrammar.isComplete(Array("C)")))
        // Prefixes that may still grow.
        for partial in ["C/", "C6/", "(", "C#m", "G(su", "Bbma", "/"] {
            check("「\(partial)」 may become a chord", ChordGrammar.allows(Array(partial)))
            check("「\(partial)」 is not one yet", !ChordGrammar.isComplete(Array(partial)) || partial == "C#m")
        }
        for dead in ["Gm7)F", "Cx", "Hm", "C  "] {
            check("「\(dead)」 cannot become one", !ChordGrammar.allows(Array(dead)))
        }

        print(failures == 0 ? "\nall chord grammar checks passed" : "\n\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
