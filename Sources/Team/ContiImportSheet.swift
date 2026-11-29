//
//  ContiImportSheet.swift
//  SolaPraise
//
//  「받은 콘티 PDF 불러오기」: a 콘티 someone else made, read into
//  songs (ContiImportReader) and shown before anything is written — the
//  songs found, each one's pages, and which need a look. On the button,
//  in one go: the PDF goes up as this service's 콘티, the songs go into
//  the 순서 marked 「확인 중」 (ToConfirm), and which page is which song is
//  shared with the team, as 곡별 페이지 지정 does.
//
//  WHY 확인 중: the leader did not choose these songs one by one (user,
//  2026-11-22); the team sees them on the sheet as not yet settled until
//  the leader confirms them on the 순서.
//
//  INTO A 순서 ALREADY BEGUN (user, 2026-11-22): the finished 콘티 often
//  comes while the leader is still adding songs. The file's songs are set
//  against the 순서's (ContiImport.merge):
//  - a song already there keeps its row, key and notes, and is not marked
//    확인 중 — the leader chose it. It takes the file's pages; where it has
//    a chart of its own, the leader says which the team plays from — the
//    콘티's pages or the chart put up — since both happen. That is the
//    team's ✓ on the sheet (chooseForConti): marked, the chart put up
//    wins; unmarked, the newest, which is this 콘티.
//  - a song only in the file goes in 확인 중, as into an empty 순서.
//  - a song only in the 순서 is listed, and the leader deletes what is to
//    go on 「순서 추가 및 조정」, which comes up last with the songs in the
//    file's order (unless that is turned off here) — the one screen where
//    the 순서 is reordered and lines are taken out, nothing saved until 저장.
//  Which song of the 순서 a song of the file is can be changed here: a
//  page read wrongly, or a song under a name the catalog does not know.
//

import SwiftUI
import PDFKit

struct ContiImportJob: Identifiable {
    let id = UUID()
    let service: TeamService
    let data: Data
    let name: String
    let result: ContiImportReader.Result
}

/// What 「순서 추가 및 조정」 opens with after an import: the 순서 in the
/// file's order, and the songs the file does not have — both as positions
/// in the 순서 as it stood when the import finished.
struct ContiArrangement {
    let service: TeamService
    let order: [Int]
    let notInConti: Set<Int>
    /// Put in the file's order — not when the leader turned that off, or
    /// the 순서 already stood so.
    var reordered: Bool { order != Array(order.indices) }
}

struct ContiImportSheet: View {
    let job: ContiImportJob
    let sheetId: String
    /// Handed the 순서 to adjust, once the songs are in; 「순서 추가 및
    /// 조정」 comes up when this has gone.
    var onArranged: ((ContiArrangement) -> Void)?

    @EnvironmentObject private var team: TeamStore
    @EnvironmentObject private var auth: GoogleAuthManager
    @EnvironmentObject private var planning: PlanningAuth
    @Environment(\.dismiss) private var dismiss
    /// The 순서's songs when this opened.
    @State private var existing: [PlanItem] = []
    /// For each song of the file, the song of the 순서 it is.
    @State private var pairs: [Int?] = []
    /// New songs left out.
    @State private var left: Set<Int> = []
    /// Songs of the file whose 순서 song keeps its own chart.
    @State private var keepsChart: Set<Int> = []
    @State private var followsOrder = true
    @State private var thumbnails: [Int: UIImage] = [:]
    @State private var working = false
    @State private var done = false
    @State private var note: String?
    @State private var ready = false

    private var songs: [ContiImport.Song] { job.result.songs }
    private var begun: Bool { !existing.isEmpty }
    private var absent: [Int] { existing.indices.filter { !pairs.contains($0) } }

