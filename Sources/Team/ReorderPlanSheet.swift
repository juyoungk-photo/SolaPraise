//
//  ReorderPlanSheet.swift
//  SolaPraise
//
//  A service's 순서: add a line, drag them into order, swipe one out.
//
//  One place for all three — 「순서 추가 및 조정」. Adding and reordering
//  were two buttons under the 순서 that opened two sheets, and a line added
//  at the end almost always had to be moved next.
//
//  WHY A SHEET: the 순서 rows live in a stack inside one row of the
//  schedule list, and .onMove belongs to a List's own rows — it cannot
//  reach into a stack nested in a cell. Rather than rebuild the whole
//  schedule around a feature used once a week, the order gets its own
//  List here, where dragging is native and works the same on both devices.
//
//  A song line says whether it is the 헌금송 (with who prays) or the
//  헌신찬양; a tap on it opens 곡 정보, where that, its title and its key
//  are set — here, with the 순서, not in the song's 📎 menu of files.
//
//  Choosing the songs starts here too: 재생목록에서 찬양 채우기 (run by
//  ServicePrepView once this has closed — its picker and review are sheets
//  of their own). What else is in a key is the 찬양 tab's 키 lens.
//
//  Nothing is written until 저장. Dragging is exploratory — you try the
//  bridge before the second chorus, then put it back — and writing every
//  intermediate order to a sheet the whole team is reading would broadcast
//  each experiment.
//

import SwiftUI

struct ReorderPlanSheet: View {
    @EnvironmentObject private var team: TeamStore
    @Environment(\.dismiss) private var dismiss

    let service: TeamService
    let sheetId: String?
    /// False while a fill is still being written.
    var canFill = true
    /// 재생목록에서 찬양 채우기: closes this, and the picker comes up.
    var onFill: (() -> Void)?
    /// After a 콘티 PDF was read in (ContiImportSheet): the 순서 opens in
    /// the file's order, not yet saved, and the songs the file does not
    /// have are marked, for the leader to delete what is to go.
    var arrangement: ContiArrangement?

    /// Identity by position at open, not by order-and-title: two rows can
    /// share both (a song sung twice, or rows a broken append numbered
    /// alike), and a List with duplicate ids drags the wrong row.
    private struct Line: Identifiable {
        let id: Int
        let item: PlanItem
    }

