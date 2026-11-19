//
//  SongSettleSheet.swift
//  SolaPraise
//
//  「주제·빠르기 정하기」: the 곡 목록's songs one under another, each with
//  its 빠르기 to tap and its themes — the ones the leader said, solid, and
//  the ones the app read from titles and lyrics, dashed, to take or leave.
//  Nothing is written until 「N곡 저장」, and then in one write.
//
//  WHY: 빠르기 is what the 흐름 and 「빠른 G」 need most, and nothing in the
//  app filled it; a theme could be confirmed only one song at a time, in
//  an edit sheet opened for each. A leader settles thirty songs in the
//  time that took for three.
//
//  One layout on both devices: a list, phone-width in an iPad sheet too.
//

import SwiftUI

struct SongSettleSheet: View {
    @ObservedObject var library: SongLibraryStore
    @ObservedObject private var index = SongIndexStore.shared
    @Environment(\.dismiss) private var dismiss

    enum Filter: String, CaseIterable, Identifiable {
        case open = "정할 곡", all = "전체"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .open
    /// Edited songs by row, until saved.
    @State private var edits: [Int: SongLibrary.Song] = [:]
    /// The rows shown, fixed while editing: a song whose 빠르기 was just
    /// set does not leave 「정할 곡」 under the finger.
    @State private var shown: [Int] = []
    @State private var confirmClose = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("보기", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(index.built.entries.isEmpty
                         ? "점선 주제(앱이 읽은 제안)는 찬양 탭에서 곡을 모은 뒤 보입니다. 빠르기와 주제는 지금도 정할 수 있습니다."
                         : "점선은 앱이 제목과 가사에서 읽은 제안입니다. 눌러서 받으면 실선이 되고, 저장하면 곡 목록의 태그가 됩니다.")
                }
                if let failure = library.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
                let songs = shown.compactMap { row in library.songs.first { $0.row == row } }
                if songs.isEmpty {
                    Text(filter == .open ? "모든 곡에 빠르기가 있고, 받지 않은 제안이 없습니다." : "곡 목록이 비어 있습니다.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(songs) { song in
                    SettleRow(song: current(song), entry: index.built.entry(titled: song.title),
                              isEdited: edits[song.row] != nil) { edit(song, $0) }
                }
            }
            .navigationTitle("주제·빠르기 정하기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { if edits.isEmpty { dismiss() } else { confirmClose = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(library.isWriting ? "저장 중…" : "\(edits.count)곡 저장") { Task { await save() } }
                        .disabled(edits.isEmpty || library.isWriting)
                }
            }
            .confirmationDialog("저장하지 않은 \(edits.count)곡이 있습니다", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("저장하지 않고 닫기", role: .destructive) { dismiss() }
            }
            .interactiveDismissDisabled(!edits.isEmpty)
            .onAppear { reshow() }
            .onChange(of: filter) { _, _ in reshow() }
            // The index may finish after the sheet opened: its suggestions
            // bring more songs in, and none already shown goes.
            .onChange(of: index.isBuilding) { _, building in if !building { reshow(keeping: true) } }
        }
    }

    private func current(_ song: SongLibrary.Song) -> SongLibrary.Song { edits[song.row] ?? song }

    private func edit(_ original: SongLibrary.Song, _ edited: SongLibrary.Song) {
        edits[original.row] = edited == original ? nil : edited
    }

    /// 「정할 곡」: no 빠르기 yet, or a theme suggested and not yet taken —
    /// the team's most sung first, as a leader would go through them.
    private func reshow(keeping: Bool = false) {
        let built = index.built
        let now = Date()
        let kept = keeping ? Set(shown) : []
        shown = library.songs
            .filter { song in
                guard filter == .open, !kept.contains(song.row), edits[song.row] == nil else { return true }
                if song.pace == nil { return true }
                return !(built.entry(titled: song.title)?.suggestedThemes.isEmpty ?? true)
            }
            .sorted { a, b in
                let x = built.entry(titled: a.title)?.timesSung(before: now) ?? 0
                let y = built.entry(titled: b.title)?.timesSung(before: now) ?? 0
                if x != y { return x > y }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
            .map(\.row)
    }

    private func save() async {
        let changes = edits.values.compactMap { edited -> (edited: SongLibrary.Song, original: SongLibrary.Song)? in
            guard let original = library.songs.first(where: { $0.row == edited.row }) else { return nil }
            return (edited, original)
        }
        guard let done = await library.settle(changes) else { return }
        Toast.shared.show(done)
        edits = [:]
    }
}

/// One song: its 빠르기 to tap, its themes to take, drop or add.
private struct SettleRow: View {
    let song: SongLibrary.Song
    let entry: SongIndex.Entry?
    let isEdited: Bool
    let onChange: (SongLibrary.Song) -> Void

    private var confirmed: [String] { song.tags.compactMap { SongThemes.theme(forTag: $0)?.name } }
    private var suggested: [String] { (entry?.suggestedThemes ?? []).filter { !confirmed.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if isEdited {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        .accessibilityLabel("바뀜")
                }
                Text(song.title).font(.body.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(song.songKey?.name ?? entry?.keyFact.map { "\($0.source.label) \($0.key.name)" } ?? "")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(song.songKey != nil ? Color.accentColor : .secondary)
            }
            HStack(spacing: 6) {
                ForEach(Tempo.allCases) { pace in
                    let on = song.pace == pace
                    Button {
                        var next = song
                        next.tempo = on ? "" : pace.rawValue
                        onChange(next)
                    } label: {
                        Text(pace.rawValue)
                            .font(.dense(.caption).weight(.medium))
                            .foregroundStyle(on ? Color.white : pace.tint)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(on ? pace.tint : pace.tint.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                if !song.tempo.isEmpty, song.pace == nil {
                    Text(song.tempo).font(.caption).foregroundStyle(.orange)
                }
            }
            ChipFlow(spacing: 6) {
                ForEach(confirmed, id: \.self) { name in
                    Button {
                        var next = song
                        next.tags = SongThemes.tags(song.tags, removing: name)
                        onChange(next)
                    } label: {
                        HStack(spacing: 3) {
                            Text(name)
                            Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
                        }
                        .font(.dense(.caption).weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(Color.accentColor))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(name) 빼기")
                }
                ForEach(suggested, id: \.self) { name in
                    Button { take(name) } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus").font(.system(size: 7, weight: .bold))
                            Text(name)
                        }
                        .font(.dense(.caption).weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.6),
                                                        style: StrokeStyle(lineWidth: 0.8, dash: [3])))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("제안 \(name) 받기")
                }
                Menu {
                    ForEach(SongThemes.all.map(\.name).filter { !confirmed.contains($0) }, id: \.self) { name in
                        Button(name) { take(name) }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.dense(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
                .accessibilityLabel("주제 더하기")
            }
        }
        .padding(.vertical, 4)
    }

    private func take(_ name: String) {
        var next = song
        next.tags = SongThemes.tags(song.tags, adding: name)
        onChange(next)
    }
}
