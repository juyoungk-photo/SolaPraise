//
//  SongSettleSheet.swift
//  SolaPraise
//
//  「주제·빠르기 정하기」: the songs one under another — the team's most
//  sung first — each with its 빠르기 to tap and its themes: the ones the
//  leader said, solid, and the ones the app read from titles and lyrics,
//  dashed, to take or leave. Nothing is kept until 「N곡 저장」, and then
//  all at once, to the team's 곡 정보 (SongNoteStore).
//
//  WHY: 빠르기 is what the 흐름 and 「빠른 G」 need most, and nothing but
//  the leader can say it; a theme could be confirmed only one song at a
//  time, from each song's 별자리. A leader settles thirty songs in the
//  time that took for three.
//
//  One layout on both devices: a list, phone-width in an iPad sheet too.
//

import SwiftUI

struct SongSettleSheet: View {
    @ObservedObject private var index = SongIndexStore.shared
    @ObservedObject private var notes = SongNoteStore.shared
    @Environment(\.dismiss) private var dismiss

    enum Filter: String, CaseIterable, Identifiable {
        case open = "정할 곡", all = "전체"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .open
    /// Edited notes by song, until saved.
    @State private var edits: [String: SongNote] = [:]
    /// The songs shown, fixed while editing: a song whose 빠르기 was just
    /// set does not leave 「정할 곡」 under the finger.
    @State private var shown: [String] = []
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
                    Text("점선은 앱이 제목과 가사에서 읽은 제안입니다. 눌러서 받으면 실선이 됩니다. 저장하면 팀 곡 정보가 되어 모두의 앱에 보입니다.")
                }
                let entries = shown.compactMap { index.built.entry($0) }
                if entries.isEmpty {
                    Text(index.isBuilding ? "곡을 모으는 중…"
                         : filter == .open ? "모든 곡에 빠르기가 있고, 받지 않은 제안이 없습니다." : "아직 모은 곡이 없습니다.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    SettleRow(song: current(entry), entry: entry, isEdited: edits[entry.id] != nil) { edit(entry, $0) }
                }
            }
            .navigationTitle("주제·빠르기 정하기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { if edits.isEmpty { dismiss() } else { confirmClose = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("\(edits.count)곡 저장") { save() }
                        .disabled(edits.isEmpty)
                }
            }
            .confirmationDialog("저장하지 않은 \(edits.count)곡이 있습니다", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("저장하지 않고 닫기", role: .destructive) { dismiss() }
            }
            .interactiveDismissDisabled(!edits.isEmpty)
            .onAppear { reshow() }
            .onChange(of: filter) { _, _ in reshow() }
            // The index may finish after the sheet opened: its songs come
            // in, and none already shown goes.
            .onChange(of: index.isBuilding) { _, building in if !building { reshow(keeping: true) } }
        }
    }

    /// What the leader has said of it, with this sitting's changes.
    private func current(_ entry: SongIndex.Entry) -> SongNote {
        edits[entry.id] ?? notes.note(for: entry.title) ?? SongNote(title: entry.title)
    }

    private func edit(_ entry: SongIndex.Entry, _ edited: SongNote) {
        let saved = notes.note(for: entry.title) ?? SongNote(title: entry.title)
        edits[entry.id] = edited == saved ? nil : edited
    }

    /// 「정할 곡」: songs the team sang or the leader noted, with no 빠르기
    /// yet or a theme suggested and not taken; 「전체」: every one of them —
    /// the most sung first, as a leader would go through them. With no
    /// 순서 read yet (signed out, a new team), every song the tab has.
    private func reshow(keeping: Bool = false) {
        let now = Date()
        let kept = keeping ? Set(shown) : []
        let all = index.built.entries
        // By the 순서, not by the notes: a first note saved must not narrow
        // the list to itself.
        let hasHistory = all.contains { $0.isTeamSong }
        shown = (hasHistory ? all.filter { $0.isTeamSong || $0.isNoted } : all)
            .filter { entry in
                guard filter == .open, !kept.contains(entry.id), edits[entry.id] == nil else { return true }
                return entry.tempo == nil || !entry.suggestedThemes.isEmpty
            }
            .sorted { a, b in
                let x = a.timesSung(before: now), y = b.timesSung(before: now)
                if x != y { return x > y }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
            .map(\.id)
    }

    private func save() {
        let changed = Array(edits.values)
        edits = [:]
        Task {
            if let failure = await notes.save(changed) {
                Toast.shared.show("이 기기에만 남겼습니다 — \(failure)", symbol: "exclamationmark.triangle.fill", tint: .orange)
            } else {
                Toast.shared.show("\(changed.count)곡을 팀 곡 정보에 저장했습니다")
            }
        }
    }
}

/// One song: its 빠르기 to tap, its themes to take, drop or add.
private struct SettleRow: View {
    let song: SongNote
    let entry: SongIndex.Entry
    let isEdited: Bool
    let onChange: (SongNote) -> Void

    private var confirmed: [String] { song.tags.compactMap { SongThemes.theme(forTag: $0)?.name } }
    private var suggested: [String] { entry.suggestedThemes.filter { !confirmed.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if isEdited {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        .accessibilityLabel("바뀜")
                }
                Text(song.title).font(.body.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(song.songKey?.name ?? entry.keyFact.map { "\($0.source.label) \($0.key.name)" } ?? "")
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
