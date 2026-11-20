//
//  SongNoteSheet.swift
//  SolaPraise
//
//  One song's 원키, 빠르기 and 태그, as a signed-up member says them —
//  saved to the team's 곡 정보 (SongNoteStore, the sheet's hidden 곡정보
//  tab) on 「저장」. The keys already known of the
//  song, and where each came from, are shown to choose from.
//
//  One layout on both devices: a form, phone-width in an iPad sheet.
//

import SwiftUI

extension SongNote: Identifiable {
    var id: String { SongIndex.identity(title) }
}

struct SongNoteSheet: View {
    let original: SongNote
    /// Keys said of it elsewhere — a chart's, the catalog's, a video's.
    let known: [(key: SongKey, source: SongIndex.KeySource)]

    @ObservedObject private var store = SongNoteStore.shared
    @State private var note: SongNote
    @State private var tags: String
    @Environment(\.dismiss) private var dismiss

    /// `proposing`: themes the app read for the song, set in the tag field
    /// beside the ones it has — confirmed by 저장, dropped by deleting them.
    init(note: SongNote, proposing: [String] = [], known: [(key: SongKey, source: SongIndex.KeySource)] = []) {
        original = note
        self.known = known
        _note = State(initialValue: note)
        let proposed = proposing.filter { name in !note.tags.contains { SongThemes.theme(forTag: $0)?.name == name || $0 == name } }
        _tags = State(initialValue: (note.tags + proposed).joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("원키", selection: $note.key) {
                        Text("모름").tag("")
                        if !note.key.isEmpty, !SongKey.all.map(\.name).contains(note.key) {
                            Text(note.key).tag(note.key)
                        }
                        ForEach(SongKey.all, id: \.self) { Text($0.name).tag($0.name) }
                    }
                    Picker("빠르기", selection: $note.tempo) {
                        Text("—").tag("")
                        ForEach(Tempo.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    TextField("태그 (쉼표로)", text: $tags)
                } footer: {
                    if !known.isEmpty {
                        Text("알려진 키: " + known.map { "\($0.source.label) \($0.key.name)" }.joined(separator: " · "))
                    }
                }
                Section {
                    Text("저장하면 팀 곡 정보가 되어, 예배를 신청한 팀원 모두의 앱에 보이고 찬양 카탈로그에도 들어갑니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(original.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        var edited = note
                        edited.tags = SongNote.tags(tags)
                        dismiss()
                        Task {
                            if let failure = await store.save(edited) {
                                Toast.shared.show("이 기기에만 남겼습니다 — \(failure)",
                                                  symbol: "exclamationmark.triangle.fill", tint: .orange)
                            } else {
                                Toast.shared.show("팀 곡 정보에 저장했습니다")
                            }
                        }
                    }
                }
            }
        }
    }
}
