//
//  check-chord-display.swift
//  SolaPraise
//
//  Checks how a chord symbol is shown: the music signs ♭ and ♯ in place of
//  the letters b and #, and which part is raised — the 7 of 「Am7」, the
//  maj7 of 「Cmaj7」 — while the root, the quality and the bass stay on
//  the line.
//
//  WHY THIS EXISTS: a sign put on the wrong letter — the b of 「sus」, the
//  b of a word that is not a chord — or a bass raised with the extension
//  looks like a different chord, and on a stand nobody stops to ask.
//
//  Run:
//      swiftc -O -o /tmp/chord-display Sources/Chords/ChordDisplay.swift Tools/check-chord-display.swift
//      /tmp/chord-display
//

import Foundation

@main
struct CheckChordDisplay {
    nonisolated(unsafe) static var failures = 0

    static func main() {
        func expect(_ symbol: String, _ base: String, _ raised: String, _ tail: String = "", line: Int = #line) {
            let got = ChordDisplay.parts(symbol)
            let want = ChordDisplay.Parts(base: base, raised: raised, tail: tail)
            if got != want {
                Self.failures += 1
                print("FAIL line \(line): 「\(symbol)」 → \(got.base)|\(got.raised)|\(got.tail), want \(base)|\(raised)|\(tail)")
            }
        }

        // Signs on the root and the bass.
        expect("Bb", "B♭", "")
        expect("F#m", "F♯m", "")
        expect("Eb/G", "E♭", "", "/G")
        expect("D/F#", "D", "", "/F♯")
        expect("Ab/Bb", "A♭", "", "/B♭")
        expect("B♭", "B♭", "")
        expect("C♯m7", "C♯m", "7")

        // The extension raised; the quality on the line.
        expect("G7", "G", "7")
        expect("Am7", "Am", "7")
        expect("Cmaj7", "C", "maj7")
        expect("CM7", "C", "M7")
        expect("Dsus4", "D", "sus4")
        expect("Dsus", "D", "sus")
        expect("Gadd9", "G", "add9")
        expect("A2", "A", "2")
        expect("C6/9", "C", "6/9")
        expect("Bdim", "Bdim", "")
        expect("Bdim7", "Bdim", "7")
        expect("C°7", "C°", "7")
        expect("Bm7b5", "Bm", "7♭5")
        expect("Bm7(b5)", "Bm", "7(♭5)")
        expect("G7#9", "G", "7♯9")
        expect("Fmaj7#11", "F", "maj7♯11")
        expect("Caug", "Caug", "")
        expect("C+", "C+", "")
        expect("Amaj7", "A", "maj7")
        expect("Am(maj7)", "Am", "(maj7)")
        expect("Bbm7/Eb", "B♭m", "7", "/E♭")
        expect("G7/B", "G", "7", "/B")
        expect("Esus4/G#", "E", "sus4", "/G♯")

        // Nothing raised, nothing signed.
        expect("C", "C", "")
        expect("Am", "Am", "")

        // An optional chord keeps its brackets on the line.
        expect("(E7)", "(E", "7", ")")
        expect("(Bb)", "(B♭", "", ")")

        // Not a chord: as written.
        expect("N.C.", "N.C.", "")
        expect("x2", "x2", "")
        // A bass note alone, written by hand.
        expect("/B", "", "", "/B")
        expect("/Bb", "", "", "/B♭")

        // 「signed」 is the parts in one string.
        if ChordDisplay.signed("Bbm7/Eb") != "B♭m7/E♭" { Self.failures += 1; print("FAIL signed: \(ChordDisplay.signed("Bbm7/Eb"))") }

        if Self.failures == 0 { print("chord display: all passed") } else { print("chord display: \(Self.failures) failed"); exit(1) }
    }
}
