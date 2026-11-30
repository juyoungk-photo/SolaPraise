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
//  The 진행 is set from the 악보 (`editsForm`), where the song is read —
//  with 「녹음에서 진행 제안」 there, beside the chart it follows. From the
//  순서 it is shown as set, with the way to the 악보 (user, 2026-11-14:
//  "여기서 정하기 힘들고, viewer에서 정하면 그걸 여기 보여주면").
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
    /// The 진행 is edited here — opened from the 악보. From the 순서 it
    /// only shows, with 「악보에서 진행 정하기」.
    var editsForm = false
    /// 「녹음에서 진행 제안」: a recording followed through the song's chart.
    var onSuggestForm: ((URL, @escaping @Sendable (Double, String) -> Void) async -> RecordingForm.Outcome)?
    /// - span: the part of its video the song is — nil when it has no
    ///   video, or the span was not touched.
    let onSave: (_ title: String, _ key: String, _ role: SongRole, _ form: SongForm?,
                 _ span: (start: Int?, end: Int?)?) async -> String?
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
    /// The part whose note is being written, and the note as typed.
    @State private var noting: Int?
    @State private var noteDraft = ""
    @State private var working = false
    @State private var failure: String?
    /// 재생 구간, as typed: 「4:58」. Empty is the start, and the end.
    @State private var startText = ""
    @State private var endText = ""

    /// What is typed as a span; nil while it cannot be read — a slip in
    /// a field, or an end that is not after the start.
    private var typedSpan: (start: Int?, end: Int?)? {
        let start = YouTubeID.typedClock(startText), end = YouTubeID.typedClock(endText)
        if start == nil, !startText.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        if end == nil, !endText.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        if let end, end <= (start ?? 0) { return nil }
        return (start.flatMap { $0 > 0 ? $0 : nil }, end)
    }

    private var spanChanged: Bool {
        guard item.videoId != nil, let typedSpan else { return false }
        return typedSpan.start != item.startSeconds || typedSpan.end != item.endSeconds
    }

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
            || spanChanged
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
                // Other ways to read the title the song came in with — a
                // video's 「곡 | 팀 | 앨범」 split differently. Said as what
                // they are: 「다른 읽기」 left a reader guessing.
                let others = PlanSongTitle.candidates(item.title).filter { $0 != title }
                if canEdit, !others.isEmpty {
                    Section {
                        ForEach(others, id: \.self) { candidate in
                            Button(candidate) { title = candidate }
                        }
                    } header: {
                        Text("제목 후보")
                    } footer: {
                        Text("처음 들어온 영상 제목에서 뽑은 다른 이름입니다. 누르면 위 제목이 바뀝니다.")
                    }
                }
                keySection
                if item.videoId != nil { spanSection }

                if editsForm {
                    // Nothing to show to someone who cannot edit and no 진행 yet.
                    if canEdit || form != nil { formSection }
                } else {
                    formShown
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
                            Button("저장", action: save)
                            // A span that cannot be read is not saved around.
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || !changed
                                      || (item.videoId != nil && typedSpan == nil))
                        }
                    }
                }
            }
            .onAppear(perform: fill)
            #if DEBUG
            // -uiTestSpan 1:00-1:10: the 재생 구간 typed and saved.
            // -uiTestSongTitle 제목: the title typed and saved — with a
            // span or alone.
            .task {
                let (span, typed) = (DebugHarness.songSpan, DebugHarness.songTitle)
                guard span != nil || typed != nil else { return }
                // Only on a sheet that is still up: a sleep ignores being
                // cancelled, and this once saved from a sheet already gone.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if let span {
                    startText = span.start
                    endText = span.end
                }
                if let typed { title = typed }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                print("[Harness] 재생 구간 \(typedSpan.map { "\($0.start ?? 0)…\($0.end.map(String.init) ?? "끝")" } ?? "읽지 못함"), changed \(changed)")
                if changed, typedSpan != nil { save() }
                try? await Task.sleep(for: .seconds(3))
                // What this device now calls each part of the video.
                let kept = SongTitleChoices.read().stored.sorted { $0.key < $1.key }
                print("[Harness] 고른 제목 \(kept.map { "\($0.key)=\($0.value)" }.joined(separator: " | "))")
            }
            #endif
            .onChange(of: choice) { _, now in
                if now == .offering, prayer.isEmpty, let churchPrayer { prayer = churchPrayer }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        working = true
        Task {
            failure = await onSave(title, key, role, form, spanChanged ? typedSpan : nil)
            working = false
        }
    }

    /// 재생 구간: the part of its video the song is — where it begins and,
    /// now and then, where it stops. For a song already in the 순서: one
    /// added from the player comes with the place marked there (「여기
    /// 부터」), and this is where it is put right afterwards, or given to a
    /// song that came in whole (user, 2026-11-28). Kept in the song's
    /// link on the sheet, so nothing here is a column of its own.
    private var spanSection: some View {
        Section {
            LabeledContent("시작") {
                TextField("처음부터", text: $startText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(!canEdit)
            }
            LabeledContent("끝") {
                TextField("영상 끝까지", text: $endText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(!canEdit)
            }
        } header: {
            Text("재생 구간")
        } footer: {
            if typedSpan == nil {
                Text("「4:58」처럼 분:초로 적어 주세요. 끝은 시작보다 뒤여야 합니다.")
                    .foregroundStyle(.orange)
            } else {
                Text("영상의 이 부분만 틉니다 — 「4:58」처럼 분:초로. 비워 두면 처음부터, 영상 끝까지입니다. 플레이어의 「여기부터」로 듣는 자리에서 표시해 콘티에 넣어도 됩니다.")
            }
        }
    }

    /// 키: tapped, not typed — twelve keys, major or minor, and none. A key
    /// written otherwise on the sheet (「G-A」, 「Ab→A」) is kept as it is and
    /// shown above them until one is tapped.
    private var keySection: some View {
        let parsed = Self.keyParts(key)
        return Section {
            if !key.isEmpty, parsed == nil {
                LabeledContent("시트에 적힌 키", value: key)
            }
            ChipFlow(spacing: 6, lineSpacing: 6) {
                ForEach(Self.keyRoots, id: \.self) { root in
                    let symbol = root + (parsed?.minor == true ? "m" : "")
                    let chosen = parsed?.root == root
                    Button { key = symbol } label: {
                        Text(ChordDisplay.signed(symbol))
                            .font(.body.weight(chosen ? .bold : .regular))
                            .frame(minWidth: 34)
                    }
                    .buttonStyle(.bordered)
                    .tint(chosen ? .accentColor : .secondary)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .disabled(!canEdit)
            HStack {
                Picker("장조 · 단조", selection: Binding(
                    get: { parsed?.minor ?? false },
                    set: { minor in if let root = parsed?.root { key = root + (minor ? "m" : "") } })) {
                    Text("장조").tag(false)
                    Text("단조 (m)").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(!canEdit || parsed == nil)
                if canEdit, !key.isEmpty {
                    Button("지우기") { key = "" }.font(.callout)
                }
            }
        } header: {
            Text("키")
        }
    }

    static let keyRoots = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

    /// A key as one of the twelve, sharps and flats folded to how the list
    /// spells them; nil for anything else.
    static func keyParts(_ text: String) -> (root: String, minor: Bool)? {
        var value = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "♭", with: "b").replacingOccurrences(of: "♯", with: "#")
        guard !value.isEmpty else { return nil }
        var minor = false
        if value.hasSuffix("m") { minor = true; value.removeLast() }
        let same = ["C#": "Db", "D#": "Eb", "Gb": "F#", "G#": "Ab", "A#": "Bb"]
        let root = same[value] ?? value
        return keyRoots.contains(root) ? (root, minor) : nil
    }

    /// The 진행 as set from the 악보, read here — or where to set it.
    @ViewBuilder
    private var formShown: some View {
        Section {
            if let parts = form?.parts {
                ChipFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        if part.newRound, index > 0 {
                            Text("|").font(.title3.weight(.light)).foregroundStyle(.secondary)
                        }
                        VStack(spacing: 1) {
                            Text(part.name + (part.times > 1 ? "×\(part.times)" : ""))
                                .font(.body.monospaced().weight(.semibold))
                            if let note = part.note {
                                Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.18)))
                        .accessibilityLabel(part.spoken)
                    }
                }
            } else {
                Text("아직 정하지 않았습니다.").foregroundStyle(.secondary)
            }
            if canEdit, let onOpenChart {
                Button { onOpenChart() } label: {
                    Label(form == nil ? "악보에서 진행 정하기" : "악보에서 진행 고치기", systemImage: "music.note.list")
                }
            }
        } header: {
            Text("진행")
        } footer: {
            Text("진행은 악보를 보며 정합니다 — 악보 화면의 진행 줄이나 메뉴(···)의 「진행 정하기」에서. 녹음에서 진행 제안도 거기 있습니다.")
        }
    }

    /// 진행: the parts as played, tapped together from the palette or
    /// typed — 「1절 후렴 2절」 reads as well as 「V1 C V2」. A part in the
    /// line is tapped for its note (「8마디」, 「도돌이」), how many times it
    /// goes round, a new round from it, or to take it out.
    private var formSection: some View {
        Section {
            if let parts = form?.parts {
                ChipFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        if part.newRound, index > 0 {
                            Text("|").font(.title3.weight(.light)).foregroundStyle(.secondary)
                        }
                        partMenu(part, at: index)
                    }
                }
            }
            if canEdit {
                ChipFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(SongForm.palette, id: \.self) { part in
                        Button("+ \(part)") { editParts { $0.append(SongForm.Part(part)) } }
                            .font(.callout.monospaced())
                            .buttonStyle(.bordered)
                            .accessibilityLabel("\(SongForm.name(of: part)) 넣기")
                    }
                }
                TextField("예: I(8마디) V1 C×2 | V2 C", text: $formText)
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
                Text("팀 시트 메모에 「진행: I(8마디) V1 C×2」로 적히고, 악보 위(연주 모드도)와 콘티 PDF에 나옵니다. 넣은 칸을 누르면 메모·반복·빼기. 직접 쓸 때는 괄호 안이 메모, 「|」가 다시 처음부터입니다.\nI 전주 · V 절 · PC 프리코러스 · C 후렴 · B 브릿지 · IT 간주 · T 태그 · O 후주")
            } else {
                Text("I 전주 · V 절 · PC 프리코러스 · C 후렴 · B 브릿지 · IT 간주 · T 태그 · O 후주")
            }
        }
        .alert("메모", isPresented: Binding(get: { noting != nil }, set: { if !$0 { noting = nil } })) {
            TextField("예: 8마디, 도돌이, key 그대로", text: $noteDraft)
            Button("확인") {
                if let index = noting { editParts { $0[index].note = SongForm.cleanNote(noteDraft) } }
                noting = nil
            }
            Button("취소", role: .cancel) { noting = nil }
        } message: {
            Text(noting.flatMap { form?.parts.indices.contains($0) == true ? form?.parts[$0].spoken : nil } ?? "")
        }
    }

    /// A part in the line: its letter, ×N, its note under it — tapped, what
    /// can be done to it.
    private func partMenu(_ part: SongForm.Part, at index: Int) -> some View {
        Menu {
            Button("메모…", systemImage: "text.bubble") {
                noteDraft = part.note ?? ""
                noting = index
            }
            Picker("반복", selection: Binding(get: { part.times }, set: { times in editParts { $0[index].times = times } })) {
                Text("한 번").tag(1)
                ForEach(2...4, id: \.self) { Text("×\($0)").tag($0) }
            }
            if index > 0 {
                Toggle("여기서 다시 처음부터 ( | )", isOn: Binding(get: { part.newRound },
                                                           set: { on in editParts { $0[index].newRound = on } }))
            }
            Button("빼기", systemImage: "minus.circle", role: .destructive) { editParts { $0.remove(at: index) } }
        } label: {
            VStack(spacing: 1) {
                Text(part.name + (part.times > 1 ? "×\(part.times)" : ""))
                    .font(.body.monospaced().weight(.semibold))
                if let note = part.note {
                    Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.18)))
        }
        .buttonStyle(.plain)
        .disabled(!canEdit)
        .accessibilityLabel(part.spoken)
    }

    /// The 진행 changed part by part, written back as its text.
    private func editParts(_ change: (inout [SongForm.Part]) -> Void) {
        var parts = form?.parts ?? []
        change(&parts)
        if let first = parts.indices.first { parts[first].newRound = false }
        formText = SongForm(parts: parts).text
    }

    private func fill() {
        title = original.title
        key = original.key
        formText = original.form?.text ?? ""
        startText = item.startSeconds.map(YouTubeID.clockText) ?? ""
        endText = item.endSeconds.map(YouTubeID.clockText) ?? ""
        switch original.role {
        case .plain: choice = .plain
        case .offering(let name): choice = .offering; prayer = name ?? ""
        case .dedication: choice = .dedication
        }
    }
}