    @State private var lines: [Line] = []
    /// Swiped away. Removed from the sheet only on 저장, like the order.
    @State private var removed: [PlanItem] = []
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var adding = false
    /// The shortcuts: 순서 추가 opened as the 헌금 찬양 or the 헌신 찬양.
    @State private var addingSong: AddPlanItemSheet.Mode?
    /// The song open in 곡 정보: title, key, 헌금송 / 헌신찬양.
    @State private var editingSong: Line?
    /// The arrangement taken once: a later reload is the 순서 as it is.
    @State private var arranged = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(lines) { line in
                        HStack(spacing: 10) {
                            Image(systemName: line.item.kind.symbolName)
                                .foregroundStyle(line.item.kind == .song
                                                 ? Color.accentColor : .secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.item.kind == .song ? PlanSongTitle.split(line.item.title).title : line.item.title)
                                    .lineLimit(2)
                                let role: String? = line.item.kind != .song ? nil : {
                                    switch SongRole.of(notes: line.item.notes, orderLabel: line.item.orderLabel) {
                                    case .plain: return nil
                                    case .offering(let prayer): return "🎁 " + (prayer ?? "헌금송")
                                    case .dedication: return "헌신찬양"
                                    }
                                }()
                                if notInConti.contains(line.id) {
                                    Text("콘티에 없음").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                }
                                if line.item.key != nil || role != nil {
                                    Text("\(Text(line.item.key ?? "").foregroundStyle(.secondary))\(Text(role.map { (line.item.key == nil ? "" : "   ") + $0 } ?? "").foregroundStyle(Color.accentColor))")
                                        .font(.caption)
                                }
                            }
                            // A song that came in under the wrong title: tap
                            // it to correct the title and key.
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if line.item.kind == .song, !team.isReadOnly { editingSong = line }
                            }
                        }
                    }
                    .onMove { from, to in lines.move(fromOffsets: from, toOffset: to) }
                    // Swipe left to remove — the same gesture as the 콘티.
                    .onDelete { offsets in
                        removed += offsets.map { lines[$0].item }
                        lines.remove(atOffsets: offsets)
                    }
                } footer: {
                    Text(removed.isEmpty && arrangement != nil
                         ? (arrangement?.reordered == true ? "받은 콘티 순서로 놓았습니다. " : "")
                            + (notInConti.isEmpty ? "" : "「콘티에 없음」 곡 가운데 지울 곡은 ⊖로 지우고, ")
                            + "끌어서 순서를 고친 뒤 저장하세요. 저장하기 전까지는 시트가 바뀌지 않습니다."
                         : removed.isEmpty
                         ? "끌어서 순서를 바꾸고, 왼쪽으로 밀어 지우세요. 곡을 누르면 제목·키·헌금/헌신 찬양을 고칩니다. 저장하기 전까지는 시트가 바뀌지 않습니다. 아래 「순서 추가」로 더한 줄은 바로 시트 맨 뒤에 들어갑니다."
                         : "\(removed.count)개를 지웁니다. 저장하기 전까지는 시트가 바뀌지 않습니다.")
                }

                Section {
                    Button { adding = true } label: {
                        Label("순서 추가", systemImage: "plus.circle.fill")
                    }
                    // Most weeks, often the same song for months: one tap to
                    // the last ones sung.
                    Button { addingSong = .offering } label: {
                        Label("헌금 찬양", systemImage: "gift")
                    }
                    Button { addingSong = .dedication } label: {
                        Label("헌신 찬양", systemImage: "hands.and.sparkles")
                    }
                } footer: {
                    Text("순서 추가에서 지난 예배 찬양을 골라 이어 부를 수 있습니다. 헌금 찬양·헌신 찬양은 최근 곡을 고르면 영상과 키가 함께 들어갑니다.")
                }

                Section {
                    if let onFill {
                        Button(action: onFill) {
                            Label("재생목록에서 찬양 채우기", systemImage: "square.and.arrow.down")
                        }
                        // Closing drops a drag not yet saved.
                        .disabled(changed || !canFill)
                    }
                } footer: {
                    if onFill != nil {
                        Text(changed
                             ? "재생목록에서 채우려면 먼저 지금 순서를 저장하세요."
                             : "재생목록의 곡을 이 예배의 찬양으로 넣습니다 — 넣기 전에 제목과 키를 확인합니다.")
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            // Always in edit mode: the only thing this screen is for is
            // dragging, so the handles should be there without a tap first.
            .environment(\.editMode, .constant(.active))
            .navigationTitle("순서 추가 및 조정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(changed ? "취소" : "닫기") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save() }
                        .disabled(isSaving || !changed)
                }
            }
            .disabled(isSaving)
            .overlay { if isSaving { ProgressView().controlSize(.large) } }
        }
        .onAppear(perform: load)
        // A line added is written at once, at the end of the 순서.
        .sheet(isPresented: $adding, onDismiss: merge) {
            AddPlanItemSheet(service: service).environmentObject(team)
        }
        .sheet(isPresented: Binding(get: { addingSong != nil }, set: { if !$0 { addingSong = nil } }), onDismiss: merge) {
            AddPlanItemSheet(service: service, mode: addingSong ?? .plain).environmentObject(team)
        }
        .sheet(item: $editingSong) { line in
            SongInfoSheet(item: line.item,
                          churchPrayer: team.churchNote(for: service)?.offeringPrayer,
                          canEdit: !team.isReadOnly,
                          onSave: { title, key, role, form, span in
                              await editSong(line, title: title, key: key, role: role, form: form, span: span)
                          },
                          onCancel: { editingSong = nil })
        }
    }

    /// Written at once, as a line added is; the line here takes the new
    /// title and mark without losing a drag not yet saved.
    private func editSong(_ line: Line, title: String, key: String, role: SongRole, form: SongForm?,
                          span: (start: Int?, end: Int?)?) async -> String? {
        guard let sheetId else { return "팀 시트가 연결되어 있지 않습니다." }
        let failure = await team.editPlanSong(line.item, in: service, title: title,
                                              key: key.isEmpty ? nil : key, role: role, form: .some(form),
                                              span: span, sheetId: sheetId)
        guard failure == nil else { return failure }
        let fresh = team.plan(for: service)
        if let at = lines.firstIndex(where: { $0.id == line.id }),
           let item = fresh.first(where: { $0.row == line.item.row && $0.kind == .song }) {
            lines[at] = Line(id: line.id, item: item)
        }
        editingSong = nil
        return nil
    }

    /// The songs a received 콘티 did not have, by their place at open.
    private var notInConti: Set<Int> {
        arrangement?.service.id == service.id ? arrangement?.notInConti ?? [] : []
    }

    private func load() {
        let plan = team.plan(for: service)
        // The order offered after an import, while it still fits the 순서
        // it was worked out on.
        if let arrangement, arrangement.service.id == service.id, !arranged,
           arrangement.order.sorted() == Array(plan.indices) {
            arranged = true
            lines = arrangement.order.map { Line(id: $0, item: plan[$0]) }
            return
        }
        lines = plan.enumerated().map { Line(id: $0.offset, item: $0.element) }
    }

    /// The new line at the end, without losing a drag not yet saved.
    private func merge() {
        guard changed else { load(); return }
        let known = Set(lines.map(\.item.id) + removed.map(\.id))
        var next = (lines.map(\.id).max() ?? -1) + removed.count + 1
        for item in team.plan(for: service) where !known.contains(item.id) {
            lines.append(Line(id: next, item: item))
            next += 1
        }
    }

    private var changed: Bool {
        !removed.isEmpty || lines.map(\.id) != Array(0..<lines.count)
    }

    private func save() {
        guard let sheetId else { errorMessage = "팀 시트가 연결되어 있지 않습니다."; return }
        isSaving = true
        errorMessage = nil
        Task {
            // Removals first, each checked against its row (see
            // removePlanItem), then the rest renumbered 1…n — which closes
            // the gaps the removals leave.
            for item in removed {
                if let failure = await team.removePlanItem(item, from: service, sheetId: sheetId) {
                    isSaving = false
                    errorMessage = failure
                    return
                }
            }
            removed = []
            let failure = lines.isEmpty ? nil
                : await team.reorder(lines.map(\.item), in: service, sheetId: sheetId)
            isSaving = false
            if let failure { errorMessage = failure } else { dismiss() }
        }
    }
}
