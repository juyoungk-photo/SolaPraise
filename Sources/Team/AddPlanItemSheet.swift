//
//  AddPlanItemSheet.swift
//  SolaPraise
//
//  One more line in the order of service.
//
//  Two songs go in most weeks and have shortcuts of their own in 순서 추가
//  및 조정, each with the last ones sung to pick — their video and key come
//  with them:
//
//  - 헌금 찬양, sung as the offering is taken: who prays is asked, and the
//    call said before it is the church's, set in 설정.
//  - 헌신 찬양, the response after the sermon — often the 콘티's last song;
//    the church sheet may already name it.
//
//  They are different songs; one was taken for the other once, and the
//  헌신 찬양 came out with an offering prayer.
//
//  On a sheet that keeps its 순서 as the Songs tab's 찬양 alone (no Plan
//  tab), a song is written there, as 콘티에 추가 writes one. Its 악보 follow
//  by themselves: a song with no chart this week shows the one it was last
//  played from.
//
//  A song or two often runs on from the week before: 순서 추가 lists the
//  last service's songs to tick, as many as are wanted, each added with
//  its video and key, in the order they were sung.
//
//  Not every week is the template. A 특별순서, a baptism, a longer 광고 —
//  the screen's answer to all of them used to be "add it on the sheet's Plan
//  tab", which is true, and useless on a phone in a sanctuary ten minutes
//  before the service.
//

import SwiftUI

struct AddPlanItemSheet: View {
    enum Mode { case plain, offering, dedication }

    let service: TeamService
    var mode: Mode = .plain
    @EnvironmentObject private var team: TeamStore
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var kind: PlanItem.Kind = .other
    @State private var minutes = ""
    @State private var isSaving = false
    @State private var prayer = ""
    @State private var failure: String?
    /// The earlier song picked: its video and key come with it.
    @State private var picked: PlanItem?
    /// Songs of the last service ticked to carry on, in its order.
    @State private var carried: [PlanItem] = []
    /// The song picked is already in this service: it can be marked as
    /// the 헌금·헌신 찬양 where it stands, rather than added twice.
    @State private var existing: PlanItem?

    private let kinds: [PlanItem.Kind] = [
        .other, .song, .prayer, .reading, .sermon, .announcement, .offering, .transition
    ]

    private var isSong: Bool { mode != .plain }