    var body: some View {
        NavigationStack {
            List {
                if ready { content }
            }
            .navigationTitle("받은 콘티 불러오기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(done ? "닫기" : "취소") { dismiss() }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else if !done {
                        // What the button does to the 순서 as it stands:
                        // one already made gets charts, not songs.
                        Button(!begun ? "순서 만들기"
                               : songs.indices.contains { pairs.indices.contains($0) && pairs[$0] == nil && !left.contains($0) } ? "순서에 넣기" : "악보 붙이기") {
                            Task { await put() }
                        }
                            .disabled(!ready || songs.indices.allSatisfy { pairs[$0] == nil && left.contains($0) })
                    }
                }
            }
            .interactiveDismissDisabled(working)
            .task {
                prepare()
                makeThumbnails()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        let header = "\((job.name as NSString).deletingPathExtension) · \(job.result.pageCount)쪽"
        if !begun {
            Section {
                ForEach(songs.indices, id: \.self) { row($0) }
            } header: { Text(header) } footer: {
                Text("곡은 모두 「확인 중」으로 순서에 들어갑니다. 팀원도 시트와 앱에서 확인 중인 순서로 봅니다. 순서에서 「모두 확인」을 누르면 확정됩니다. PDF는 이 예배의 콘티로 올라가고, 어느 쪽이 어느 곡인지도 팀과 함께 봅니다.")
            }
        } else {
            let paired = songs.indices.filter { pairs[$0] != nil }
            let fresh = songs.indices.filter { pairs[$0] == nil }
            Section {
                Toggle("받은 콘티 순서로 맞추기", isOn: $followsOrder)
            } header: { Text(header) } footer: {
                Text("넣은 뒤 「순서 추가 및 조정」이 열립니다. 거기서 순서를 고치고 지울 곡을 지운 다음 저장하세요.")
            }
            if !paired.isEmpty {
                Section {
                    ForEach(paired, id: \.self) { row($0) }
                } header: { Text("순서에 있는 곡 · \(paired.count)") } footer: {
                    Text("키와 비고는 그대로 두고, 콘티의 쪽을 이 곡의 악보로 붙입니다. 따로 올린 악보가 있는 곡은 팀이 어느 쪽으로 볼지 고르세요.")
                }
            }
            if !fresh.isEmpty {
                Section {
                    ForEach(fresh, id: \.self) { row($0) }
                } header: { Text("새 곡 · \(fresh.count)") } footer: {
                    Text("「확인 중」으로 순서에 들어갑니다. 순서에서 「모두 확인」을 누르면 확정됩니다.")
                }
            }
            if !absent.isEmpty {
                Section {
                    ForEach(absent, id: \.self) { index in
                        Text(PlanSongTitle.split(existing[index].title).title)
                            .foregroundStyle(.secondary)
                    }
                } header: { Text("콘티에 없는 곡 · \(absent.count)") } footer: {
                    Text("지우지 않고 둡니다. 다음 「순서 추가 및 조정」에서 지울 곡을 고르세요.")
                }
            }
        }
        if songs.contains(where: { !$0.sure }) {
            Section {
                Label("주황색 곡은 제목을 확실히 읽지 못했습니다. 오른쪽 메뉴에서 순서의 다른 곡으로 바꾸거나, 넣은 뒤 「곡별 페이지 지정」에서 고칠 수 있습니다.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        if let note {
            Section { Text(note).font(.footnote).foregroundStyle(.red) }
        }
    }

    private func row(_ index: Int) -> some View {
        let song = songs[index]
        let pair = pairs[index].map { existing[$0] }
        let taken = pair != nil || !left.contains(index)
        let charts = pair.map(ownCharts) ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if pair == nil {
                    Image(systemName: taken ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(taken ? Color.accentColor : Color.secondary)
                }
                Group {
                    if let image = song.pages.first.flatMap({ thumbnails[$0] }) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Color(.secondarySystemBackground)
                    }
                }
                .frame(width: 44, height: 58)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(.quaternary))
                VStack(alignment: .leading, spacing: 3) {
                    Text(pair.map { PlanSongTitle.split($0.title).title } ?? song.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(song.sure || pair != nil ? Color.primary : Color.orange)
                    Text([pages(song.pages), pair?.key].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let pair, !PlanSongTitle.sameSong(pair.title, song.title) {
                        Text("콘티에는 「\(song.title)」").font(.caption).foregroundStyle(.secondary)
                    } else if let doubt = song.doubt {
                        Text(doubt).font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                if begun { pairMenu(index) }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard pair == nil else { return }
                if left.contains(index) { left.remove(index) } else { left.insert(index) }
            }
            if !charts.isEmpty {
                Picker("악보", selection: Binding(
                    get: { keepsChart.contains(index) },
                    set: { if $0 { keepsChart.insert(index) } else { keepsChart.remove(index) } })) {
                    Text("콘티 쪽으로").tag(false)
                    Text("올린 악보 그대로").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("팀이 볼 악보")
            }
        }
    }

    /// Which song of the 순서 this song of the file is — or a new one.
    private func pairMenu(_ index: Int) -> some View {
        Menu {
            ForEach(existing.indices, id: \.self) { other in
                if pairs[index] == other || !pairs.contains(other) {
                    Button {
                        pairs[index] = other
                        keepsChart.remove(index)
                        if ownCharts(existing[other]).contains(where: \.chosenForConti) { keepsChart.insert(index) }
                    } label: {
                        if pairs[index] == other {
                            Label(PlanSongTitle.split(existing[other].title).title, systemImage: "checkmark")
                        } else {
                            Text(PlanSongTitle.split(existing[other].title).title)
                        }
                    }
                }
            }
            Divider()
            Button {
                pairs[index] = nil
                keepsChart.remove(index)
            } label: {
                if pairs[index] == nil { Label("새 곡으로 넣기", systemImage: "checkmark") } else { Text("새 곡으로 넣기") }
            }
        } label: {
            Image(systemName: "arrow.left.arrow.right.circle")
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("순서의 어느 곡인지 바꾸기")
    }

    /// 「1쪽」, 「2–3쪽」.
    private func pages(_ pages: [Int]) -> String {
        guard let first = pages.first, let last = pages.last else { return "" }
        return first == last ? "\(first + 1)쪽" : "\(first + 1)–\(last + 1)쪽"
    }

    /// The charts put up for a song of the 순서, on this service.
    private func ownCharts(_ item: PlanItem) -> [Attachment] {
        team.attachments(for: job.service).filter { !$0.belongsToService && PlanSongTitle.sameSong($0.song, item.title) }
    }

    private func prepare() {
        guard !ready else { return }
        existing = team.plan(for: job.service).filter { $0.kind == .song }
        let catalog = SongCatalog.bundled
        let known = existing.map { item in
            ContiImport.Existing(title: item.title,
                                 catalogID: catalog?.match(PlanSongTitle.split(item.title).title)
                                    .flatMap { $0.how == .part ? nil : $0.song.id })
        }
        pairs = ContiImport.merge(found: songs, existing: known, same: PlanSongTitle.sameSong).pairs
        // A chart the team has marked stays the one it plays from, unless
        // the leader says otherwise here.
        for (index, pair) in pairs.enumerated() {
            if let pair, ownCharts(existing[pair]).contains(where: \.chosenForConti) { keepsChart.insert(index) }
        }
        ready = true
    }

    private func makeThumbnails() {
        guard thumbnails.isEmpty, let document = PDFDocument(data: job.data) else { return }
        for song in songs {
            guard let first = song.pages.first, let page = document.page(at: first) else { continue }
            thumbnails[first] = page.thumbnail(of: CGSize(width: 88, height: 116), for: .mediaBox)
        }
    }

    /// One line of the 순서 as it was, found again after the writes: by its
    /// row on the sheet, or — in sample mode, which has none — by itself.
    private static func sameLine(_ a: PlanItem, _ b: PlanItem) -> Bool {
        if let row = a.row { return b.row == row && b.kind == a.kind }
        return a.id == b.id
    }

    /// The PDF up as the service's 콘티, the new songs into the 순서 marked
    /// 확인 중, the pages shared, and which chart each song kept — in that
    /// order, stopping at the first failure and saying it.
    private func put() async {
        working = true
        defer { working = false }
        note = nil
        let service = job.service
        let who = team.actingEmail(auth: auth, planning: planning) ?? ""
        let filed = { team.attachments(for: service).last { $0.belongsToService && $0.name == job.name } }
        if filed() == nil, let failure = await team.attach(data: job.data, name: job.name, mimeType: "application/pdf",
                                                           song: "", to: service, sheetId: sheetId, by: who) {
            note = "PDF를 올리지 못했습니다: \(failure)"
            return
        }
        var map: [Int: String] = [:]
        var added: [Int: String] = [:]
        for (index, song) in songs.enumerated() {
            if let pair = pairs[index] {
                for page in song.pages { map[page] = existing[pair].title }
                continue
            }
            guard !left.contains(index) else {
                for page in song.pages { map[page] = "" }
                continue
            }
            switch await team.appendSong(title: song.title, videoId: nil, key: nil,
                                         notes: ToConfirm.marker, to: service, sheetId: sheetId) {
            case .added:
                added[index] = song.title
                for page in song.pages { map[page] = song.title }
            case .alreadyThere:
                for page in song.pages { map[page] = song.title }
            case .misplaced:
                note = "「\(song.title)」이(가) 시트의 다른 자리에 들어갔습니다. 시트를 확인해 주세요."
                return
            case .failed(let message):
                note = "「\(song.title)」을(를) 넣지 못했습니다: \(message)"
                return
            }
        }
        done = true
        // From here the songs are in: what is left to adjust goes on to
        // 「순서 추가 및 조정」 even if a later step fails.
        arrange(added: added)
        // A tab with no Notes column takes the songs but not the mark:
        // said, not left to look settled.
        let fresh = team.plan(for: service)
        let unmarked = !added.isEmpty && !fresh.contains { ToConfirm.isMarked($0.notes) }
        var problems: [String] = []
        if let file = filed() {
            ScoreFileCache.save(job.data, for: file.fileId)
            ContiPages.setManual(map, for: file.fileId, count: job.result.pageCount)
            #if DEBUG
            let sample = team.isSample
            #else
            let sample = false
            #endif
            if !sample, case .failure = await team.sharePageAssignment(fileId: file.fileId, pages: map) {
                problems.append("곡별 페이지를 팀과 나누지 못했습니다. 「곡별 페이지 지정」에서 다시 저장해 주세요.")
            }
            if let failure = await chooseCharts(conti: file) { problems.append(failure) }
        }
        if unmarked {
            problems.append("곡은 순서에 넣었지만, 시트에 Notes(비고) 열이 없어 「확인 중」 표시는 적지 못했습니다.")
        }
        if problems.isEmpty { dismiss() } else { note = problems.joined(separator: "\n") }
    }

    /// For each song of the 순서 with a chart of its own, the one the team
    /// plays from: marked on the sheet when the chart put up stays, the
    /// marks cleared when the 콘티's pages are to be read (the newest wins
    /// unmarked) — and this device's own choice set the same way.
    private func chooseCharts(conti: Attachment) async -> String? {
        let scope = ContiChoice.scope(job.service)
        for (index, pair) in pairs.enumerated() {
            guard let pair else { continue }
            let item = existing[pair]
            let charts = ownCharts(item)
            guard !charts.isEmpty else { continue }
            let version: ScoreStandItem
            if keepsChart.contains(index) {
                let chart = charts.first(where: \.chosenForConti)
                    ?? charts.max { ($0.addedAt ?? $0.date) < ($1.addedAt ?? $1.date) }!
                version = ScoreStandItem(attachment: chart, song: item.title, teamKey: item.key)
            } else {
                version = ScoreStandItem(attachment: conti, song: item.title, teamKey: item.key,
                                         pages: songs[index].pages)
            }
            let marked = charts.contains(where: \.chosenForConti)
            ContiChoice.choose(keepsChart.contains(index) ? version.id : nil, scope: scope, song: item.title)
            guard keepsChart.contains(index) || marked else { continue }
            if let failure = await team.chooseForConti(version, service: job.service, sheetId: sheetId) {
                ContiChoice.choose(version.id, scope: scope, song: item.title, overridesTeam: true)
                return "「\(PlanSongTitle.split(item.title).title)」 악보 선택을 팀과 나누지 못했습니다: \(failure)"
            }
        }
        return nil
    }

    /// The 순서 as it now stands, in the file's order where that is wanted,
    /// with the songs the file does not have — handed on when there is
    /// anything to look at.
    private func arrange(added: [Int: String]) {
        let fresh = team.plan(for: job.service)
        func place(of item: PlanItem) -> Int? { fresh.firstIndex { Self.sameLine(item, $0) } }
        let before = team.plan(for: job.service).count - added.count
        var order: [Int] = []
        var new: Set<Int> = []
        for index in songs.indices {
            if let pair = pairs[index], let at = place(of: existing[pair]) {
                order.append(at)
            } else if let title = added[index],
                      let at = fresh.indices.last(where: { $0 >= before && fresh[$0].kind == .song
                                                            && PlanSongTitle.sameSong(fresh[$0].title, title)
                                                            && !order.contains($0) }) {
                order.append(at)
                new.insert(at)
            }
        }
        let missing = Set(absent.compactMap { place(of: existing[$0]) })
        let proposed = followsOrder ? ContiImport.arranged(count: fresh.count, order: order, added: new)
                                    : Array(fresh.indices)
        guard begun, proposed != Array(fresh.indices) || !missing.isEmpty else { return }
        onArranged?(ContiArrangement(service: job.service, order: proposed, notInConti: missing))
    }
}
