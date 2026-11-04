//
//  LyricTranscription.swift
//  SolaPraise
//
//  The words sung on a recording, each with when it was sung — for
//  following the recording through its chart (FormSuggestion.follow), so
//  the 진행 suggested names a hymn's verses by their words.
//
//  HOW: SpeechTranscriber (iOS 26), on the device. It reads Korean
//  singing well — on the recorded hymns nearly every phrase came back
//  word for word — and, unlike the older SFSpeechRecognizer, asks for no
//  speech-recognition permission: nothing leaves the phone. The Korean
//  model is fetched by the system the first time, once.
//
//  Only when asked (「녹음에서 진행 제안」), never on opening a song or
//  analysing a file. The words are used and dropped: never stored, never
//  put on the sheet.
//

import AVFoundation
import Foundation
import Speech

@available(iOS 26.0, macOS 26.0, *)
enum LyricTranscription {

    enum Failure: LocalizedError {
        case noKorean
        var errorDescription: String? { "이 기기에서는 한국어 가사를 읽을 수 없습니다." }
    }

    /// SpeechTranscriber where the device has it; DictationTranscriber —
    /// the same reader made for dictation, on more devices — where not
    /// (the simulator has only that one).
    static func words(in url: URL, locale: Locale = Locale(identifier: "ko-KR")) async throws -> [FormSuggestion.SungWord] {
        if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [],
                                                attributeOptions: [.audioTimeRange])
            let heard = Task {
                var words: [FormSuggestion.SungWord] = []
                for try await result in transcriber.results { words += timed(result.text) }
                return words
            }
            try await analyse(url, with: transcriber)
            return try await heard.value
        }
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { throw Failure.noKorean }
        let transcriber = DictationTranscriber(locale: supported, contentHints: [], transcriptionOptions: [],
                                               reportingOptions: [], attributeOptions: [.audioTimeRange])
        let heard = Task {
            var words: [FormSuggestion.SungWord] = []
            for try await result in transcriber.results { words += timed(result.text) }
            return words
        }
        try await analyse(url, with: transcriber)
        return try await heard.value
    }

    /// The model fetched if it is not on the device yet, then the file
    /// read through it to the end — converted to the format it takes,
    /// since a recording's 48 kHz float is not one DictationTranscriber
    /// reads.
    private static func analyse(_ url: URL, with module: any SpeechModule) async throws {
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await install.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        let file = try AVAudioFile(forReading: url)
        // Dictation's own 16 kHz mono 16-bit where the analyser names no
        // format (the simulator).
        let wanted = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
            ?? AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)
        guard let format = wanted, format != file.processingFormat else {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return
        }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { throw Failure.noKorean }
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: input)
        let chunk: AVAudioFrameCount = 1 << 15
        let ratio = format.sampleRate / file.processingFormat.sampleRate
        while file.framePosition < file.length {
            guard let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { break }
            try file.read(into: source, frameCount: chunk)
            guard source.frameLength > 0,
                  let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(source.frameLength) * ratio) + 16)
            else { break }
            var given = false
            var failure: NSError?
            converter.convert(to: out, error: &failure) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return source
            }
            if let failure { throw failure }
            feed.yield(AnalyzerInput(buffer: out))
        }
        feed.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
    }

    /// Each run of the text that carries its time, as a word sung then.
    private static func timed(_ text: AttributedString) -> [FormSuggestion.SungWord] {
        text.runs.compactMap { run in
            guard let time = run.audioTimeRange else { return nil }
            let start = time.start.seconds, end = time.end.seconds
            let words = String(text[run.range].characters).trimmingCharacters(in: .whitespaces)
            guard start.isFinite, end.isFinite, end >= start, !words.isEmpty else { return nil }
            return .init(text: words, range: start...end)
        }
    }
}
