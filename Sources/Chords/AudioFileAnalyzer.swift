//
//  AudioFileAnalyzer.swift
//  SolaPraise
//
//  Chord detection from an audio file you own — a church service recording,
//  a practice take, a track you bought.
//
//  WHY THIS EXISTS: there is no legitimate way to analyse YouTube audio on
//  iOS. §III.I.7 forbids separating audio from YouTube content, iOS has no
//  system-audio capture, and the microphone path is hopeless when the source
//  is the phone's own speaker — a tiny driver with almost no bass response
//  feeding a mic inches away, and bass is exactly what chord detection needs.
//
//  A file sidesteps all of it: full bandwidth, no echo, no rights question,
//  and it analyses far faster than real time because nothing has to be played.
//

import Foundation
import AVFoundation
import SwiftData

@MainActor
final class AudioFileAnalyzer: ObservableObject {

    @Published private(set) var isAnalyzing = false
    @Published private(set) var progress: Double = 0
    /// What it is doing right now. Without this a long decode is
    /// indistinguishable from a hang.
    @Published private(set) var stage: String = ""
    @Published private(set) var fileName: String?
    @Published private(set) var detectedKey: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var finished: SavedSong?

    /// Held here rather than by a view.
    ///
    /// A `.task` or a view-owned Task is cancelled the moment its view goes
    /// away, so switching tabs mid-analysis killed the job. The analyser owns
    /// its own work and lives at app level, which is what lets you go and
    /// listen to something while a file is being analysed.
    private var job: Task<Void, Never>?

    var isBusy: Bool { isAnalyzing }

    func cancel() {
        job?.cancel()
        job = nil
        isAnalyzing = false
        stage = ""
    }

    /// Starts an analysis that outlives the screen that asked for it.
    func start(url: URL, title: String, context: ModelContext) {
        guard !isAnalyzing else { return }
        job?.cancel()

        isAnalyzing = true
        progress = 0
        stage = "파일 여는 중…"
        fileName = title
        errorMessage = nil
        detectedKey = nil
        finished = nil

        job = Task { [weak self] in
            guard let self else { return }
            let outcome = await Self.run(url: url, title: title) { progress, stage in
                Task { @MainActor [weak self] in
                    self?.progress = progress
                    self?.stage = stage
                }
            }

            guard !Task.isCancelled else {
                await MainActor.run { self.isAnalyzing = false; self.stage = "" }
                return
            }

            await MainActor.run {
                self.isAnalyzing = false
                self.stage = ""
                self.progress = 1
                switch outcome {
                case .failure(let message):
                    self.errorMessage = message
                case .success(let analysis):
                    let session = analysis.session
                    self.detectedKey = session.detectedKey
                    let song = SavedSong(
                        session: session,
                        sections: SongStructure.detect(chords: session.chords)
                    )
                    context.insert(song)
                    try? context.save()
                    self.finished = song
                }
            }
        }
    }

    /// The DSP, off the main actor (ChordFileAnalysis).
    ///
    /// This used to run inside a @MainActor method, so every FFT executed on
    /// the main thread and the interface froze until it was done. The
    /// `await Task.yield()` that was supposed to relieve it fired on
    /// `collected.count % 8 == 0` — a counter that only advances when a chord
    /// CHANGES — so a quiet or steady passage left it stuck on one value and
    /// yielding stopped entirely. Nothing about that could be fixed from the
    /// main thread; it had to leave.
    nonisolated private static func run(
        url: URL,
        title: String,
        report: @escaping @Sendable (Double, String) -> Void
    ) async -> ChordFileAnalysis.Outcome {
        await Task.detached(priority: .userInitiated) { () -> ChordFileAnalysis.Outcome in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var given = ChordFileAnalysis.Given()
            #if canImport(MusicUnderstanding)
            // Apple's beats, bars and key where the system has them; the
            // app's own tracker otherwise, or if it fails.
            if #available(iOS 27.0, *) {
                report(0, "박자 · 키 분석 중…")
                if let apple = try? await AppleMusicAnalysis.given(for: url) { given = apple }
            }
            #endif
            return ChordFileAnalysis.run(url: url, title: title, given: given,
                                         isCancelled: { Task.isCancelled },
                                         report: report)
        }.value
    }
}
