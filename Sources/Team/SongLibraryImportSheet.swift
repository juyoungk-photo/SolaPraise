//
//  SongLibraryImportSheet.swift
//  SolaPraise
//
//  Filling the 찬양 곡 목록: a list someone posted by key, pasted; what
//  the team has sung, from the 보관 재생목록; or every song in the 순서 the
//  list does not have yet. Either way every song is shown first — kept or
//  left out, its 원키 corrected — and nothing is written until 「N곡 넣기」.
//
//  The 순서 knows what key a song was played in, not its 원키, so the 원키
//  is left empty and the key it was sung in is shown beside it; 「부른
//  키로 채우기」 puts it in for the leader who says it is the same.
//

import SwiftUI

struct SongLibraryImportSheet: View {
    @ObservedObject var library: SongLibraryStore

    @EnvironmentObject private var auth: GoogleAuthManager
    @EnvironmentObject private var team: TeamStore
    @EnvironmentObject private var planning: PlanningAuth
    @Environment(\.quotaLedger) private var quota: QuotaLedger!
    @Environment(\.dismiss) private var dismiss

    enum Source: String, CaseIterable, Identifiable {
        case paste = "글 붙여넣기", history = "순서 기록", archive = "보관 재생목록"
        var id: String { rawValue }
    }

    @State private var source: Source
    /// Songs already on the list, left out of a 순서 read.
    @State private var listed = 0

    init(library: SongLibraryStore, source: Source = .paste) {
        self.library = library
        _source = State(initialValue: source)
    }
    @State private var text = ""
    @State private var rows: [Row] = []
    @State private var loading = false
    @State private var note: String?