    var body: some View {
        NavigationStack {
            Form {
                switch mode {
                case .plain:
                    lastServiceSection
                    plainSection
                case .offering: songSections(recent: team.recentOfferingSongs(before: service.date), heading: "최근 헌금 찬양")
                case .dedication: songSections(recent: team.recentDedicationSongs(before: service.date), heading: "최근 헌신 찬양")
                }

                if let existing, mode != .plain {
                    existingSection(existing)
                } else if let message = failure ?? team.errorMessage {
                    Section { Text(message).font(.caption).foregroundStyle(.orange) }
                }
            }
            .navigationTitle(mode == .offering ? "헌금 찬양" : mode == .dedication ? "헌신 찬양" : "순서 추가")
            // The 헌금기도자 the church sheet names for this Sunday, filled in.
            .onAppear {
                if mode == .offering, prayer.isEmpty, let named = team.churchNote(for: service)?.offeringPrayer {
                    prayer = named
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("추가") { Task { await save() } }
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty && carried.isEmpty)
                    }
                }
            }
        }
        .presentationDetents(isSong ? [.large] : [.medium, .large])
    }

    @ViewBuilder
    private func songSections(recent: [(item: PlanItem, date: Date)], heading: String) -> some View {
        if !recent.isEmpty {
            Section(heading) {
                ForEach(recent, id: \.item.id) { entry in
                    Button {
                        picked = entry.item
                        title = entry.item.title
                        existing = nil
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(PlanSongTitle.split(entry.item.title).title).foregroundStyle(Color.primary)
                                Text(entry.date.formatted(.dateTime.month().day())
                                     + (entry.item.key.map { " · \($0)" } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if picked?.id == entry.item.id {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
        }
        Section {
            TextField("곡 이름", text: $title)
                .onChange(of: title) { _, now in
                    if let picked, now != picked.title { self.picked = nil }
                    existing = nil
                }
            if mode == .offering {
                TextField("헌금기도자 (예: 홍길동 형제님)", text: $prayer)
            }
        } footer: {
            if mode == .offering {
                Text("헌금 안내: \(OfferingNote.call)\n— 설정에서 바꿀 수 있습니다. 악보와 콘티 PDF에 헌금기도자와 함께 나옵니다.")
            } else {
                Text("설교 뒤 응답으로 부르는 찬양입니다. 맨 뒤에 추가되니, 끌어서 자리를 옮기세요.")
            }
        }
    }

    /// 지난 예배 찬양: tick the ones that carry on. One already in this
    /// service shows as such and cannot be ticked twice.
    @ViewBuilder
    private var lastServiceSection: some View {
        if let last = team.lastServiceSongs(before: service) {
            let here = team.plan(for: service).filter { $0.kind == .song }
            Section {
                ForEach(last.songs) { song in
                    let already = here.contains {
                        $0.covers(song.videoId, from: song.startSeconds) || PlanSongTitle.sameSong($0.title, song.title)
                    }
                    let ticked = carried.contains { $0.id == song.id }
                    Button {
                        if ticked {
                            carried.removeAll { $0.id == song.id }
                        } else {
                            carried = last.songs.filter { item in item.id == song.id || carried.contains { $0.id == item.id } }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(PlanSongTitle.split(song.title).title)
                                    .foregroundStyle(already ? Color.secondary : Color.primary)
                                if let key = song.key, !key.isEmpty {
                                    Text(ChordDisplay.signed(key)).font(.caption).foregroundStyle(Color.secondary)
                                }
                            }
                            Spacer()
                            if already {
                                Text("이미 있음").font(.caption).foregroundStyle(Color.secondary)
                            } else {
                                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(ticked ? Color.accentColor : Color.secondary)
                                    .font(.title3)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(already)
                }
            } header: {
                Text("지난 예배 찬양 · " + last.date.formatted(.dateTime.month(.defaultDigits).day())).textCase(nil)
            } footer: {
                Text("이어서 부를 곡을 고르세요. 영상·키와 함께 맨 뒤에, 지난 예배 순서대로 들어갑니다.")
            }
        }
    }

    private var plainSection: some View {
                Section {
                    TextField("순서 이름", text: $title)
                        .submitLabel(.done)
                    Picker("구분", selection: $kind) {
                        ForEach(kinds, id: \.self) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Text("길이")
                        Spacer()
                        TextField("분", text: $minutes)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        Text("분").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("맨 뒤에 추가됩니다. 추가한 뒤 끌어서 자리를 옮기세요.")
                }
    }

    /// The song is in the service already — the offering song is often one
    /// of the 콘티's, and 「이미 있습니다」 alone left nowhere to go.
    private func existingSection(_ item: PlanItem) -> some View {
        let name = PlanSongTitle.split(item.title).title
        let role = mode == .offering ? "헌금 찬양" : "헌신 찬양"
        return Section {
            Button {
                Task { await mark(item) }
            } label: {
                Label("이 곡을 \(role)으로 표시", systemImage: "checkmark.circle")
            }
            .disabled(isSaving)
        } header: {
            Text("「\(name)」은 이미 이 예배에 있습니다").textCase(nil)
        } footer: {
            Text(mode == .offering
                 ? "새 줄을 더하지 않고, 있는 줄에 헌금 찬양 표시와 헌금기도자를 적습니다."
                 : "새 줄을 더하지 않고, 있는 줄에 헌신 찬양 표시를 적습니다.")
        }
    }

    private func mark(_ item: PlanItem) async {
        guard let sheetId = TeamSheetSource.current else { return }
        isSaving = true
        defer { isSaving = false }
        let prayer = prayer.trimmingCharacters(in: .whitespaces)
        let role: SongRole = mode == .offering ? .offering(prayer: prayer.isEmpty ? nil : prayer) : .dedication
        if let message = await team.editPlanSong(item, in: service, title: item.title, key: item.key,
                                                 role: role, sheetId: sheetId) {
            existing = nil
            failure = message
        } else {
            dismiss()
        }
    }

    /// This service's song the one being added already is: by video, or
    /// by title for one with none.
    private func alreadyHere(_ name: String) -> PlanItem? {
        team.plan(for: service).first { line in
            line.kind == .song && (line.covers(picked?.videoId, from: picked?.startSeconds)
                || PlanSongTitle.sameSong(line.title, name))
        }
    }

    /// The song line's notes: the mark that says which song it is.
    private var songNotes: String? {
        switch mode {
        case .offering: return OfferingNote.notes(isOffering: true, prayer: prayer, rest: nil, word: "헌금찬양")
        case .dedication: return DedicationNote.marker
        case .plain: return nil
        }
    }

    private func save() async {
        guard let sheetId = TeamSheetSource.current else { return }
        isSaving = true
        defer { isSaving = false }
        let name = title.trimmingCharacters(in: .whitespaces)
        failure = nil
        // The songs carried on from the last service, first, one by one —
        // each taken off the list once it is in, so a failure part-way
        // leaves only the rest to try again.
        while let song = carried.first {
            guard await carry(song, sheetId: sheetId) else { return }
            carried.removeFirst()
        }
        if name.isEmpty { dismiss(); return }
        if isSong, let here = alreadyHere(name) {
            existing = here
            return
        }
        // No Plan tab: the 순서 is the Songs tab's 찬양, and a song goes there.
        // By this service's day: Songs unless its 순서 is on Plan rows.
        if (isSong || kind == .song), !team.usesPlanTab(service) {
            let result = await team.appendSong(
                title: name, videoId: picked?.videoId, key: picked?.key, channel: nil,
                notes: songNotes, start: picked?.startSeconds, end: picked?.endSeconds,
                to: service, sheetId: sheetId)
            switch result {
            case .added: dismiss()
            case .alreadyThere:
                if isSong, let here = alreadyHere(name) { existing = here } else { failure = "이 곡은 이미 이 예배에 있습니다." }
            // Written, only not where the app reads it: the sheet closes and
            // says so. Left open, it was pressed again — three blank 헌신찬양
            // lines on one Sunday — while the 워크플로 점검 shows the row.
            case .misplaced: Self.sayMisplaced(); dismiss()
            case .failed(let message): failure = message
            }
            return
        }
        let ok = isSong
            ? await team.appendPlanItem(
                title: name, kind: .song, minutes: picked?.minutes,
                key: picked?.key, url: picked?.url, notes: songNotes,
                to: service, sheetId: sheetId)
            : await team.appendPlanItem(
                title: name,
                kind: kind,
                minutes: Int(minutes.trimmingCharacters(in: .whitespaces)),
                to: service,
                sheetId: sheetId
            )
        if ok { dismiss() }
    }

    private static func sayMisplaced() {
        Toast.shared.show("시트에 썼지만 앱이 읽는 칸이 아닙니다 — 예배 준비의 점검을 확인하세요",
                          symbol: "exclamationmark.triangle.fill", tint: .orange)
    }

    /// One song of the last service into this one, with its video and key —
    /// not its notes: last week's 헌금찬양 mark is last week's.
    private func carry(_ song: PlanItem, sheetId: String) async -> Bool {
        if !team.usesPlanTab(service) {
            switch await team.appendSong(
                title: song.title, videoId: song.videoId, key: song.key, channel: nil,
                notes: nil, start: song.startSeconds, end: song.endSeconds, to: service, sheetId: sheetId) {
            case .added, .alreadyThere: return true
            case .misplaced: Self.sayMisplaced(); return true
            case .failed(let message): failure = message; return false
            }
        }
        return await team.appendPlanItem(
            title: song.title, kind: .song, minutes: song.minutes,
            key: song.key, url: song.url, to: service, sheetId: sheetId)
    }
}
