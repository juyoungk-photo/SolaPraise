//
//  SongInfoSheet.swift
//  SolaPraise
//
//  곡 정보: one song of a 순서 — its chart and recording a tap away, and
//  what the team says about it: the title, the key it is played in,
//  whether it is the 헌금송 (with who prays) or the 헌신찬양, and its 진행
//  — the order its parts are played this week (SongForm).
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
    /// 「녹음에서 진행 제안」: a recording followed through the song's chart.
    var onSuggestForm: ((URL, @escaping @Sendable (Double, String) -> Void) async -> RecordingForm.Outcome)?
    let onSave: (_ title: String, _ key: String, _ role: SongRole, _ form: SongForm?) async -> String?
    let onCancel: () -> Void

    enum Choice: String, CaseIterable, Identifiable {
        case plain = "보통", offering = "헌금 찬양", dedication = "헌신 찬양"
        var id: String { rawValue }
    }

    @State private var title = ""
    @State private var key = ""
    @State private var choice: Choice = .plain
    @State private var prayer = ""
    /// The 진행 as typed or tapped together; read through SongForm.parse.
    @State private var formText = ""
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

    private var original: (title: String, key: String, role: SongRole, form: SongForm?) {
        (item.title, item.key ?? "", SongRole.of(notes: item.notes, orderLabel: item.orderLabel), item.form)
    }

    private var form: SongForm? { SongForm.parse(formText) }

    private var changed: Bool {
        title != original.title || key != original.key || role != original.role || form != original.form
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

                // Nothing to show to someone who cannot edit and no 진행 yet.
                if canEdit || form != nil { formSection }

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
                                    failure = await onSave(title, key, role, form)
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

    /// 진행: the parts as played, tapped together from the palette or
    /// typed — 「1절 후렴 2절」 reads as well as 「V1 C V2」. A part in the
    /// line is taken out with a tap.
    private var formSection: some View {
        Section {
            if let parts = form?.parts {
                ChipFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        Button {
                            var left = parts
                            left.remove(at: index)
                            formText = SongForm(parts: left).text
                        } label: {
                            Text(part)
                                .font(.body.monospaced().weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(SongForm.name(of: part)) 빼기")
                    }
                }
                .disabled(!canEdit)
            }
            if canEdit {
                ChipFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(SongForm.palette, id: \.self) { part in
                        Button("+ \(part)") {
                            formText = SongForm(parts: (form?.parts ?? []) + [part]).text
                        }
                        .font(.callout.monospaced())
                        .buttonStyle(.bordered)
                        .accessibilityLabel("\(SongForm.name(of: part)) 넣기")
                    }
                }
                TextField("예: I V1 C V2 C B C C O", text: $formText)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                if let onSuggestForm {
                    FormFromRecordingRow(suggest: onSuggestForm) { formText = $0.text }
                }
            }
        } header: {
            Text("진행")
        } footer: {
            if canEdit {
                Text("팀 시트 메모에 「진행: V1 C V2 C B C」로 적히고, 악보 위와 콘티 PDF에 나옵니다. 넣은 칸을 누르면 빠집니다.\nI 전주 · V 절 · PC 프리코러스 · C 후렴 · B 브릿지 · IT 간주 · T 태그 · O 후주")
            } else {
                Text("I 전주 · V 절 · PC 프리코러스 · C 후렴 · B 브릿지 · IT 간주 · T 태그 · O 후주")
            }
        }
    }

    private func fill() {
        title = original.title
        key = original.key
        formText = original.form?.text ?? ""
        switch original.role {
        case .plain: choice = .plain
        case .offering(let name): choice = .offering; prayer = name ?? ""
        case .dedication: choice = .dedication
        }
    }
}