    struct Row: Identifiable {
        let id = UUID()
        var keep = true
        var song: SongLibrary.Incoming
        /// Already on the list: what adding it would do.
        var there: String?
        /// From the 순서: how often, when last, and in what key.
        var sung: String?
        var sungKey: String?
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("가져올 곳", selection: $source) {
                        ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: source) { _, now in
                        rows = []; note = nil
                        // Already loaded, nothing fetched: read at once.
                        if now == .history { readHistory() }
                    }
                }
                switch source {
                case .paste: pasteSection
                case .history: historySection
                case .archive: archiveSection
                }
                if let note {
                    Section { Text(note).font(.callout).foregroundStyle(.secondary) }
                }
                if !rows.isEmpty { previewSection }
            }
            .onAppear { if source == .history, rows.isEmpty { readHistory() } }
            #if DEBUG
            .onAppear {
                // -uiTestLibraryImport: a made-up post, read as if pasted.
                guard DebugHarness.args.contains("-uiTestLibraryImport"), text.isEmpty else { return }
                text = "★ A키 찬양 모음 ★\n1. 은혜의 강가로 - 예시밴드\n2. 주님 뜻대로 살기로 했네\n<D코드 찬양>\n• 들판의 노래 / 예시싱어\n• 나의 믿음 주께 있네"
                read(SongListText.parse(text).map { .init(title: $0.title, key: $0.key, artist: $0.artist) })
            }
            #endif
            .navigationTitle("곡 목록에 가져오기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    let count = rows.filter(\.keep).count
                    Button(library.isWriting ? "넣는 중…" : "\(count)곡 넣기") {
                        Task { await add() }
                    }
                    .disabled(count == 0 || library.isWriting)
                }
            }
        }
    }

    // MARK: - Sources

    private var pasteSection: some View {
        Section {
            TextEditor(text: $text)
                .frame(minHeight: 140)
                .font(.callout)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("블로그·카페의 키별 찬양 목록 글을 복사해 붙여넣으세요.\n「G키 찬양」 같은 줄 아래의 곡들이 그 키로 들어갑니다.")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            HStack {
                Button("붙여넣기") { if let pasted = UIPasteboard.general.string { text = pasted } }
                Spacer()
                Button("읽기") { read(SongListText.parse(text).map {
                    .init(title: $0.title, key: $0.key, artist: $0.artist)
                }) }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .buttonStyle(.borderedProminent)
            }
            .buttonStyle(.bordered)
        } footer: {
            Text("앱은 웹 페이지를 읽지 않습니다. 붙여넣은 글만 읽고, 아래 미리보기에서 확인한 뒤에만 시트에 씁니다.")
        }
    }

    private var historySection: some View {
        Section {
            Button {
                readHistory()
            } label: {
                Label("다시 읽기", systemImage: "arrow.clockwise")
            }
        } footer: {
            Text(team.services.isEmpty && team.songs.isEmpty
                 ? "예배 준비 시트를 아직 읽지 않았습니다. 예배 준비를 한 번 연 뒤 다시 읽으세요."
                 : "예배 준비 시트에 기록된 곡 가운데 곡 목록에 없는 곡입니다. 많이 부른 곡이 위에 있습니다. 원키는 비워 둡니다 — 부른 키가 원키가 아닐 수 있어서입니다.")
        }
    }

    private var archiveSection: some View {
        Section {
            Button {
                Task { await readArchive() }
            } label: {
                HStack {
                    Label("「\(ServiceArchive.playlistTitle)」 불러오기", systemImage: "music.note.list")
                    Spacer()
                    if loading { ProgressView() }
                }
            }
            .disabled(loading || !auth.isSignedIn)
        } footer: {
            Text(auth.isSignedIn
                 ? "예배 후 보관한 곡들입니다. 원키는 비워서 넣습니다 — 지난번에 부른 키는 원키가 아닐 수 있어서입니다."
                 : "YouTube 계정으로 로그인하면 보관 재생목록을 불러옵니다.")
        }
    }

    // MARK: - Preview

    private var previewSection: some View {
        Section {
            ForEach($rows) { $row in
                HStack(spacing: 10) {
                    Image(systemName: row.keep ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(row.keep ? Color.accentColor : .secondary)
                        .onTapGesture { row.keep.toggle() }
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("곡", text: $row.song.title).font(.body)
                        HStack(spacing: 6) {
                            if !row.song.artist.isEmpty {
                                Text(row.song.artist).lineLimit(1)
                            }
                            if let sung = row.sung { Text(sung).lineLimit(1) }
                            if let there = row.there { Text(there).foregroundStyle(.orange) }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    TextField(row.sungKey.map { "\($0)?" } ?? "원키", text: $row.song.key)
                        .multilineTextAlignment(.center)
                        .frame(width: 56)
                        .textFieldStyle(.roundedBorder)
                        .foregroundStyle(row.song.key.isEmpty || SongKey(row.song.key) != nil ? Color.primary : .red)
                }
                .opacity(row.keep ? 1 : 0.5)
            }
        } header: {
            VStack(alignment: .leading, spacing: 6) {
                Text(source == .history && listed > 0
                     ? "\(rows.count)곡 · 목록에 이미 있는 \(listed)곡은 뺐습니다"
                     : "\(rows.count)곡 읽음 · 넣을 곡을 고르고 원키를 확인하세요")
                if rows.contains(where: { $0.song.key.isEmpty && $0.sungKey != nil }) {
                    Button("비어 있는 원키를 부른 키로 채우기") {
                        for i in rows.indices where rows[i].song.key.isEmpty {
                            if let key = rows[i].sungKey { rows[i].song.key = key }
                        }
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
            }
        } footer: {
            Text(source == .history
                 ? "흐린 키는 마지막에 부른 키입니다. 원키가 같으면 채우기를 누르거나 직접 적으세요."
                 : "이미 목록에 있는 곡은 다시 넣지 않고, 비어 있는 칸만 채웁니다.")
        }
    }

    /// The 순서's songs the list does not have, and how many it has that
    /// were left out. The index and the list's own rule can differ on a
    /// spelling: what the list would call 「already there」 is left out too.
    static func unlisted(library: [SongLibrary.Song], team: TeamStore) -> (songs: [SongIndex.Unlisted], listed: Int) {
        let all = SongIndex.unlisted(library: library, services: SongIndexStore.services(team))
        let plan = SongLibrary.merge(existing: library, incoming: all.map { .init(title: $0.title) })
        let fresh = all.filter { song in !plan.same.contains { PlanSongTitle.sameSong($0, song.title) } }
        return (fresh, all.count - fresh.count)
    }

    /// The 순서's songs the list does not have — nothing fetched, the
    /// team's sheet as already read.
    private func readHistory() {
        let (fresh, inList) = Self.unlisted(library: library.songs, team: team)
        listed = inList
        rows = fresh.map { song in
            Row(keep: true, song: .init(title: song.title),
                sung: "\(song.times)번 · 마지막 \(SongWhen.since(song.last))\(song.key.map { " · \($0.name)" } ?? "")",
                sungKey: song.key?.name)
        }
        note = rows.isEmpty
            ? (team.services.isEmpty && team.songs.isEmpty ? nil : "순서에 기록된 곡이 모두 곡 목록에 있습니다.")
            : nil
    }

    private func read(_ songs: [SongLibrary.Incoming]) {
        note = songs.isEmpty ? "곡을 찾지 못했습니다. 곡 제목이 한 줄에 하나씩 있는지 확인하세요." : nil
        let plan = SongLibrary.merge(existing: library.songs, incoming: songs)
        rows = songs.map { song in
            let fill = plan.fills.first { PlanSongTitle.sameSong($0.title, song.title) }
            let same = plan.same.contains { PlanSongTitle.sameSong($0, song.title) }
            return Row(keep: !same, song: song,
                       there: fill != nil ? "목록에 있음 · 빈칸 채움" : same ? "이미 목록에 있음" : nil)
        }
    }

    private func readArchive() async {
        loading = true
        defer { loading = false }
        let client = AppServices.client(auth: auth, quota: quota)
        do {
            guard let id = try await ServiceArchive.find(using: client) else {
                note = "이 계정에 「\(ServiceArchive.playlistTitle)」 재생목록이 없습니다."
                return
            }
            let items = try await client.playlistItems(playlistId: id)
            read(items.compactMap { item in
                guard !item.isUnavailable, let video = item.videoId else { return nil }
                // What the team already called it, before a title tidied
                // out of the video's.
                let title = team.songTitle(forVideo: video)
                    ?? SongTitleChoices.title(for: video)
                    ?? PlanSongTitle.forSheet(item.title, channel: item.channelTitle).title
                return .init(title: title, video: YouTubeID.watchURL(video)?.absoluteString ?? video)
            })
        } catch {
            note = "보관 재생목록을 불러오지 못했습니다 — \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    private func add() async {
        let by = team.lastActingEmail.flatMap { team.rosterName(for: $0) } ?? auth.email ?? ""
        let songs = rows.filter(\.keep).map(\.song)
        if let done = await library.add(songs, by: by) {
            Toast.shared.show(done)
            dismiss()
        }
    }
}
