//
//  FormFromRecordingRow.swift
//  SolaPraise
//
//  「녹음에서 진행 제안」 in 곡 정보: pick a recording — one made in the
//  app, or a file — and the 진행 it follows through the chart is shown,
//  each part with its time and a tap to hear it. 「이 진행 쓰기」 puts it in
//  the 진행 field; nothing reaches the sheet until 저장.
//
//  Analysing a recording's sections runs only from this button, never by
//  itself (user, 2026-11-03).
//

import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct FormFromRecordingRow: View {
    /// The song's chart followed through the recording (RecordingForm).
    let suggest: (URL, @escaping @Sendable (Double, String) -> Void) async -> RecordingForm.Outcome
    let onUse: (SongForm) -> Void

    @State private var picking = false
    @State private var working = false
    @State private var stage = ""
    @State private var result: (suggestion: FormSuggestion.Suggestion, heardWords: Bool, url: URL)?
    @State private var failure: String?
    @State private var player: AVAudioPlayer?
    @State private var playing: Int?
    @State private var stopAt: Task<Void, Never>?
    #if DEBUG
    /// -uiTestFormRecording runs once, not each time the row is redrawn.
    nonisolated(unsafe) private static var debugRan = false
    #endif

    var body: some View {
        Group {
            if working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(stage.isEmpty ? "녹음 분석 중…" : stage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let result {
                suggestionView(result)
            } else {
                Menu {
                    let recordings = Recordings.all().prefix(8)
                    if !recordings.isEmpty {
                        Section("앱에서 녹음한 것") {
                            ForEach(Array(recordings)) { item in
                                Button("\(item.title) · \(item.durationLabel)") { run(item.url) }
                            }
                        }
                    }
                    Button("파일에서 고르기…", systemImage: "folder") { picking = true }
                } label: {
                    Label("녹음에서 진행 제안", systemImage: "waveform.badge.magnifyingglass")
                }
                if let failure {
                    Text(failure)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { picked in
            guard case .success(let url) = picked else { return }
            // A copy of our own: the file is played and read again after
            // the picker's permission to it has lapsed.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: copy)
            do {
                try FileManager.default.copyItem(at: url, to: copy)
                run(copy)
            } catch {
                failure = "파일을 열지 못했습니다."
            }
        }
        .onDisappear { stop() }
        #if DEBUG
        .task {
            if let path = DebugHarness.formRecordingPath, !Self.debugRan {
                Self.debugRan = true
                run(URL(fileURLWithPath: path))
            }
        }
        #endif
    }

    private func suggestionView(_ result: (suggestion: FormSuggestion.Suggestion, heardWords: Bool, url: URL)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("녹음에서 들은 진행")
                .font(.footnote.weight(.semibold))
            ChipFlow(spacing: 6, lineSpacing: 6) {
                ForEach(Array(result.suggestion.parts.enumerated()), id: \.offset) { index, part in
                    Button { listen(index, part.range, in: result.url) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: playing == index ? "speaker.wave.2.fill" : "play.fill")
                                .font(.caption2)
                            Text(part.name).font(.body.monospaced().weight(.semibold))
                            Text(ChordFileAnalysis.clock(part.range.lowerBound))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().strokeBorder(Color.accentColor.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(SongForm.name(of: part.name)), \(ChordFileAnalysis.clock(part.range.lowerBound))부터 듣기")
                }
            }
            Text(result.heardWords
                 ? "가사와 코드로 악보를 따라간 결과입니다. 칸을 누르면 그 부분이 들립니다."
                 : "가사를 듣지 못해 코드로만 따라갔습니다 — 고칠 곳이 더 있을 수 있습니다. 칸을 누르면 그 부분이 들립니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("이 진행 쓰기") {
                    onUse(result.suggestion.form)
                    stop()
                    self.result = nil
                }
                .buttonStyle(.borderedProminent)
                Button("닫기") {
                    stop()
                    self.result = nil
                }
                .buttonStyle(.bordered)
            }
            .font(.callout)
        }
    }

    private func run(_ url: URL) {
        failure = nil
        working = true
        stage = ""
        Task {
            let outcome = await suggest(url) { _, stage in
                Task { @MainActor in self.stage = stage }
            }
            working = false
            switch outcome {
            case .suggestion(let suggestion, let heardWords): result = (suggestion, heardWords, url)
            case .failure(let message): failure = message
            }
        }
    }

    /// The part played from its start to its end; a second tap stops it.
    private func listen(_ index: Int, _ range: ClosedRange<TimeInterval>, in url: URL) {
        if playing == index { stop(); return }
        stop()
        if player?.url != url { player = try? AVAudioPlayer(contentsOf: url) }
        guard let player else { return }
        player.currentTime = range.lowerBound
        player.play()
        playing = index
        stopAt = Task {
            try? await Task.sleep(for: .seconds(range.upperBound - range.lowerBound))
            guard !Task.isCancelled else { return }
            stop()
        }
    }

    private func stop() {
        stopAt?.cancel()
        player?.pause()
        playing = nil
    }
}
