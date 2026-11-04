//
//  RecordingFormRun.swift
//  SolaPraise
//
//  RecordingForm's run: the recording's beats, its words where the device
//  can hear them, and the chart followed through both.
//

import Foundation

extension RecordingForm {

    /// The words first — on the device, quick — then the beats. Where
    /// the words cannot be heard (before iOS 26, or no Korean model),
    /// Music Understanding says where someone sang (iOS 27): without
    /// either, an interlude reads as a verse (bench: 79% with its voice).
    static func suggest(url: URL, title: String, chart: [FormSuggestion.ChartSection],
                        report: @escaping @Sendable (Double, String) -> Void) async -> Outcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var words: [FormSuggestion.SungWord] = []
        if #available(iOS 26.0, *), chart.contains(where: { $0.phrases.contains { !$0.words.isEmpty } }) {
            report(0, "가사 듣는 중…")
            words = (try? await LyricTranscription.words(in: url)) ?? []
        }
        var given = ChordFileAnalysis.Given()
        #if canImport(MusicUnderstanding)
        if #available(iOS 27.0, *) {
            report(0, words.isEmpty ? "박자 · 노래 부분 분석 중…" : "박자 · 키 분석 중…")
            if let apple = try? await AppleMusicAnalysis.given(for: url, sections: words.isEmpty) { given = apple }
        }
        #endif
        let found = given
        let outcome = await Task.detached(priority: .userInitiated) {
            ChordFileAnalysis.run(url: url, title: title, given: found, isCancelled: { Task.isCancelled }, report: report)
        }.value
        guard case .success(let analysis) = outcome else { return .failure("녹음을 분석하지 못했습니다.") }
        let vocals = words.isEmpty ? given.vocals : FormSuggestion.sungRanges(words)
        if let followed = FormSuggestion.follow(beats: analysis.beats, duration: analysis.duration,
                                                vocals: words.isEmpty ? given.vocals : [], words: words, chart: chart) {
            return .suggestion(followed, heardWords: !words.isEmpty)
        }
        // No marks to follow, or a recording that does not follow them.
        if let repeated = FormSuggestion.suggest(chords: analysis.session.chords, bars: analysis.rhythm?.downbeats ?? [],
                                                 duration: analysis.duration, sections: given.sections, vocals: vocals) {
            return .suggestion(repeated, heardWords: false)
        }
        return .failure(chart.isEmpty ? "악보에 1절·후렴 같은 표시가 없고, 녹음에서도 반복을 찾지 못했습니다."
                                      : "녹음이 이 악보를 따라가지 않습니다. 다른 곡의 녹음은 아닌가요?")
    }
}
