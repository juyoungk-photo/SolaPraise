//
//  check-score-chords.swift
//  SolaPraise
//
//  Checks which text on a score is treated as a chord, and what it becomes
//  when transposed.
//
//  WHY THIS EXISTS: this decision is invisible and consequential. A symbol
//  wrongly RECOGNISED puts a chord on a chart nobody played. A symbol
//  wrongly REJECTED leaves the old key sitting in the middle of a
//  transposed page — a chart in two keys at once, which is unplayable in a
//  way a missing chord is not. Neither failure throws, logs, or looks wrong
//  until somebody is holding the page on a Sunday.
//
//  So the suite is mostly REJECTIONS. Accepting G and Bm7 is easy; the work
//  is in refusing "Face", "Dad", "Bead" and "Cab" while still accepting
//  "C#m7b5" and "G/B".
//
//  Run:
//      swiftc -O -o /tmp/scorecheck \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Tools/check-score-chords.swift
//      /tmp/scorecheck
//

import Foundation

@main
struct CheckScoreChords {

    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok {
            let text = detail()
            if !text.isEmpty { print("       \(text)") }
            failures += 1
        }
    }

    /// Symbols a worship chart actually carries.
    static let chords = [
        "C", "G", "Am", "F", "D7", "Em7", "Bm", "A#", "Bb",
        "Csus4", "Dsus2", "Gadd9", "Fmaj7", "Bm7b5", "C#m7",
        "G/B", "D/F#", "Ab/C", "Edim", "Caug", "F6", "A7sus4"
    ]

    /// Text that appears on a page and must NOT be transposed.
    ///
    /// The English words are the dangerous ones: every letter A–G is also a
    /// word or the start of one, and a chart with English lyrics will put
    /// them directly under the chord line.
    static let notChords = [
        "Face", "Dad", "Bead", "Cab", "Age", "Bag", "Deed", "Edge",
        "Amen", "Faith", "Grace", "Be", "Can", "Bad", "Dear",
        "Verse", "Chorus", "Bridge", "Intro", "1절", "후렴",
        "주님", "은혜", "Capo", "Key", "BPM", "4/4", "120", "x2"
    ]

    static func main() {
        for symbol in chords {
            check("accepts \(symbol)", ScoreChordText.parse(symbol) != nil, "rejected")
        }
        for word in notChords {
            let parsed = ScoreChordText.parse(word)
            check("rejects \(word)", parsed == nil,
                  "read as \(parsed.map { ScoreChordText.transpose($0, by: 0) } ?? "?")")
        }

        // Transposition itself.
        let moves: [(String, Int, String)] = [
            ("C", 2, "D"), ("G", 1, "G#"), ("Am", 3, "Cm"),
            ("Bb", 2, "C"),
            // Bb up one is B natural, NOT Cb. A flat chart stays in flats
            // where flats exist, but the seventh degree is a white note and
            // spelling it Cb would be wrong on the page.
            ("Bb", 1, "B"),
            ("F#m7", 1, "Gm7"), ("G/B", 5, "C/E"),
            ("D", -2, "C"), ("C", -1, "B"), ("C", 12, "C")
        ]
        for (from, by, want) in moves {
            let got = ScoreChordText.transpose(text: from, by: by)
            check("\(from) +\(by) → \(want)", got == want, "got \(got ?? "nil")")
        }

        // Accidental STYLE is preserved: a chart in flats stays in flats,
        // because picking "correctly" per key means telling a team their own
        // chart is written wrong.
        check("sharp chart stays sharp",
              ScoreChordText.transpose(text: "C#", by: 1) == "D", "")
        check("flat chart stays flat",
              ScoreChordText.transpose(text: "Eb", by: 2) == "F", "")
        check("a flat root keeps flats when it moves to a black note",
              ScoreChordText.transpose(text: "Eb", by: 1) == "E", "")
        check("a sharp root keeps sharps when it moves to a black note",
              ScoreChordText.transpose(text: "D", by: 1) == "D#", "")
        // 「C/B♭」: the root says nothing, the bass is in flats — read off a
        // chart it came back 「C/A#」 (2026-11-08).
        for (from, by, want) in [("C/Bb", 0, "C/Bb"), ("C/Bb", 2, "D/C"), ("C/Bb", 1, "Db/B"), ("F/A", 1, "F#/A#"),
                                 ("C#/Bb", 0, "C#/A#")] {
            let got = ScoreChordText.transpose(text: from, by: by)
            check("\(from) +\(by) → \(want)", got == want, "got \(got ?? "nil")")
        }

        // Unicode accidentals, which is what a typeset score uses.
        check("♯ is read as #", ScoreChordText.parse("F♯m") != nil, "rejected")
        check("♭ is read as b", ScoreChordText.parse("B♭") != nil, "rejected")

        // The key guess.
        check("most common root wins",
              ScoreChordText.likelyRoot(of: ["G", "C", "G", "D", "G"]) == 7,
              "got \(ScoreChordText.likelyRoot(of: ["G", "C", "G", "D", "G"]) ?? -1)")
        check("no chords, no key", ScoreChordText.likelyRoot(of: ["Verse", "주님"]) == nil)

        // THE CHART THAT SHIPPED WRONG: a song in G with more D chords than
        // G chords. By most-common-root it was "in D", and the page was
        // moved six steps instead of one.
        let dense = ["G", "D/F#", "Em7", "C", "Dsus4", "D", "G", "C/E", "D", "G",
                     "Am7", "D7", "Bm", "Em", "Am", "D", "G", "E", "A", "D",
                     "C", "G/B", "Am", "G", "F", "C/E", "Dm7", "G7", "C"]
        check("a G chart with many D chords is in G",
              ScoreChordText.likelyRoot(of: dense) == 7,
              "got \(ScoreChordText.likelyRoot(of: dense) ?? -1)")
        check("a D chart is in D",
              ScoreChordText.likelyRoot(of: ["D", "A", "Bm", "G", "D", "A", "G", "D"]) == 2)
        check("a song in Em reads as its relative major, G",
              ScoreChordText.likelyRoot(of: ["Em", "C", "G", "D", "Em", "C", "D", "Em"]) == 7)
        // A suffix printed raised in parentheses, or in capitals.
        for (written, expected) in [("G(sus4)", "Asus4"), ("G(SUS4)", "Asus4"), ("G(SuS4)", "Asus4"),
                                    ("C(add9)", "Dadd9"), ("GSUS4", "Asus4"), ("D(M7)", "EM7")] {
            let moved = ScoreChordText.transpose(text: written, by: 2)
            check("「\(written)」 is a chord and moves to \(expected)", moved == expected, "got \(moved ?? "nil")")
        }
        check("「G(Live)」 is not a chord", ScoreChordText.parse("G(Live)") == nil)

        // Tensions in brackets after the quality, as Korean charts write
        // them: the chord moves, the colour does not — it is counted from
        // the root. Left out, 「C♯m7(9)」 stayed in the old key on a
        // transposed page.
        for (written, by, expected) in [("C#m7(9)", 2, "D#m7(9)"), ("E♭7(sus4)", 2, "F7(sus4)"),
                                        ("Bbm7(9)", 2, "Cm7(9)"), ("G7(♭9,13)", 1, "G#7(b9,13)"),
                                        ("Dm7(add11)", 2, "Em7(add11)"), ("F#m7(11)", -1, "Fm7(11)"),
                                        ("A7(9)/C#", 2, "B7(9)/D#"), ("C(9)", 5, "F(9)"),
                                        ("(A7(9))", 2, "(B7(9))"), ("Cmaj7(#11)", 2, "Dmaj7(#11)")] {
            let moved = ScoreChordText.transpose(text: written, by: by)
            check("「\(written)」 +\(by) → \(expected)", moved == expected, "got \(moved ?? "nil")")
        }
        check("「C♯m7(9)」 is a C♯m7 underneath", ScoreChordText.parse("C#m7(9)")?.quality == "m7")
        check("「A7(b9)」 keeps the quality it always had", ScoreChordText.parse("A7(b9)")?.suffix == "7(b9)"
              && ScoreChordText.parse("A7(b9)")?.quality == "7(b9)")
        for word in ["A(1)", "C(Cb2)", "E(9", "Am(I)", "D(9)(11)", "G7()", "B(x2)"] {
            check("「\(word)」 is not a chord", ScoreChordText.parse(word) == nil)
        }

        // Symbols as charts print them (ScoreChordText.conventional): a
        // dash for a minor, a minus or plus for an altered note, a
        // triangle, ø, °, a publisher's mi and ma. A dash once read as a
        // ♯ made 「F7-9」 an F7♯9 and 「E-7」 an E♯7.
        for (written, by, expected) in [("E-7", 2, "F#m7"), ("Bb-7/F", 2, "Cm7/G"), ("A-", 2, "Bm"),
                                        ("G7-9", 2, "A7b9"), ("C7-5", 2, "D7b5"), ("E7+9/G#", 2, "F#7#9/A#"),
                                        ("C-7-5", 2, "Dm7b5"), ("C7(13-5)", 2, "D7(13b5)"),
                                        ("CΔ7", 2, "Dmaj7"), ("CΔ", 2, "Dmaj7"), ("C-Δ7", 2, "Dm(maj7)"),
                                        ("Cmi7", 2, "Dm7"), ("Cma7", 2, "Dmaj7"), ("Bø7", 2, "C#m7b5"),
                                        ("C°7", 2, "Ddim7"), ("D+7", 2, "E7#5"), ("C+", 2, "D+")] {
            let moved = ScoreChordText.transpose(text: written, by: by)
            check("「\(written)」 +\(by) → \(expected)", moved == expected, "got \(moved ?? "nil")")
        }
        for word in ["A-men", "E-ven", "D.C.", "N.C.", "Fine", "Coda", "-7"] {
            check("「\(word)」 is not a chord", ScoreChordText.parse(word) == nil)
        }

        // A key in the file name: what was printed, so it beats a guess.
        let hints: [(String, Int?, String?)] = [
            ("주의 이름 높이며 | HOLY NAME | LIVE WORSHIP | Album Title (G).pdf", 7, "G"),
            ("주님 뜻대로 [Bb].pdf", 10, "Bb"),
            ("Way Maker - Key of E.pdf", 4, "E"),
            ("Oceans Key: Dm.png", 5, "Dm"),
            ("Goodness of God (A Key).pdf", 9, "A"),
            ("은혜 A키.jpg", 9, "A"),
            ("Build My Life (F#m).pdf", 9, "F#m"),
            ("Holy Spirit (E♭).pdf", 3, "Eb"),
            ("How Great (C major).pdf", 0, "C"),
            // Not keys: a word in brackets, a capital in a title, a version.
            ("Amazing Grace (Live).pdf", nil, nil),
            ("Great Are You Lord (Gospel).pdf", nil, nil),
            ("A Mighty Fortress.pdf", nil, nil),
            ("Edition B Final.pdf", nil, nil),
            ("Way Maker (2).pdf", nil, nil),
        ]
        for (name, root, written) in hints {
            let hint = ScoreChordText.keyHint(in: name)
            check("key hint in 「\(name)」", hint?.root == root && hint?.written == written,
                  "got \(hint.map { "\($0.written) → \($0.root)" } ?? "none")")
        }

        check("Bb with flats", ScoreChordText.likelyRoot(of: ["Bb", "F", "Gm", "Eb", "F", "Bb"]) == 10)

        // Optional chords: 「(E7)」 — or a run, 「(A … F#m)」 — keep their
        // brackets in any key; a raised quality 「G(sus4)」 is not one.
        let optional: [(String, Int, String?)] = [
            ("(E7)", 2, "(F#7)"), ("(A", 2, "(B"), ("F#m)", 2, "G#m)"), ("(D/F#)", -2, "(C/E)"),
            ("G(sus4)", 2, "Asus4"), ("(G(sus4))", 2, "(Asus4)"), ("(", 2, nil), (")", 2, nil), ("()", 2, nil),
        ]
        for (written, by, want) in optional {
            let got = ScoreChordText.transpose(text: written, by: by)
            check("optional 「\(written)」 +\(by)", got == want, "got \(got ?? "nil")")
        }
        check("optional bass alone keeps brackets", ScoreChordText.transposeBassOnly("(/B)", by: 1) == "(/C)")
        check("optional chords count for the key", ScoreChordText.likelyRoot(of: ["G", "(C)", "D", "(Em7)", "G"]) == 7)

        print(failures == 0
              ? "\nall score chord checks passed"
              : "\n\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
