//
//  RecordingForm.swift
//  SolaPraise
//
//  「녹음에서 진행 제안」: a recording of the song — the team's own, or a
//  file — followed through its chart, for the leader to take or correct
//  in 곡 정보. Never written by itself, and run only from the button.
//
//  The chart is the song's 코드표 (ChordProSheet): its parts as marked —
//  1절, 2절, 후렴 — each its lines, their words and chords. The recording
//  gives its beats (ChordFileAnalysis) and, on iOS 26, its words
//  (LyricTranscription). FormSuggestion.follow weighs both: on the bench
//  96% of each song named rightly with the words, 80% on chords alone.
//
//  Here the chart; the run is RecordingFormRun.swift, apart so that
//  Tools/check-recording-form.swift builds this without the app's audio.
//
//  A chart with no marks — one verse throughout, as a 코드표 reads most
//  songs that are not hymns — has nothing to name parts by; the parts are
//  then suggested from how the recording repeats itself.
//

import Foundation

enum RecordingForm {

    enum Outcome {
        /// `heardWords`: the words were read and used, not chords alone.
        case suggestion(FormSuggestion.Suggestion, heardWords: Bool)
        case failure(String)
    }

    /// The 코드표 as FormSuggestion follows it: every marked part, each
    /// line a phrase. A 후렴 printed once and only named after the later
    /// verses is the same part, and is left to its first printing.
    static func chart(from song: ChordProSheet.Song) -> [FormSuggestion.ChartSection] {
        song.sections.compactMap { section in
            guard let label = section.label, !section.lines.isEmpty else { return nil }
            let phrases = section.lines.map { line in
                FormSuggestion.ChartSection.Phrase(
                    words: line.words.map { $0.pieces.map(\.text).joined() }.joined(separator: " "),
                    chords: line.words.flatMap(\.pieces).compactMap { $0.chord.flatMap(chord) })
            }
            return FormSuggestion.ChartSection(label: label, phrases: phrases)
        }
    }

    /// A chart's chord symbol as the detector's vocabulary — the nearest
    /// triad where it has no word for it (G13 is G).
    static func chord(_ symbol: String) -> Chord? {
        guard let parsed = ScoreChordText.parse(symbol) else { return nil }
        // 「C♯m7(9)」 is a C♯m7 to the detector: the colour has no word there.
        let suffix = parsed.quality
        let quality: ChordQuality
        switch suffix {
        case "", "maj", "M": quality = .major
        case "m", "min": quality = .minor
        case "7": quality = .dominant7
        case "maj7", "M7", "Maj7": quality = .major7
        case "m7": quality = .minor7
        case "sus2": quality = .sus2
        case "sus4", "sus", "4": quality = .sus4
        case "add9", "add2", "2": quality = .add9
        case "6": quality = .sixth
        case "m6": quality = .minor6
        case "dim", "°": quality = .diminished
        case "aug", "+": quality = .augmented
        default:
            let minor = (suffix.hasPrefix("m") && !suffix.hasPrefix("maj")) || suffix.hasPrefix("dim") || suffix == "ø"
            quality = minor ? .minor : .major
        }
        return Chord(root: parsed.root, quality: quality, bass: parsed.bass)
    }
}
