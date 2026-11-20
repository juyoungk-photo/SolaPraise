//
//  check-chord-grammar.swift
//  SolaPraise
//
//  Checks what the learned chord reader's decoder lets a row spell
//  (ChordGrammar in ChordReader.swift), and where it cuts a strip into
//  pieces.
//
//  WHY THIS EXISTS: the decoder grows a row a character at a time and
//  throws away any prefix the grammar refuses. A grammar that refuses too
//  much silently drops real chords — 「G(sus4)」, 「C6/9」, a lone 「/C」 —
//  and one that allows too much lets 「Gm7)F」 through. Neither shows
//  anywhere but on a page, as a chord missing or wrong.
//
//  Run:
//      swiftc -O -o /tmp/chordgrammar \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift \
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

        // How a strip is cut into pieces. The model put no space across a
        // 「Verse」 box between two 「G」s, and was sure enough of the blank
        // there that adding one cost too much: the piece 「GG」 was dropped.
        func strip(_ characters: [(at: Int, Character)], frames: Int) -> [String] {
            let classes = ChordReader.alphabet.count + 1
            let lp: [[Float]] = (0..<frames).map { t in
                var frame = [Float](repeating: -14, count: classes)
                if let c = characters.first(where: { $0.at == t })?.1,
                   let k = ChordReader.alphabet.firstIndex(of: c) {
                    frame[k + 1] = -0.0001
                } else {
                    frame[0] = -0.0001
                    frame[1] = -11      // a space: unlikely, not impossible
                }
                return frame
            }
            let columns = ChordReader.Columns(logProbs: lp, scale: 2, width: frames * 2, height: 64,
                                              gray: [UInt8](repeating: 255, count: frames * 2 * 64), staffTop: 64)
            return ChordReader.read(columns).map(\.text)
        }
        let across = strip([(10, "G"), (115, "G")], frames: 140)
        check("two chords with a box's width of blank between are both read (\(across))", across == ["G", "G"])
        let close = strip([(10, "G"), (31, "7")], frames: 60)
        check("a chord whose characters stand 20 columns apart stays one (\(close))", close == ["G7"])

        print(failures == 0 ? "\nall chord grammar checks passed" : "\n\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
