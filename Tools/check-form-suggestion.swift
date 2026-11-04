//
//  check-form-suggestion.swift
//  SolaPraise
//
//  Checks the 진행 suggested from a made-up recording: a hymn — intro,
//  verse and chorus twice, an interlude, verse and chorus — whose chorus
//  shares much of the verse's harmony, as the recorded hymns do.
//
//  WHY THIS EXISTS: the first grouping put a hymn's chorus with its verse
//  (75% of beats alike) and a last chorus with the verse it met first
//  rather than the chorus it matched (Tools/bench-chord-audio.swift
//  --form). Both read as a plausible 진행 — 「V1 V2 V3」 — and a leader
//  would only find out by listening.
//
//  Run:
//      swiftc -O -o /tmp/formsuggestion \
//          Sources/Chords/ChordModels.swift Sources/Team/SongForm.swift \
//          Sources/Chords/BeatChords.swift Sources/Chords/FormSuggestion.swift \
//          Tools/check-form-suggestion.swift
//      /tmp/formsuggestion
//

import Foundation

@main
struct CheckFormSuggestion {
    static var failures = 0

    static func expect(_ got: String?, _ want: String, _ label: String) {
        let ok = got == want
        print("\(ok ? "✓" : "✗") \(label)\(ok ? "" : " — got \(got ?? "nil")")")
        if !ok { failures += 1 }
    }

    static func main() {
        let bar = 2.0   // seconds
        // D major. Verse: D G D A | Bm Em A D. Chorus: Bm Em A D | G A D D —
        // the same chords in another order, as a hymn's refrain often is.
        let D = Chord(root: 2, quality: .major), G = Chord(root: 7, quality: .major)
        let A = Chord(root: 9, quality: .major), Bm = Chord(root: 11, quality: .minor)
        let Em = Chord(root: 4, quality: .minor)
        let verse = [D, G, D, A, Bm, Em, A, D]
        let chorus = [Bm, Em, A, D, G, A, D, D]
        let intro = [D, A, D, D]

        // I V C V C IT V C, a chord to a bar.
        let plan: [(String, [Chord], Bool)] = [
            ("I", intro, false), ("V", verse, true), ("C", chorus, true), ("V", verse, true),
            ("C", chorus, true), ("IT", intro, false), ("V", verse, true), ("C", chorus, true),
        ]
        var chords: [SessionChord] = []
        var sections: [ClosedRange<TimeInterval>] = []
        var vocals: [ClosedRange<TimeInterval>] = []
        var time = 0.0
        for (_, part, sung) in plan {
            let start = time
            for chord in part {
                chords.append(SessionChord(chord: chord, timestamp: time))
                time += bar
            }
            sections.append(start...time)
            if sung { vocals.append(start...time) }
        }
        let bars = stride(from: 0.0, to: time, by: bar).map { $0 }

        let suggestion = FormSuggestion.suggest(chords: chords, bars: bars, duration: time,
                                                sections: sections, vocals: vocals)
        expect(suggestion?.form.text, "I V1 C V2 C IT V3 C", "a hymn: verse and chorus told apart though they share chords")
        expect(suggestion.map { String(format: "%.0f", $0.parts[2].range.lowerBound) }, "24",
               "the first chorus starts where it was sung (0:24)")

        // The last chorus sung a bar late: still the chorus.
        var late = chords
        late.removeLast(8)
        let lateStart = late.last!.timestamp + bar
        late.append(SessionChord(chord: D, timestamp: lateStart))
        for (i, chord) in chorus.enumerated() { late.append(SessionChord(chord: chord, timestamp: lateStart + bar + Double(i) * bar)) }
        var lateSections = sections
        lateSections[lateSections.count - 1] = lateSections.last!.lowerBound...(lateStart + bar * 9)
        var lateVocals = vocals
        lateVocals[lateVocals.count - 1] = lateSections.last!
        let lateSuggestion = FormSuggestion.suggest(chords: late, bars: bars, duration: lateStart + bar * 9,
                                                    sections: lateSections, vocals: lateVocals)
        expect(lateSuggestion?.form.text, "I V1 C V2 C IT V3 C", "a chorus a bar late is still the chorus")

        // Nobody singing anywhere known: every part is taken as sung.
        let unknown = FormSuggestion.suggest(chords: chords, bars: bars, duration: time,
                                             sections: Array(sections.dropFirst()), vocals: [])
        expect(unknown?.form.parts.first, "V1", "no voice data: the first part is the verse")

        // Followed through the chart, on each beat's sound: the hymn played
        // a tone up from its chart (in E, the chart in D), four beats a bar.
        var beats: [BeatChords.Beat] = []
        for chord in chords {
            let template = BeatChords.template(for: chord.asChord.transposed(by: 2)).map(Float.init)
            for beat in 0..<4 {
                beats.append(BeatChords.Beat(time: chord.timestamp + Double(beat) * bar / 4,
                                             chroma: template, bass: [Float](repeating: 0, count: 12),
                                             position: beat))
            }
        }
        let chart = [FormSuggestion.ChartSection(label: "1절", chords: verse),
                     FormSuggestion.ChartSection(label: "후렴", chords: chorus)]
        let followed = FormSuggestion.follow(beats: beats, duration: time, vocals: vocals, chart: chart)
        expect(followed?.form.text, "I V1 C V2 C IT V3 C", "followed through the chart, a tone up: named by its marks")
        let onSections = FormSuggestion.follow(beats: beats, duration: time, sections: sections, vocals: vocals, chart: chart)
        expect(onSections?.form.text, "I V1 C V2 C IT V3 C", "and on given sections")
        expect(FormSuggestion.part(forLabel: "B 2"), "C", "a Korean chart's 「B」 is the chorus")
        expect(FormSuggestion.part(forLabel: "Verse 2"), "V2", "「Verse 2」 is V2")
        expect(FormSuggestion.follow(beats: beats, duration: time, vocals: vocals,
                                     chart: [.init(label: "그냥 메모", chords: verse)])?.form.text ?? "none",
               "none", "a chart with no marks: no suggestion")

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
