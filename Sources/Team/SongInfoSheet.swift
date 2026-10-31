//
//  SongInfoSheet.swift
//  SolaPraise
//
//  곡 정보: one song of a 순서 — its chart and recording a tap away, and
//  what the team says about it: the title, the key it is played in, and
//  whether it is the 헌금송 (with who prays) or the 헌신찬양.
//
//  Opened from the song's title in the 순서 and from its line in 순서 추가
//  및 조정 — the same screen from both, so a title that came in as the
//  video's, or a song that should be the 헌금송, is corrected where it is
//  seen. Without the right to edit, the same screen only shows.
//

import SwiftUI

struct SongInfoSheet: View {
    let item: PlanItem
    /// Who the church sheet says prays the offering this Sunday: what the
    /// field starts with when the song is made the 헌금송.
    var churchPrayer: String?
    /// Edits are written; false shows the song only.
    var canEdit: Bool
    /// Not signed in: the way to edit is to sign in first.
    var onSignIn: (() -> Void)?
    var onOpenChart: (() -> Void)?
    var onPlay: (() -> Void)?
    let onSave: (_ title: String, _ key: String, _ role: SongRole) async -> String?
    let onCancel: () -> Void

    enum Choice: String, CaseIterable, Identifiable {
        case plain = "보통", offering = "헌금 찬양", dedication = "헌신 찬양"
        var id: String { rawValue }
    }

    @State private var title = ""
    @State private var key = ""
    @State private var choice: Choice = .plain
    @State private var prayer = ""
    @State private var working = false
    @State private var failure: String?

    private var role: SongRole {
        switch choice {
        case .plain: return .plain
        case .offering:
            let name = prayer.trimmingCharacters(in: .whitespaces)
            return .offering(prayer: name.isEmpty ? nil : name)
        case .dedication: return .dedication
        }
    }

    private var original: (title: String, key: String, role: SongRole) {
        (item.title, item.key ?? "", SongRole.of(notes: item.notes, orderLabel: item.orderLabel))
    }

    private var changed: Bool {
        title != original.title || key != original.key || role != original.role
    }

    var body: some View {
        NavigationStack {
            Form {
                if onOpenChart != nil || onPlay != nil {
                    Section {
                        HStack(spacing: 12) {
                            if let onOpenChart {
                                Button { onOpenChart() } label: {
                                    Label("악보 열기", systemImage: "music.note.list").frame(maxWidth: .infinity)
                                }
                            }
                            if let onPlay {
                                Button { onPlay() } label: {
                                    Label("듣기", systemImage: "play.fill").frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }

                Section {
                    Picker("이 곡은", selection: $choice) {
                        ForEach(Choice.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!canEdit)
                    if choice == .offering {
                        TextField("헌금기도자 (예: 홍길동 형제님)", text: $prayer)
                            .textInputAutocapitalization(.never)
                            .disabled(!canEdit)
                    }
                } header: {
                    Text("이 곡은")
                } footer: {
                    switch choice {
                    case .offering: Text("팀 시트의 이 곡 메모에 「헌금송 · 헌금기도: 이름」으로 적힙니다. 악보와 콘티 PDF에 함께 나옵니다.")
                    case .dedication: Text("설교 뒤 응답으로 부르는 찬양입니다. 메모에 「헌신찬양」으로 적힙니다.")
                    case .plain: EmptyView()
                    }
                }

                Section {
                    TextField("곡 제목", text: $title, axis: .vertical)
                        .disabled(!canEdit)
                } header: {
                    Text("제목")
                } footer: {
                    Text("같은 영상이 다음에 들어올 때도 이 제목으로 들어갑니다.")
                }
                let others = PlanSongTitle.candidates(item.title).filter { $0 != title }
                if canEdit, !others.isEmpty {
                    Section("다른 읽기") {
                        ForEach(others, id: \.self) { candidate in
                            Button(candidate) { title = candidate }
                        }
                    }
                }
                Section("키") {
                    TextField("예: G", text: $key)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .disabled(!canEdit)
                }

                if !canEdit {
                    Section {
                        if let onSignIn {
                            Button("고치려면 로그인", action: onSignIn)
                        } else {
                            Text("이 시트에 편집 권한이 없어 보기만 합니다.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if let failure {
                    Section { Text(failure).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .disabled(working)
            .navigationTitle(PlanSongTitle.split(item.title).title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(canEdit ? "취소" : "닫기", action: onCancel) }
                if canEdit {
                    ToolbarItem(placement: .confirmationAction) {
                        if working { ProgressView() } else {
                            Button("저장") {
                                working = true
                                Task {
                                    failure = await onSave(title, key, role)
                                    working = false
                                }
                            }
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || !changed)
                        }
                    }
                }
            }
            .onAppear(perform: fill)
            .onChange(of: choice) { _, now in
                if now == .offering, prayer.isEmpty, let churchPrayer { prayer = churchPrayer }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func fill() {
        title = original.title
        key = original.key
        switch original.role {
        case .plain: choice = .plain
        case .offering(let name): choice = .offering; prayer = name ?? ""
        case .dedication: choice = .dedication
        }
    }
}
