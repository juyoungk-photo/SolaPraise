//
//  check-recording-form.swift
//  SolaPraise
//
//  Checks the 코드표 as 「녹음에서 진행 제안」 follows it: each marked part
//  with its lines' words and chords, in the detector's vocabulary.
//
//  WHY THIS EXISTS: a chart handed over without its words or its chords
//  still gives a suggestion — on chords alone, or on nothing — and looks
//  like the feature working badly rather than not being fed. The bench
//  found the words worth 80% → 96% of each song named rightly.
//
//  Run:
//      swiftc -O -o /tmp/recordingform \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift \
//          Packages/ScoreKit/Sources/ScoreKitReader/ScoreChart.swift Packages/ScoreKit/Sources/ScoreKitCore/LyricSpacing.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordProSheet.swift \
//          Sources/Chords/ChordModels.swift Sources/Team/SongForm.swift Sources/Chords/BeatChords.swift \
//          Sources/Chords/FormSuggestion.swift Sources/Chords/RecordingForm.swift \
//          Tools/check-recording-form.swift
//      /tmp/recordingform
//

import Foundation

@main
struct CheckRecordingForm {
    static var failures = 0

    static func expect<T: Equatable>(_ got: T, _ want: T, _ label: String) {
        let ok = got == want
        print("\(ok ? "✓" : "✗") \(label)\(ok ? "" : " — got \(got)")")
        if !ok { failures += 1 }
    }

    static func main() {
        typealias P = ChordProSheet.Piece
        func line(_ words: [[P]]) -> ChordProSheet.Line {
            ChordProSheet.Line(words: words.map { ChordProSheet.Word(pieces: $0) }, system: 0)
        }
        let song = ChordProSheet.Song(title: nil, key: "E", sections: [
            .init(kind: .verse, label: "1절", lines: [
                line([[P(chord: "E", text: "어려운")], [P(chord: nil, text: "일")], [P(chord: "B7", text: "당할")], [P(chord: "E", text: "때")]]),
                line([[P(chord: "A", text: "나의")], [P(chord: nil, text: "믿음"), P(chord: "C#m7", text: "적으나")]]),
            ]),
            .init(kind: .chorus, label: "후렴", lines: [
                line([[P(chord: "E/G#", text: "세월")], [P(chord: "F#sus4", text: "지나")]]),
            ]),
            .init(kind: .verse, label: "2절", lines: [line([[P(chord: "E", text: "성령께서")]])]),
            .init(kind: .chorusAgain, label: "후렴", lines: []),
            .init(kind: .plain, label: nil, lines: [line([[P(chord: "E", text: "아멘")]])]),
        ])
        let chart = RecordingForm.chart(from: song)
        expect(chart.map(\.label), ["1절", "후렴", "2절"], "marked parts only; 「후렴」 named again after a verse is the one printed")
        expect(chart.first?.phrases.map(\.words), ["어려운 일 당할 때", "나의 믿음적으나"], "each line its words, a word's pieces joined")
        expect(chart.first?.phrases.map { $0.chords.map { $0.symbol() } }, [["E", "B7", "E"], ["A", "C#m7"]],
               "each line its chords, in order")
        expect(chart[1].chords.map(\.bass), [8, nil], "a slash chord keeps its bass")
        expect(chart[1].chords.map(\.quality), [.major, .sus4], "F#sus4 read as sus4")
        expect(RecordingForm.chord("G13")?.quality, .major, "a chord outside the vocabulary is its triad")
        expect(RecordingForm.chord("Bbm9")?.root, 10, "Bbm9's root")
        expect(RecordingForm.chord("Faith") == nil, true, "a word is not a chord")

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
