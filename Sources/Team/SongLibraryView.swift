//
//  SongLibraryView.swift
//  SolaPraise
//
//  찬양 곡 목록, looked through by 원키: "what else is in G?" while a
//  콘티 is being put together. Keys in a row of chips, the songs of the
//  key chosen below. One layout on both devices: on an iPad it opens as a
//  sheet, which is phone-width there too.
//

import SwiftUI

struct SongLibraryView: View {
    /// From the 찬양 tab: a song with no video is looked for there.
    var onSearch: ((String) -> Void)? = nil

    @ObservedObject private var library = SongLibraryStore.shared
    @EnvironmentObject private var auth: GoogleAuthManager
    @EnvironmentObject private var planning: PlanningAuth
    @EnvironmentObject private var team: TeamStore
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.dismiss) private var dismiss

    /// nil: every key.
    @State private var choice: Choice = .all
    @State private var pace: Tempo?
    @State private var search = ""
    @State private var importing: SongLibraryImportSheet.Source?
    @State private var settling = false
    /// Songs in the 순서 that the list does not have yet.
    @State private var unlisted = 0
    @State private var editing: SongLibrary.Song?
    @State private var link = ""

    enum Choice: Hashable {
        case all, key(SongKey), unknown
    }

    var body: some View {
        NavigationStack {
            Group {
                if !library.isConnected {
                    connect
                } else {
                    VStack(spacing: 0) {
                        keyChips
                        songColumn
                    }
                }
            }
            .navigationTitle("키별 찬양 목록")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .appSearchable(text: $search, prompt: "곡 · 아티스트 · 태그", drawer: true)
            .refreshable { await library.load() }
            .sheet(item: $importing) { SongLibraryImportSheet(library: library, source: $0) }
            .sheet(isPresented: $settling) { SongSettleSheet(library: library) }
            .task(id: "\(library.songs.count)·\(team.services.count)·\(team.songs.count)") {
                unlisted = SongLibraryImportSheet.unlisted(library: library.songs, team: team).songs.count
            }
            .sheet(item: $editing) { song in
                SongLibraryEditSheet(library: library, original: song)
                    .presentationDetents([.medium, .large])
            }
        }
        .task {
            library.configure(auth: auth, planning: planning)
            await library.load()
            #if DEBUG
            if DebugHarness.args.contains("-uiTestLibraryImport") { importing = .paste }
            if DebugHarness.args.contains("-uiTestLibraryHistory") { importing = .history }
            if DebugHarness.args.contains("-uiTestLibrarySettle") { settling = true }
            #endif
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
        if library.isConnected {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button { importing = .paste } label: { Label("곡 가져오기", systemImage: "square.and.arrow.down") }
                    Button { importing = .history } label: { Label("부른 곡 가져오기", systemImage: "clock.arrow.circlepath") }
                    Button { settling = true } label: { Label("주제·빠르기 정하기", systemImage: "tag") }
                    if let url = SongLibrarySource.url {
                        Link(destination: url) { Label("시트 열기", systemImage: "tablecells") }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("곡 가져오기")
            }
        }
    }

    // MARK: - Keys

    private var groups: [SongLibrary.Group] { SongLibrary.group(filtered(by: nil)) }

    private func label(_ choice: Choice) -> String {
        switch choice {
        case .all: return "전체"
        case .key(let key): return key.name
        case .unknown: return "원키 모름"
        }
    }

    private var choices: [(Choice, Int)] {
        let groups = groups
        return [(.all, groups.reduce(0) { $0 + $1.songs.count })]
            + groups.map { ($0.key.map(Choice.key) ?? .unknown, $0.songs.count) }
    }

    private var keyChips: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(choices, id: \.0) { item, count in
                        Button { choice = item } label: {
                            HStack(spacing: 4) {
                                Text(label(item)).fontWeight(.semibold)
                                Text("\(count)").foregroundStyle(choice == item ? Color.white.opacity(0.85) : .secondary)
                            }
                            .font(.callout)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(choice == item ? Color.accentColor : Color.secondary.opacity(0.15)))
                            .foregroundStyle(choice == item ? Color.white : .primary)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            tempoPicker.padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
    }

    private var tempoPicker: some View {
        Picker("빠르기", selection: $pace) {
            Text("모든 빠르기").tag(Tempo?.none)
            ForEach(Tempo.allCases) { Text($0.rawValue).tag(Tempo?.some($0)) }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Songs

    /// The songs that match the search and 빠르기 — of one key, or all.
    private func filtered(by choice: Choice?) -> [SongLibrary.Song] {
        let words = search.trimmingCharacters(in: .whitespaces).lowercased()
        return library.songs.filter { song in
            if let pace, song.pace != pace { return false }
            if !words.isEmpty {
                let hay = ([song.title, song.artist, song.memo] + song.tags).joined(separator: " ").lowercased()
                guard hay.contains(words) else { return false }
            }
            switch choice {
            case nil, .all?: return true
            case .key(let key)?: return song.songKey == key
            case .unknown?: return song.songKey == nil
            }
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var songColumn: some View {
        List {
            status
            let songs = filtered(by: choice)
            if songs.isEmpty, !library.isLoading {
                Text(library.songs.isEmpty
                     ? "곡 목록이 비어 있습니다. ＋ 「곡 가져오기」로 블로그 글, 순서 기록, 보관 재생목록에서 가져오거나, 시트에 직접 적으세요."
                     : "이 조건에 맞는 곡이 없습니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(songs) { song in row(song) }
        }
        .listStyle(.plain)
        .overlay { if library.isLoading && library.songs.isEmpty { ProgressView() } }
    }

    @ViewBuilder
    private var status: some View {
        if let failure = library.failure {
            Label(failure, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.orange)
        }
        if library.isKeptCopy, let at = library.readAt {
            Text("저장해 둔 목록 · \(at.formatted(.relative(presentation: .named)))에 읽음")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if unlisted > 0, !library.isKeptCopy {
            Button { importing = .history } label: {
                Label("순서에는 있고 곡 목록에 없는 곡 \(unlisted)곡 — 가져오기", systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
            }
        }
        if !library.problems.isEmpty {
            DisclosureGroup("확인할 것 \(library.problems.count)개") {
                ForEach(library.problems, id: \.self) { Text($0).font(.footnote) }
            }
            .font(.footnote)
            .foregroundStyle(.orange)
        }
    }

    private func row(_ song: SongLibrary.Song) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if choice == .all || choice == .unknown || song.songKey == nil {
                Text(song.songKey?.name ?? (song.key.isEmpty ? "–" : song.key))
                    .font(.callout.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .frame(minWidth: 34, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.body.weight(.semibold)).lineLimit(1)
                let played = playedKey(song)
                let details = [song.artist, song.pace?.rawValue ?? "", played.map { "우리는 \($0)" } ?? ""]
                    .filter { !$0.isEmpty } + song.tags.map { "#\($0)" }
                if !details.isEmpty {
                    Text(details.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if song.videoId != nil {
                Image(systemName: "play.rectangle").foregroundStyle(.secondary).font(.caption)
            }
            actions(song)
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = song }
    }

    /// The key the team last played it in, when that is not its 원키.
    private func playedKey(_ song: SongLibrary.Song) -> String? {
        guard let played = team.lastKey(videoId: song.videoId, title: song.title, before: Date()),
              SongKey(played) != song.songKey else { return nil }
        return played
    }

    private func actions(_ song: SongLibrary.Song) -> some View {
        Menu {
            if let id = song.videoId {
                Button {
                    host.play(queue: [PlayableVideo(id: id, title: song.title, channelTitle: song.artist.isEmpty ? nil : song.artist,
                                                    durationSeconds: nil, publishedAt: nil, viewCount: nil, channelId: nil)],
                              startIndex: 0, purpose: .worship)
                } label: { Label("듣기", systemImage: "play.fill") }
            } else if let onSearch {
                Button {
                    dismiss()
                    onSearch(song.title)
                } label: { Label("찬양 탭에서 찾기", systemImage: "magnifyingglass") }
            }
            AddToServiceMenu(title: song.title, videoId: song.videoId,
                             key: playedKey(song) ?? (song.key.isEmpty ? nil : song.key)) {
                Label("콘티에 추가", systemImage: "text.badge.plus")
            }
            Button { editing = song } label: { Label("원키 · 빠르기 · 태그 고치기", systemImage: "pencil") }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
        }
        .buttonStyle(.borderless)
    }

    // MARK: - Not connected

    private var connect: some View {
        Form {
            Section {
                Text("곡과 원키·빠르기·태그를 적어 두는 팀 공용 Google 시트입니다. 예배 준비 시트와 따로 있고, 랩탑에서 시트에 바로 적어도 앱에 들어옵니다.")
                    .font(.callout)
                Button {
                    library.configure(auth: auth, planning: planning)
                    Task { _ = await library.createSheet() }
                } label: {
                    HStack {
                        Label("곡 목록 시트 만들기", systemImage: "plus.rectangle.on.rectangle")
                        Spacer()
                        if library.isWriting { ProgressView() }
                    }
                }
                .disabled(library.isWriting || !(auth.isSignedIn || planning.isSignedIn))
            } footer: {
                Text(planning.isSignedIn
                     ? "교회 계정(\(planning.email ?? ""))의 Drive에 만들어집니다. 만든 뒤 시트를 열어 팀과 공유하세요."
                     : auth.isSignedIn ? "로그인한 계정의 Drive에 만들어집니다. 만든 뒤 시트를 열어 팀과 공유하세요."
                                       : "로그인하면 시트를 만들 수 있습니다.")
            }
            Section("이미 있는 시트") {
                TextField("시트 링크 붙여넣기", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("연결") {
                    library.configure(auth: auth, planning: planning)
                    Task { await library.connect(TeamAccess.sheetId(from: link)) }
                }
                .disabled(TeamAccess.sheetId(from: link) == nil)
            }
            if let failure = library.failure {
                Section { Text(failure).font(.footnote).foregroundStyle(.orange) }
            }
        }
    }
}

/// One song's 원키, 빠르기, 태그, 아티스트, 메모 — written on 「저장」.
struct SongLibraryEditSheet: View {
    @ObservedObject var library: SongLibraryStore
    let original: SongLibrary.Song
    @State private var song: SongLibrary.Song
    @State private var tags: String
    @Environment(\.dismiss) private var dismiss

    /// `proposing`: themes the app read for the song, set in the tag field
    /// beside the ones it has — confirmed by 저장, dropped by deleting them.
    init(library: SongLibraryStore, original: SongLibrary.Song, proposing: [String] = []) {
        self.library = library
        self.original = original
        _song = State(initialValue: original)
        let proposed = proposing.filter { name in !original.tags.contains { SongThemes.theme(forTag: $0)?.name == name || $0 == name } }
        _tags = State(initialValue: (original.tags + proposed).joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("곡", text: $song.title)
                    TextField("아티스트", text: $song.artist)
                }
                Section {
                    Picker("원키", selection: $song.key) {
                        Text("모름").tag("")
                        if !song.key.isEmpty, !SongKey.all.map(\.name).contains(song.key) {
                            Text(song.key).tag(song.key)
                        }
                        ForEach(SongKey.all, id: \.self) { Text($0.name).tag($0.name) }
                    }
                    Picker("빠르기", selection: $song.tempo) {
                        Text("—").tag("")
                        if !song.tempo.isEmpty, Tempo(song.tempo) == nil { Text(song.tempo).tag(song.tempo) }
                        ForEach(Tempo.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    TextField("태그 (쉼표로)", text: $tags)
                }
                Section("메모") {
                    TextField("메모", text: $song.memo, axis: .vertical)
                }
                if let failure = library.failure {
                    Section { Text(failure).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .navigationTitle(original.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(library.isWriting ? "저장 중…" : "저장") {
                        var edited = song
                        edited.tags = SongLibrary.tags(tags)
                        Task { if await library.save(edited, was: original) { dismiss() } }
                    }
                    .disabled(library.isWriting || song.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
