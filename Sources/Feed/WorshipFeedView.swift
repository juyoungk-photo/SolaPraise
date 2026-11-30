//
//  WorshipFeedView.swift
//  SolaPraise
//
//  Purpose 1: worship music — scoped feed, budgeted search, curation.
//
//  Two search modes, deliberately unequal:
//    • Typing filters what is already cached — your channels and saved
//      topics — free, instant, no network.
//    • YouTube 전체 검색 costs 100 units: pressing return, or the button
//      under your own results, with the day's remaining searches on it.
//      Once it has run, its results replace the button — the button sitting
//      above results it had already fetched read as "these are not the
//      results yet".
//

import SwiftUI
import SwiftData

struct WorshipFeedView: View {

    /// Acted on, not drawn — see Unobserved.
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: GoogleAuthManager
    /// For clients; the counts shown observe it themselves (QuotaCount).
    @Environment(\.quotaLedger) private var quota: QuotaLedger!
    @EnvironmentObject private var team: TeamStore
    @StateObject private var feed = FeedStore()
    /// The tab by song rather than by upload — 주제, 키, 빠르기, 자리, 팀
    /// 기억, 지도 (SongIndex). 최신 is the feed as it was.
    ///
    /// Kept as last chosen — `@Kept`, not `@AppStorage`: that draws the
    /// whole tab again whenever anything at all is written to the defaults,
    /// and the quota ledger writes there at every API call. Seventy-four of
    /// eighty-nine drawings through one refresh were for that (2026-11-27;
    /// KeptDefault).
    ///
    /// Until one is chosen, 「CCC 예배」 (Lens.opening; user, 2026-11-28) —
    /// it was 최신, where the team's 콘티 playlist is not.
    @Kept("worship.lens") private var lens: SongIndex.Built.Lens = .opening
    @ObservedObject private var songIndex = SongIndexStore.shared
    /// Per lens, the theme or key chosen from its chips (ShelfPicker).
    @State private var shelfPicks: [String: String] = [:]
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ObservedObject private var notes = SongNoteStore.shared
    @ObservedObject private var draft = SongDraft.shared
    @State private var openedSong: SongIndex.Entry?
    @State private var showsFlow = false
    /// A hymn the index does not have, picked in the 찬송가 lens.
    @State private var catalogHymn: SongCatalog.Song?

    @Query(sort: [SortDescriptor(\Channel.sortOrder), SortDescriptor(\Channel.addedAt)])
    private var allChannels: [Channel]

    @Query(sort: [SortDescriptor(\TopicSearch.sortOrder), SortDescriptor(\TopicSearch.createdAt)])
    private var topics: [TopicSearch]

    // No `@Query` of every cached video here. The store reads such a list
    // again after each save, and a feed coming in saves channel by channel:
    // thousands of rows, dozens of times, while the tab opened. Each use
    // asks the store for what it needs instead (WorshipVideos).

    /// Long-form sets kept at the top. Excluded from the feed below so they
    /// are not listed twice.
    ///
    /// Asked of the store, not picked out of every cached video — thousands
    /// gone through each time the page was drawn, for the two or three that
    /// are pinned. And what draws the page again when the store is saved
    /// to: the list below is asked for as the page is drawn.
    @Query(filter: #Predicate<CachedVideo> { $0.isPinned },
           sort: [SortDescriptor(\CachedVideo.publishedAt, order: .reverse)])
    private var pinnedVideos: [CachedVideo]

    @State private var searchText = ""
    /// What completion draws from, built once per change of what it is
    /// built from — reading song titles out of video titles is not free.
    @State private var completionPool: [SongCompletion.Candidate] = []
    /// The pool's songs by their letters, to know when a song is reached.
    @State private var completionTitles: Set<String> = []
    @StateObject private var history = SearchHistory.shared("worship")
    /// Nil means every whitelisted channel.
    @State private var channelFilter: String?
    /// A saved topic's query, narrowing the feed to titles that have it.
    @State private var topicFilter: String?
    @State private var showAddPlaylist = false
    /// 예배별 찬양 past its first few (serviceSetList).
    @State private var showsAllSets = false
    /// 예배 실황 past its first few (recordingList).
    @State private var showsAllRecordings = false
    /// The church's streams, each with the hour it went up (예배 실황).
    @ObservedObject private var recordingStore = ServiceRecordingStore.shared
    @State private var showSettle = false

    @Query(sort: [SortDescriptor(\CachedPlaylist.title)])
    private var allPlaylists: [CachedPlaylist]

    @Query private var savedSongs: [SavedSong]

    /// Videos this app has already produced a chart from.
    private var sheetedVideoIds: Set<String> {
        Set(savedSongs.compactMap(\.videoId))
    }
    @State private var remoteResults: [YTSearchResult] = []
    /// The query `remoteResults` answer. Typing on makes them another
    /// query's results, and they are hidden until searched again.
    @State private var remoteQuery: String?
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var showSettings = false
    @State private var showAddTopic = false
    @State private var addTarget: PlayableVideo?
    /// 곡 by default — the tab is for finding a song to sing; a three-hour
    /// set and a 20-second clip are a choice away. Kept as last chosen.
    /// (`@Kept`, as `lens` is.)
    @Kept("worship.length") private var length: WorshipLength = .song
    /// videoId → (duration, views), filled by one videos.list after a search.
    @State private var resultDetail: [String: (Int?, Int?)] = [:]
    /// videoId → the key a result's title or description states.
    @State private var resultKeys: [String: SongKey] = [:]
    /// Searches the index has taken in this session — rebuilds it.
    @State private var searchedCount = 0
    /// `searchTitles`, kept between letters. A box the page does not watch:
    /// filling it while drawing draws nothing again.
    @State private var searchKept = SearchKept()
    /// `browseVideos`, kept between saves; a box like `searchKept`.
    @State private var browseKept = BrowseKept()

    private final class BrowseKept {
        struct Key: Equatable {
            var scope: WorshipVideos.Browse
            var saves: Int
            var count: Int
            var pinned: [String]
        }
        var key: Key?
        var videos: [CachedVideo] = []
        // Listening before anything is kept: a save not heard would
        // leave what was kept standing.
        init() { WorshipVideos.watchSaves() }
    }

    private final class SearchKept {
        var count = -1
        var channels: Set<String> = []
        var titles: [WorshipVideos.Title] = []
    }

    private var channels: [Channel] {
        allChannels.filter { $0.purposeRaw == Purpose.worship.rawValue }
    }

    var body: some View {
        NavigationStack {
            content
                .bottomChrome()
                .navigationTitle("찬양")
            .navigationBarTitleDisplayMode(.inline)
                // The bar, the search field and the pinned lens row are one
                // block the page goes under: the bar in the page's own
                // colour always, not grey over a black lens row once
                // something scrolls (WorshipFilterRow has the edge).
                .toolbarBackground(Color(.systemBackground), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar { toolbarContent }
                // .navigationBarDrawer(.always) keeps the field pinned; the
                // default placement lets it scroll away, so it vanished as
                // soon as you moved down to a channel.
                .appSearchable(
                    text: $searchText,
                    prompt: "찬양·곡 검색",
                    drawer: true,
                    suggestions: suggestions,
                    onSubmit: { Task { await runRemoteSearch() } }
                )
                .task(id: poolKey) {
                    guard await settled(0.3) else { return }
                    buildCompletionPool()
                }
                .onChange(of: searchText) { _, newValue in
                    if newValue.isEmpty { remoteResults = []; searchError = nil }
                }
                .sheet(isPresented: $showSettings) { SettingsView() }
                .sheet(isPresented: $showAddTopic) { AddTopicSheet() }
                .sheet(isPresented: $showAddPlaylist) { AddPlaylistSheet(purpose: .worship) }
                .sheet(isPresented: $showSettle) { SongSettleSheet() }
                .sheet(item: $addTarget) { AddToPlaylistSheet(video: $0) }
                .sheet(item: $openedSong) {
                    // iPad: a window over the tab rather than the whole
                    // page (user, 2026-11-19: the smaller window feels
                    // natural), wide enough for the four ways in one row
                    // and taller than the form sheet (user, 2026-11-20).
                    SongPageView(start: $0.id).widerFormOnIPad(width: 760, height: 960)
                }
                .sheet(isPresented: $showsFlow) { SongFlowView() }
                .sheet(item: $catalogHymn) { song in
                    SongCatalogSheet(title: song.title, songID: song.id) { video, title in
                        // Closed first: the player is under the sheet.
                        catalogHymn = nil
                        host.play(queue: [songIndex.playable(video, title: title)], startIndex: 0, purpose: .worship)
                    }
                }
                .task { await refreshIfNeeded() }
                // 예배 실황: read when 「CCC 예배」 is the lens, an hour
                // apart at the most (ServiceRecordingStore).
                .task(id: recordingsKey) { await readRecordings() }
                .task(id: indexKey) {
                    // The first ask at once; one that comes while an index
                    // is being built waits for the asks to stop — it would
                    // wait its turn in the store anyway, having read every
                    // video to ask.
                    if songIndex.isBuilding {
                        guard await settled(1) else { return }
                    }
                    updateSongIndex()
                }
                // The team's 곡 정보 (the sheet's hidden 곡정보 tab), read once
                // the team is, and again when who this is changes.
                .task(id: "\(team.services.count)|\(team.isSignedUpMember)") {
                    notes.configure(team: team)
                    await notes.refresh()
                }
                #if DEBUG
                // -uiTestOpenSong: the first song with videos opens in its
                // 별자리 once the index is built; -uiTestNote opens its note.
                .onChange(of: songIndex.isBuilding) { _, building in
                    guard !building, openedSong == nil, DebugHarness.args.contains("-uiTestOpenSong") else { return }
                    // The song the most other teams' sets have: its page shows the most.
                    let built = songIndex.built
                    openedSong = built.entries.max { (built.setsWith[$0.id]?.count ?? 0) < (built.setsWith[$1.id]?.count ?? 0) }
                }
                #endif
                // A device left on a lens that is down (빠르기, 자리) opens
                // where a new one does: there is no chip to leave it by.
                // However the lens came to be one — stored, or asked for
                // at launch.
                .onChange(of: lens, initial: true) { _, now in
                    if !SongIndex.Built.Lens.shown.contains(now) { lens = .opening }
                }
                #if DEBUG
                .onAppear {
                    if let query = DebugHarness.searchQuery { searchText = query }
                    // -uiTestLens 찬송가: that lens.
                    if let i = DebugHarness.args.firstIndex(of: "-uiTestLens"), i + 1 < DebugHarness.args.count,
                       let chosen = SongIndex.Built.Lens(rawValue: DebugHarness.args[i + 1]) { lens = chosen }
                    // -uiTestSongMap: the 카탈로그 lens (Song Map's place).
                    if DebugHarness.args.contains("-uiTestSongMap") { lens = .catalog }
                    // -uiTestPlayWeek 2: 이번 주 찬양 from its second song.
                    if let from = DebugHarness.playsWeekFrom {
                        Task {
                            try? await Task.sleep(for: .seconds(4))
                            if let next = nextSet { playSet(next.songs, from: from - 1) }
                        }
                    }
                    // -uiTestPlayDraft: 담아 둔 곡 이어 듣기, as its bar plays it.
                    if DebugHarness.playsDraft {
                        Task {
                            try? await Task.sleep(for: .seconds(6))
                            playDraft(draft.entries(in: songIndex.built))
                        }
                    }
                    // -uiTestSettle: 「주제·빠르기 정하기」 open.
                    if DebugHarness.args.contains("-uiTestSettle") { showSettle = true }
                }
                #endif
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            // The leader's word on many songs at once: 빠르기 and 주제.
            // 「What else is in G?」 is the 키 lens.
            // Not the metronome: at toolbar size it read as a warning sign.
            // Only for the signed up: it writes the team's 곡 정보.
            if team.isSignedUpMember {
                Button { showSettle = true } label: {
                    Image(systemName: "checklist")
                }
                .accessibilityLabel("주제·빠르기 정하기")
            }

            Button { showAddPlaylist = true } label: {
                Image(systemName: "text.badge.plus")
            }
            .accessibilityLabel("재생목록 추가")

            Button { showSettings = true } label: { Image(systemName: "gearshape") }
                .accessibilityLabel("설정")
        }
        ToolbarItem(placement: .topBarLeading) {
            // Compact + fixedSize: the full "100/100" form gets truncated to
            // "100/…" beside a large navigation title.
            QuotaCount { quota in
                Label("\(quota.searchesRemaining)", systemImage: "magnifyingglass")
                    // Toolbars default Labels to icon-only, which hides the count.
                    .labelStyle(.titleAndIcon)
                    .font(.dense(.caption).monospacedDigit())
                    .foregroundStyle(quota.canSearch ? Color.secondary : Color.orange)
                    .fixedSize()
                    .accessibilityLabel("\(quota.searchesRemaining) of \(QuotaLedger.dailySearchLimit) searches left today")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if MacSupport.usesOwnSearchField {
            // Under the Mac's own field the browsing page stays, hidden, while
            // the results lie over it. Swapped for them, its scroll view going
            // took the keyboard with it: the first letter of a search was the
            // only one typed. `.searchable` keeps its focus through the swap.
            ZStack {
                browseScroll
                    .opacity(searchText.isEmpty ? 1 : 0)
                    .allowsHitTesting(searchText.isEmpty)
                    .accessibilityHidden(!searchText.isEmpty)
                if !searchText.isEmpty { searchScroll.feedRefreshable { await pulled() } }
            }
        } else if searchText.isEmpty {
            browseScroll
        } else {
            searchScroll.feedRefreshable { await pulled() }
        }
    }

    // MARK: - Completion

    /// As a title is typed, the songs it can be — the team's first, with
    /// when it was last sung (SongCompletion). Nothing typed: the searches
    /// made before. A song reached is not completed again, so the results
    /// below are not covered by a list of longer titles.
    private var suggestions: [SearchSuggestion] {
        if trimmedSearch.isEmpty {
            return history.entries.map { SearchSuggestion(text: $0, symbol: "clock.arrow.circlepath") }
        }
        guard !completionTitles.contains(String(String.UnicodeScalarView(SongCompletion.letters(trimmedSearch)))) else {
            return []
        }
        return SongCompletion.suggest(trimmedSearch, from: completionPool).map {
            SearchSuggestion(text: $0.text, symbol: Self.symbol($0.source), detail: $0.detail)
        }
    }

    private static func symbol(_ source: SongCompletion.Source) -> String {
        switch source {
        case .team:    return "music.note.list"
        case .chosen:  return "checkmark.seal"
        case .history: return "clock.arrow.circlepath"
        case .song:    return "music.note"
        case .video:   return "play.rectangle"
        }
    }

    /// How many videos the store holds: what is built from all of them is
    /// built again when this changes. The store counts; no row is read.
    private var videoCount: Int { WorshipVideos.count(in: modelContext) }

    private var poolKey: String {
        "\(videoCount)|\(team.songs.count)|\(team.services.count)|\(history.entries.count)|\(songIndex.built.stamp)"
    }

    /// A moment for the asks to stop, for what is built from every video: a
    /// feed coming in changes the count channel by channel, and each change
    /// asked for the whole of it again, on the main thread. A newer ask
    /// cancels the wait. False when it gave way.
    private func settled(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    private func buildCompletionPool() {
        var pool: [SongCompletion.Candidate] = []
        // The team's songs: the latest Sunday each was sung, its key, and
        // how often — a song sung ten times is the likelier one.
        // Every 순서, as the song index reads them (SongIndexStore.services):
        // rehearsals left out, so a rehearsed song is not counted twice,
        // and a service with an empty 순서 does not hide the Songs tab's.
        var sung: [String: (title: String, day: Date, key: String?, count: Int)] = [:]
        for service in SongIndexStore.services(team) {
            let day = Calendar.current.startOfDay(for: service.date)
            for song in service.songs {
                let title = PlanSongTitle.split(song.title).title
                let id = String(String.UnicodeScalarView(SongCompletion.letters(title)))
                guard !id.isEmpty else { continue }
                var entry = sung[id] ?? (title, day, song.key, 0)
                entry.count += 1
                // The last time it was sung; a coming service only when it
                // has not been sung yet.
                let today = Calendar.current.startOfDay(for: Date())
                let better = entry.day > today ? (day <= today || day < entry.day) : (day <= today && day >= entry.day)
                if better { entry.day = day; entry.key = song.key ?? entry.key }
                sung[id] = entry
            }
        }
        let calendar = Calendar.current
        for entry in sung.values {
            let date = calendar.dateComponents([.month, .day], from: entry.day)
            let detail = ["\(date.month ?? 0)/\(date.day ?? 0)", entry.key].compactMap { $0 }.joined(separator: " · ")
            pool.append(.init(text: entry.title, source: .team, detail: detail, weight: entry.count * 5))
        }
        pool += SongTitleChoices.all.map { .init(text: $0, source: .chosen) }
        pool += history.entries.enumerated().map { index, query in
            .init(text: query, source: .history, weight: (history.entries.count - index) * 3)
        }
        // The index's songs — every one a search would show as a card,
        // the catalog's videos' among them: the more videos, the likelier.
        // A song the team has sung is already above, under its own title.
        for entry in songIndex.built.entries where !entry.videos.isEmpty && entry.title.count <= 40 {
            pool.append(.init(text: entry.title, source: .song,
                              detail: [entry.key?.name, "영상 \(entry.videos.count)"].compactMap { $0 }.joined(separator: " · "),
                              weight: min(entry.videos.count * 3, 45)))
        }
        var seen = Set<String>()
        let chosen = SongTitleChoices.read()
        for video in WorshipVideos.all(channels: worshipChannelIds, limit: 500, in: modelContext) {
            let title = chosen.title(for: video.videoId)
                ?? PlanSongTitle.split(video.title, channel: video.channelTitle).title
            guard title.count <= 40, seen.insert(title).inserted else { continue }
            pool.append(.init(text: title, source: .video))
        }
        completionPool = pool
        completionTitles = Set(pool.filter { $0.source != .history }
            .map { String(String.UnicodeScalarView(SongCompletion.letters($0.text))) })
    }

    // MARK: - This week

    /// The team's next service with songs to play — its songs in order.
    private var nextSet: (service: TeamService, songs: [PlanItem])? {
        for service in team.services.filter({ !$0.isPast }).sorted(by: { $0.date < $1.date }) {
            let songs = team.plan(for: service).filter { $0.kind == .song && $0.videoId != nil }
            if !songs.isEmpty { return (service, songs) }
        }
        return nil
    }

    /// 이번 주 찬양: what the team is singing next, a tap from listening —
    /// the set to learn, at the top of the tab you open to listen.
    ///
    /// WHY HERE: the songs were only reachable from 예배 준비, three taps
    /// down a schedule, so the week's 찬양 was the thing the 찬양 tab
    /// could not play.
    @ViewBuilder
    private var thisWeek: some View {
        if let next = nextSet {
            VStack(alignment: .leading, spacing: 8) {
                Button { playSet(next.songs, from: 0) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "music.note.list")
                            .font(.dense(.caption))
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("이번 주 찬양")
                                .font(.dense(.subheadline).weight(.semibold))
                                .foregroundStyle(Color.primary)
                            Text(RosterMessage.day(next.service.date) + " " + next.service.title
                                 + " · \(next.songs.count)곡")
                                .font(.dense(.caption))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.tint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("이번 주 찬양 이어 듣기")

                // Each song, in order: one starts the set from there.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(next.songs.enumerated()), id: \.offset) { index, song in
                            Button { playSet(next.songs, from: index) } label: {
                                HStack(spacing: 5) {
                                    Text("\(index + 1)")
                                        .font(.dense(.caption2).monospacedDigit().weight(.bold))
                                        .foregroundStyle(.tint)
                                    Text(PlanSongTitle.split(song.title).title)
                                        .font(.dense(.caption))
                                        .lineLimit(1)
                                    if let key = song.key, !key.isEmpty {
                                        Text(key)
                                            .font(.dense(.caption2).weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.10)))
            .padding(.horizontal, 16)
        }
    }

    /// A worship playlist: plays on tap; its invite, pin and move on a long
    /// press.
    private func playlistRow(_ playlist: CachedPlaylist) -> some View {
        Button {
            Task { await playPlaylist(playlist) }
        } label: {
            PlaylistBar(playlist: playlist)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let invite = playlist.inviteURL {
                // The invite, not the plain link: a teammate needs the
                // token to join as a collaborator, not just to read.
                ShareLink(item: invite) {
                    Label("팀원 초대 링크 공유", systemImage: "person.2.badge.plus")
                }
            }
            PlaylistPinButton(playlist: playlist, purpose: .worship) {
                try? modelContext.save()
            }
            PlaylistMoveButton(playlist: playlist, to: .word) {
                try? modelContext.save()
            }
        }
    }

    /// 이번 주 찬양, and in 「CCC 예배」 the bar that plays everything the
    /// team has sung, straight under it (user, 2026-11-29: 「부른 찬양
    /// 이어듣기를 이번 주 찬양 밑으로」): what is coming, then what has
    /// been — the two things to listen to, before anything to choose from.
    /// The bar was the last row of the lens's head, under the playlists
    /// and five services.
    @ViewBuilder
    private var weekHead: some View {
        let queue = lens == .memory ? sungQueue : []
        if nextSet != nil || !queue.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                thisWeek
                if !queue.isEmpty {
                    Button {
                        host.play(queue: queue, startIndex: 0, purpose: .worship, curated: true)
                    } label: {
                        LatestPlayBar(count: queue.count, title: "부른 찬양 이어 듣기",
                                      order: "최근 예배부터, 부른 순서대로")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    /// Every song the team sang as one queue: the latest service's first,
    /// each service's in the order sung (SongIndex.Built.everSung) — each
    /// song's first version, the feed's or a team's.
    private var sungQueue: [PlayableVideo] {
        songIndex.built.everSung().compactMap { entry in
            songIndex.versions(entry).first.map { songIndex.playable($0.id, title: entry.title) }
        }
    }

    /// 「CCC 예배」's head: each service's 찬양 and each service's 실황 —
    /// side by side where there is the width, one under the other on a
    /// phone — and under them the worship playlists the team keeps.
    ///
    /// The playlists were over everything (user, 2026-11-28). They are
    /// under now (user, 2026-11-29): the 콘티 playlist is 이번 주 찬양
    /// again, the kept one is 부른 찬양 이어 듣기 again, and the church's
    /// Live playlist is the 실황 list without the hour each service
    /// begins. Still here — they are what plays on YouTube itself, and
    /// the Live playlist reaches back further than the 실황 list does.
    @ViewBuilder
    private var sungHead: some View {
        let sets = serviceSets
        let live = recordingRows
        VStack(alignment: .leading, spacing: 14) {
            // LAYOUT ONLY: both lists are on both devices.
            if sizeClass == .regular, !sets.isEmpty, !live.isEmpty {
                HStack(alignment: .top, spacing: 28) {
                    serviceSetList(sets).frame(maxWidth: .infinity, alignment: .topLeading)
                    recordingList(live).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                serviceSetList(sets)
                recordingList(live)
            }
            playlistList
        }
        .padding(.horizontal, 16)
    }

    private func headLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.dense(.footnote).weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 8)
    }

    /// The worship playlists, the team's 콘티 playlist first
    /// (pinnedPlaylists): two to a row where there is the width.
    @ViewBuilder
    private var playlistList: some View {
        let lists = pinnedPlaylists
        if !lists.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                headLabel("재생목록", "list.bullet")
                if sizeClass == .regular {
                    ForEach(Array(stride(from: 0, to: lists.count, by: 2)), id: \.self) { at in
                        HStack(alignment: .top, spacing: 28) {
                            playlistRow(lists[at]).frame(maxWidth: .infinity)
                            if at + 1 < lists.count {
                                playlistRow(lists[at + 1]).frame(maxWidth: .infinity)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                } else {
                    ForEach(lists) { playlist in playlistRow(playlist) }
                }
            }
        }
    }

    /// Each service's 찬양 as a set to play — the coming ones soonest
    /// first, then those held, latest first. Not the one 「이번 주 찬양」
    /// shows over the lenses: that is the same set, a row higher.
    private var serviceSets: [(service: TeamService, songs: [PlanItem])] {
        let shown = nextSet?.service
        func set(_ service: TeamService) -> (service: TeamService, songs: [PlanItem])? {
            guard service != shown else { return nil }
            let songs = team.plan(for: service).filter { $0.kind == .song && $0.videoId != nil }
            return songs.isEmpty ? nil : (service, songs)
        }
        return team.services.filter { !$0.isPast }.sorted { $0.date < $1.date }.compactMap(set)
            + team.services.filter(\.isPast).sorted { $0.date > $1.date }.compactMap(set)
    }

    /// How many services' sets show before 「더 보기」.
    private static let setsShown = 5

    /// 예배별 찬양: a service's songs in the order of its 순서, as one
    /// queue — the app's own playlist of that service, each song from
    /// where its link begins. Nothing on YouTube: it is the 순서 itself,
    /// so a song moved or changed there is moved or changed here.
    ///
    /// WHY HERE: a service's set could be played from the 예배 tab, a
    /// service at a time, and only the coming one from this tab (이번 주
    /// 찬양); what was sung three Sundays ago was not in the tab one opens
    /// to listen (user, 2026-11-28).
    @ViewBuilder
    private func serviceSetList(_ sets: [(service: TeamService, songs: [PlanItem])]) -> some View {
        if !sets.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                headLabel("예배별 찬양", "calendar")
                ForEach(showsAllSets ? sets : Array(sets.prefix(Self.setsShown)), id: \.service) { set in
                    Button { playSet(set.songs, from: 0) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "music.note.list")
                                .font(.dense(.caption))
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(RosterMessage.day(set.service.date) + " " + set.service.title)
                                    .font(.dense(.subheadline))
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Text(set.songs.map { PlanSongTitle.split($0.title).title }.joined(separator: " · "))
                                    .font(.dense(.caption2))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text("\(set.songs.count)")
                                .font(.dense(.caption).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Image(systemName: "play.circle.fill")
                                .font(.dense(.body))
                                .foregroundStyle(.tint)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(RosterMessage.day(set.service.date)) \(set.service.title) 찬양 \(set.songs.count)곡 이어 듣기")
                }
                if sets.count > Self.setsShown {
                    Button(showsAllSets ? "접기" : "예배 \(sets.count - Self.setsShown)개 더 보기") {
                        showsAllSets.toggle()
                    }
                    .font(.dense(.caption).weight(.medium))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - 예배 실황

    /// One service's recording, as its row shows it.
    private struct RecordingRow: Identifiable {
        let recording: ServiceRecording
        /// The service it is the recording of; nil where no service is
        /// known (signed out) and the streams are listed as they are.
        let service: TeamService?
        /// Where it plays from, in seconds; 0 for the start.
        let start: Int
        /// `start` is a place someone marked (「여기부터」), not the clock's.
        let marked: Bool
        var id: String { recording.id }
    }

    /// The church's Live playlists put in 찬양: whose streams the 실황 are.
    private var livePlaylists: [CachedPlaylist] {
        allPlaylists.filter {
            $0.purposeRaw == Purpose.worship.rawValue && ServiceRecordings.isLivePlaylist($0.playlistId)
        }
    }

    private var recordingsKey: String {
        lens == .memory ? livePlaylists.map(\.playlistId).sorted().joined(separator: ",") : ""
    }

    private func readRecordings(force: Bool = false) async {
        guard lens == .memory, auth.canReadYouTube else { return }
        await recordingStore.refresh(playlists: livePlaylists.map(\.playlistId),
                                     client: AppServices.client(auth: auth, quota: quota), force: force)
    }

    /// Each service the team has held and its recording, the latest first
    /// (ServiceRecordings.matches): from the place someone marked, else
    /// from the service's hour by the clock.
    ///
    /// With no service known — signed out, the sheet not read — the
    /// streams the playlist is pinned for, by its own title filter, from
    /// their start: there is no hour to count from.
    private var recordingRows: [RecordingRow] {
        let all = recordingStore.recordings
        guard !all.isEmpty else { return [] }
        let marks = recordingStore.marks
        func row(_ recording: ServiceRecording, _ service: TeamService?, _ start: Int) -> RecordingRow {
            let mark = recording.isLive ? nil : marks[recording.id]
            return RecordingRow(recording: recording, service: service, start: mark ?? start, marked: mark != nil)
        }
        let services = team.services.filter { !$0.isRehearsal }
        guard !services.isEmpty else {
            let filters = livePlaylists.compactMap(\.titleFilter).filter { !$0.isEmpty }
            return all.filter { recording in
                (recording.isLive || (recording.duration ?? 0) >= ServiceRecordings.shortest)
                    && (filters.isEmpty || filters.contains { recording.title.contains($0) })
            }.map { row($0, nil, 0) }
        }
        // Only the services the list reaches back to: each one's 순서 is
        // read for what comes before its first song.
        let reach = (all.last?.startedAt ?? Date()).addingTimeInterval(-ServiceRecordings.earliest)
        let now = Date()
        let byId = Dictionary(services.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let held = services.compactMap { service -> ServiceRecordings.Held? in
            let start = service.start()
            guard start <= now, start >= reach else { return nil }
            let before = team.plan(for: service).prefix { $0.kind != .song }
            return .init(id: service.id, start: start, lead: before.compactMap(\.minutes).reduce(0, +))
        }
        return ServiceRecordings.matches(held, recordings: all, now: now).map {
            row($0.recording, byId[$0.id], $0.start)
        }
    }

    /// How many recordings show before 「더 보기」: a row is taller than a
    /// set's, and on a phone the songs sung are under this list.
    private var recordingsShown: Int { sizeClass == .regular ? 4 : 3 }

    /// 예배 실황: each service as it was held — the church's stream of it,
    /// by its picture — from where the service begins, not from the
    /// broadcast test before it (user, 2026-11-29).
    ///
    /// Beside 예배별 찬양, not in its rows: that list is the songs as they
    /// were chosen, each in the recording the team learnt it from; this
    /// one is how the team played them.
    @ViewBuilder
    private func recordingList(_ rows: [RecordingRow]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                headLabel("예배 실황", "video")
                ForEach(showsAllRecordings ? rows : Array(rows.prefix(recordingsShown))) { row in
                    Button { play(row, from: row.start) } label: { recordingBar(row) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if row.start > 0 {
                                Button { play(row, from: 0) } label: {
                                    Label("방송 처음부터", systemImage: "backward.end")
                                }
                            }
                            if row.marked {
                                Button(role: .destructive) {
                                    recordingStore.mark(nil, video: row.id)
                                } label: {
                                    Label("찬양 시작 표시 지우기", systemImage: "flag.slash")
                                }
                            }
                        }
                        .accessibilityLabel(recordingSpoken(row))
                }
                if rows.count > recordingsShown {
                    Button(showsAllRecordings ? "접기" : "실황 \(rows.count - recordingsShown)개 더 보기") {
                        showsAllRecordings.toggle()
                    }
                    .font(.dense(.caption).weight(.medium))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                }
                // Said once, and only while some row is by the clock: how
                // to make it the first song's place.
                if rows.contains(where: { !$0.marked && $0.start > 0 }) {
                    Text("「예배 시각」은 방송이 켜진 시각으로 계산한 자리입니다. 찬양이 시작되는 곳에서 플레이어의 「여기부터」를 누르면 다음부터 그 자리에서 시작합니다.")
                        .font(.dense(.caption2))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private func recordingBar(_ row: RecordingRow) -> some View {
        HStack(spacing: 10) {
            Thumbnail(url: row.recording.thumbnailURL, width: 96, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                if let service = row.service {
                    Text(RosterMessage.day(service.date) + " " + service.title)
                        .font(.dense(.subheadline))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                Text(row.recording.title.replacingOccurrences(of: "\n", with: " "))
                    .font(.dense(row.service == nil ? .footnote : .caption2))
                    .foregroundStyle(row.service == nil ? Color.primary : Color.secondary)
                    .lineLimit(row.service == nil ? 2 : 1)
                HStack(spacing: 4) {
                    if row.recording.isLive {
                        Text("● 실황 중").foregroundStyle(.red)
                    } else {
                        if row.start > 0 {
                            Image(systemName: row.marked ? "flag.fill" : "clock")
                            Text("\(row.marked ? "찬양" : "예배 시각") \(YouTubeID.clockText(row.start))부터")
                        }
                        if let duration = row.recording.duration, duration > 0 {
                            if row.start > 0 { Text("·") }
                            Text(YouTubeID.clockText(duration)).monospacedDigit()
                        }
                    }
                }
                .font(.dense(.caption2).weight(row.marked ? .semibold : .regular))
                .foregroundStyle(row.marked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle.fill")
                .font(.dense(.body))
                .foregroundStyle(.tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private func recordingSpoken(_ row: RecordingRow) -> String {
        let name = row.service.map { RosterMessage.day($0.date) + " " + $0.title } ?? row.recording.title
        guard row.start > 0, !row.recording.isLive else { return "\(name) 실황 보기" }
        return "\(name) 실황, \(row.marked ? "찬양" : "예배 시각") \(YouTubeID.clockText(row.start))부터 보기"
    }

    /// The recording alone, from `start`: the service goes on into its
    /// sermon, so nothing is queued after it. A place marked in the
    /// player from here is kept (WatchScreen.markStart → the store).
    private func play(_ row: RecordingRow, from start: Int) {
        let video = PlayableVideo(id: row.id, title: row.recording.title.replacingOccurrences(of: "\n", with: " "),
                                  durationSeconds: row.recording.duration,
                                  publishedAt: row.recording.startedAt,
                                  start: start > 0 && !row.recording.isLive ? start : nil)
        host.play(queue: [video], startIndex: 0, purpose: .worship, curated: true)
    }

    private func playSet(_ songs: [PlanItem], from index: Int) {
        host.play(queue: songs.compactMap(\.playable),
                  startIndex: index, purpose: .worship, curated: true)
    }

    // MARK: - Browse

    private var browseScroll: some View {
        // The lens row is over the page, not in it (user, 2026-11-23:
        // 「스크롤 화면이 검색바와 렌즈를 침범하지 않도록. 그리고 두개는
        // 움직이면 안되지」): it stays where it is whether the page moves
        // or is pulled down, and nothing of the page shows in it.
        //
        // It was a pinned section header, which is part of the page: it
        // sat 8pt lower until the page moved, and went down with the page
        // on a pull.
        ScrollView {
                // A plain stack: it holds the page's few parts — this week,
                // the pinned, the filters, one lens — and the lens inside is
                // the lazy one (a grid, a list of rows, the shelves). Lazy
                // itself, it was a lazy list around a lazy list, each told
                // the other's guess at its height: the shape that hung the
                // Mac in the search results (searchScroll, 2026-11-27).
                VStack(alignment: .leading, spacing: 26) {
                    Group {
                    weekHead

                    // Pinned sets only. The worship playlists — what the
                    // team sang, kept on YouTube — are in 「CCC 예배」 (user,
                    // 2026-11-23), under its services since 11-29 (sungHead).
                    if !pinnedVideos.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("고정됨", systemImage: "pin.fill")
                                .font(.dense(.footnote).weight(.semibold))
                                .foregroundStyle(.secondary)

                            ForEach(pinnedVideos) { video in
                                // Swipe to unpin, as well as the long press.
                                //
                                // These two were pinned as examples and
                                // looked permanent: the only way to take one
                                // down was a context menu nobody opens on a
                                // row that does not look like it has one.
                                SwipeToRemoveRow(onRemove: {
                                    video.isPinned = false
                                    try? modelContext.save()
                                }, symbol: "pin.slash", tint: .orange,
                                   accessibility: "고정 해제") {
                                // Content with a tap gesture, not a Button: a
                                // Button claims the drag before the swipe can
                                // see it, so the row played instead of
                                // revealing anything. The same trap the
                                // playlist and queue rows fell into.
                                PinnedSetBar(video: video)
                                .contentShape(Rectangle())
                                .onTapGesture { play(video, in: pinnedVideos) }
                                .contextMenu { songActions(video) }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                if channels.isEmpty && topics.isEmpty {
                    emptyGuidance
                }

                    // One feed, newest first.
                    //
                    // Grouping by channel forced a choice nobody was making:
                    // you do not sit down to watch MARKERS, you sit down to
                    // find a song. Per-channel sections also meant the newest
                    // upload in the app could be four sections down, and a cap
                    // per section hid better matches behind worse ones.
                    // Channel is a filter now, for when it actually matters.
                    let feedVideos = lens == .latest ? browseVideos : []
                    // The feed's own narrowing, over the feed and under
                    // the pinned sets: the lens row above stays the same
                    // whatever the lens (user, 2026-11-20).
                    if lens == .latest, !(channels.isEmpty && topics.isEmpty) {
                        WorshipFeedFilters(channels: channels, topics: topics,
                                           channelFilter: $channelFilter, topicFilter: $topicFilter,
                                           length: $length) { showAddTopic = true }
                            .padding(.horizontal, 16)
                            .padding(.bottom, -14)
                    }
                    // 주제 and 키: each theme or key as a chip, in the same
                    // place — one shown alone, or all (user, 2026-11-20).
                    if lens == .theme || lens == .key {
                        let shelves = songIndex.built.shelves(lens)
                        if !shelves.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ShelfPicker(shelves: shelves, pick: shelfPickBinding)
                                if let pick = shelfPicks[lens.rawValue],
                                   let shelf = shelves.first(where: { $0.title == pick }) {
                                    let subs = subShelves(of: shelf)
                                    if subs.count > 1 {
                                        ShelfPicker(shelves: subs, pick: subPickBinding,
                                                    allTitle: lens == .theme ? "모든 키" : "모든 주제")
                                    }
                                }
                            }
                            .padding(.bottom, -14)
                        }
                    }
                    if lens != .latest {
                        lensContent
                    } else if length == .news {
                        newsList(feedVideos)
                    } else if !feedVideos.isEmpty {
                        // Songs, not thumbnails, and one bar that plays
                        // them all — LatestSongList.
                        let latest = LatestSong.from(feedVideos, index: songIndex.built)
                        VStack(alignment: .leading, spacing: 14) {
                            if !latest.songs.isEmpty {
                                Button { playLatest(latest.songs, from: 0) } label: {
                                    LatestPlayBar(count: latest.songs.count)
                                }
                                .buttonStyle(.plain)
                            }
                            // One's own list beside it (user, 2026-11-20):
                            // played as kept, opened from 「목록」.
                            let kept = draft.entries(in: songIndex.built)
                            if !kept.isEmpty {
                                DraftPlayBar(count: kept.count,
                                             play: { playDraft(kept) },
                                             open: { showsFlow = true })
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top),
                                                     count: sizeClass == .regular ? 2 : 1),
                                      alignment: .leading, spacing: 12) {
                                ForEach(Array(latest.songs.enumerated()), id: \.element.id) { at, song in
                                    Button { playLatest(latest.songs, from: at) } label: {
                                        LatestSongRow(song: song,
                                                      hasSheet: sheetedVideoIds.contains(song.video.videoId))
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { songActions(song.video) }
                                }
                            }
                            if latest.left > 0 {
                                Text("곡이 아닌 영상 \(latest.left)개는 「소식·기타」에 있습니다.")
                                    .font(.dense(.caption))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 16)
                    } else if !(channels.isEmpty && topics.isEmpty) {
                        Text(channelFilter == nil && topicFilter == nil
                             ? "아직 불러온 영상이 없습니다. 아래로 당겨 새로고침하세요."
                             : "이 필터에 해당하는 영상이 없습니다.")
                            .font(.dense(.footnote))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                    }

                if let message = feed.errorMessage {
                    Text(message).font(.dense(.caption)).foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                }

                    if !(channels.isEmpty && topics.isEmpty) {
                        FeedEndMarker(refreshedAt: feed.lastRefreshedAt)
                    }
                    }
                }
                // Clear of the row's soft edge at rest.
                .padding(.top, WorshipFilterRow.fade + 4)
        }
        // The pull to refresh is the page's alone, put on before the row
        // is: reaching the row too, it left the row's own sideways scroll
        // with its background and none of its chips (iOS 26.4) — there to
        // tap, not to see.
        .feedRefreshable { await pulled() }
        .safeAreaInset(edge: .top, spacing: 0) {
            // Every lens on one row — see FilterBar.
            if !(channels.isEmpty && topics.isEmpty) {
                WorshipFilterRow(lens: $lens, draftCount: draft.titles.count,
                                 openFlow: { showsFlow = true })
            }
        }
    }

    /// 소식·기타: what the channels put up that is no song and no set —
    /// an invitation, a tutorial, a sermon clip — each under its own
    /// title, played alone. One list for both devices, in the columns the
    /// songs use.
    @ViewBuilder
    private func newsList(_ videos: [CachedVideo]) -> some View {
        let others = LatestSong.others(videos, index: songIndex.built, limit: Self.browseCap)
        if others.isEmpty {
            Text("곡이 아닌 영상이 없습니다.")
                .font(.dense(.footnote))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("집회 소식, 강의, 설교 클립처럼 곡이 아닌 영상입니다. 곡 목록과 렌즈에는 들어가지 않습니다.")
                    .font(.dense(.caption))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top),
                                         count: sizeClass == .regular ? 2 : 1),
                          alignment: .leading, spacing: 12) {
                    ForEach(others) { other in
                        Button { play(other.video, in: [other.video]) } label: {
                            LatestSongRow(song: other)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var emptyGuidance: some View {
        ContentUnavailableView {
            Label("Nothing here yet", systemImage: "music.note")
        } description: {
            Text("Add worship channels in Settings, or save a topic like 찬양 피아노 — its results refresh once a day.")
        } actions: {
            Button("Add a topic") { showAddTopic = true }
                .buttonStyle(.borderedProminent)
        }
        .padding(.top, 40)
    }

    // MARK: - Search

    /// A plain stack, not a lazy one: it holds three or four sections, not
    /// rows, so there was nothing for laziness to save — and on a Mac a
    /// lazy stack here placed its sections over and over without end the
    /// moment a result was played (the app at 100% and "not responding";
    /// the stack had placed its three sections 4.2 million times when it
    /// was looked into, 2026-11-27). Nothing of ours ran in that loop, and
    /// it did not happen in a simulator, so why it never settled there is
    /// not known; a lazy row of cards, as tall as the cards it had made so
    /// far, sat inside the first section (SongTitleResults — plain now too).
    private var searchScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                let asked = SongQuery.parse(trimmedSearch)
                // A title that reads as a theme too — 「하나님의 은혜」 — and
                // finds nothing as one: the songs by title alone, without
                // 「곡 찾기 0곡」 above them.
                let byTitle = asked.isFaceted && songIndex.built.answer(asked).0.isEmpty
                    && SongCatalog.bundled?.search(trimmedSearch, limit: 1).isEmpty == false
                if asked.isFaceted && !byTitle {
                    SongFinderSection(query: asked, onChange: { searchText = $0 }, onOpen: { openedSong = $0 },
                                      onListen: listen)
                }
                // The songs a title names — the catalog's too — then the
                // videos. Under 「곡 찾기」 (「은혜」 is a theme and a
                // word in titles) the catalog's others only.
                SongTitleResults(text: trimmedSearch, onOpen: { openedSong = $0 }, onListen: listen,
                                     onCatalog: { catalogHymn = $0 },
                                     onPlayCatalog: { song, video in
                                         host.play(queue: [songIndex.playable(video, title: song.title)],
                                                   startIndex: 0, purpose: .worship)
                                     },
                                     showsEntries: !asked.isFaceted || byTitle)
                let local = localMatches
                if !local.isEmpty {
                    ResultSection(title: "내 채널·주제에서", subtitle: "\(local.count)개 · 저장된 영상", videos: local) { video in
                        play(video, in: local)
                    } onAdd: { video in
                        addTarget = playable(video)
                    }
                } else {
                    Text("내 채널과 주제에는 「\(trimmedSearch)」이(가) 없습니다.")
                        .font(.dense(.footnote))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }

                remoteSection
            }
            .padding(.top, 12)
        }
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the YouTube results on hand answer what is typed now.
    private var hasRemoteResults: Bool {
        !remoteResults.isEmpty && remoteQuery == trimmedSearch
    }

    @ViewBuilder
    private var remoteSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !hasRemoteResults {
                QuotaCount { quota in
                    Button {
                        Task { await runRemoteSearch() }
                    } label: {
                        HStack {
                            Image(systemName: "globe")
                            Text("YouTube 전체에서 「\(trimmedSearch)」 검색")
                                .lineLimit(1)
                            Spacer()
                            Text("오늘 \(quota.searchesRemaining)회 남음")
                                .font(.dense(.caption).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .font(.dense(.subheadline))
                    }
                    .buttonStyle(.bordered)
                    .disabled(isSearching || !quota.canSearch || trimmedSearch.isEmpty)
                    .padding(.horizontal, 16)
                }
            }

            if isSearching {
                ProgressView().padding(.horizontal, 16)
            }
            if let searchError {
                Text(searchError)
                    .font(.dense(.caption))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }
            if hasRemoteResults {
                RemoteResultSection(results: FeedFilter.arrangeResults(remoteResults, seconds: { resultDetail[$0]?.0 }),
                                    detail: resultDetail, keys: resultKeys) { result in
                    guard let id = result.videoId else { return }
                    let info = resultDetail[id]
                    host.play(queue: [PlayableVideo(
                            id: id, title: result.title,
                            channelTitle: result.snippet?.channelTitle,
                            durationSeconds: info?.0,
                            publishedAt: result.snippet?.publishedAt,
                            viewCount: info?.1,
                            channelId: result.snippet?.channelId
                        )], startIndex: 0, purpose: .worship)
                } onAdd: { result in
                    guard let id = result.videoId else { return }
                    let info = resultDetail[id]
                    addTarget = PlayableVideo(
                        id: id, title: result.title,
                        channelTitle: result.snippet?.channelTitle,
                        durationSeconds: info?.0,
                        publishedAt: result.snippet?.publishedAt,
                        viewCount: info?.1
                    )
                }
            }
        }
    }

    // MARK: - By song

    /// What the index is built from. The leader's notes by their contents, not
    /// their count: a theme confirmed from a song's 별자리 changes one note's tags.
    private var indexKey: String {
        var noted = Hasher()
        for note in notes.notes {
            noted.combine(note.title); noted.combine(note.key); noted.combine(note.tempo); noted.combine(note.tags)
        }
        let charts = team.attachments.values.reduce(0) { $0 + $1.count }
        return "\(videoCount)|\(noted.finalize())|\(team.services.count)|\(team.songs.count)|\(charts)|\(savedSongs.count)|\(searchedCount)"
    }

    /// The songs of this tab's videos — sets read for their set lists
    /// only, notices left out — with the leader's notes, the team's 순서 and its
    /// charts, 작업실's keys and this session's searches.
    private func updateSongIndex() {
        let videos = WorshipVideos.all(channels: worshipChannelIds, in: modelContext).filter { video in
            !video.isUpcoming && !FeedFilter.isNotice(video.title)
        }
        let studio = savedSongs.compactMap { song in song.keyLabel.map { (title: song.title, key: $0) } }
        songIndex.update(videos: videos, notes: notes.notes, team: team, studio: studio)
    }

    @ViewBuilder
    private var lensContent: some View {
        switch lens {
        case .latest:
            EmptyView()
        case .hymns:
            if let catalog = SongCatalog.bundled {
                HymnalView(catalog: catalog, built: songIndex.built,
                           onOpen: { openedSong = $0 }, onCatalog: { catalogHymn = $0 })
            } else {
                Text("이 빌드에는 찬송가 목록이 없습니다.")
                    .font(.dense(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
        case .scripture:
            if let catalog = SongCatalog.bundled, let scripture = SongScripture.bundled {
                ScriptureLensView(scripture: scripture, catalog: catalog, built: songIndex.built,
                                  video: { song in
                                      songIndex.built.entry(catalog: song.id)
                                          .flatMap { songIndex.versions($0).first?.id } ?? catalog.video(song)
                                  },
                                  onOpen: { openedSong = $0 }, onCatalog: { catalogHymn = $0 },
                                  onPlay: { songs in
                                      let queue = songs.map { songIndex.playable($0.video, title: $0.title) }
                                      guard !queue.isEmpty else { return }
                                      host.play(queue: queue, startIndex: 0, purpose: .worship, curated: true)
                                  })
            } else {
                Text("이 빌드에는 찬양집 목록이 없습니다.")
                    .font(.dense(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
        case .catalog:
            // In place, like every lens. Song Map's 「함께 부른 곡」 is one of
            // its knobs now, and 자리 (여는 곡 ↔ 마무리) one of its axes.
            CatalogLensView(catalog: SongCatalog.bundled, built: songIndex.built,
                            canPlay: { !songIndex.versions($0).isEmpty },
                            video: { song in
                                if let id = song.entryID, let entry = songIndex.built.entry(id),
                                   let first = songIndex.versions(entry).first?.id { return first }
                                return song.catalogID.flatMap { SongCatalog.bundled?.song($0) }
                                    .flatMap { SongCatalog.bundled?.video($0) }
                            },
                            onOpen: { openedSong = $0 }, onCatalog: { catalogHymn = $0 },
                            onPlay: { songs in
                                let queue = songs.map { songIndex.playable($0.video, title: $0.title) }
                                guard !queue.isEmpty else { return }
                                host.play(queue: queue, startIndex: 0, purpose: .worship, curated: true)
                            })
        case .memory:
            VStack(alignment: .leading, spacing: 22) {
                sungHead
                if teamNeedsSignIn { signInForTeam } else { shelvesContent }
            }
        default:
            shelvesContent
        }
    }

    /// Nobody is signed in and the team's sheet did not come with the
    /// app's key: what the team sang is a sign-in away.
    private var teamNeedsSignIn: Bool {
        TeamSheetSource.current != nil && team.services.isEmpty && !team.isLoading
            && (team.isGuest || !team.canRead)
    }

    /// 「CCC 예배」 signed out: a way in, in place of 「예배 순서가 쌓이면…」
    /// — which says nothing has been sung yet, to someone whose team has
    /// sung for years. This is the lens a new install opens on
    /// (Lens.opening), so it is the first thing a new member reads.
    private var signInForTeam: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("로그인하면 팀이 부른 곡과 예배별 찬양이 여기 모입니다.")
                .font(.dense(.footnote))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("로그인") { AccountPrompter.shared.ask("팀이 부른 곡을 보려면") }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var shelvesContent: some View {
            let shelves = songIndex.built.shelves(lens)
            let picked = shelfPicks[lens.rawValue].flatMap { pick in shelves.first { $0.title == pick } }
                .map(narrowed)
            SongShelvesView(shelves: picked.map { [$0] } ?? shelves,
                            empty: songIndex.isBuilding ? "곡을 모으는 중…" : emptyLens,
                            onOpen: { openedSong = $0 },
                            onPlay: { entries in
                                let queue = songIndex.queue(entries)
                                guard !queue.isEmpty else { return }
                                host.play(queue: queue, startIndex: 0, purpose: .worship)
                            },
                            onListen: listen,
                            showsWhole: picked != nil)
        }

    /// The theme or key picked in this lens's chips; nil for all. Picking
    /// another clears the second row's pick.
    private var shelfPickBinding: Binding<String?> {
        let key = lens.rawValue
        return Binding(get: { shelfPicks[key] }, set: {
            shelfPicks[key] = $0
            shelfPicks[key + ".sub"] = nil
        })
    }

    /// The second row's pick: a key within a theme, a theme within a key.
    private var subPickBinding: Binding<String?> {
        let key = lens.rawValue + ".sub"
        return Binding(get: { shelfPicks[key] }, set: { shelfPicks[key] = $0 })
    }

    /// Under a picked theme, its songs' keys; under a picked key, its
    /// songs' themes — each a shelf to narrow by (ShelfPicker's second
    /// row). 「주제 × 키」 lives here, not in a map of its own (user,
    /// 2026-11-20).
    private func subShelves(of shelf: SongIndex.Built.Shelf) -> [SongIndex.Built.Shelf] {
        var groups: [String: [SongIndex.Entry]] = [:]
        for entry in shelf.entries {
            let names = lens == .theme ? [entry.key?.name].compactMap { $0 } : entry.themes + entry.otherTags
            for name in names { groups[name, default: []].append(entry) }
        }
        return groups.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
            .map { SongIndex.Built.Shelf(title: $0.key, entries: $0.value) }
    }

    /// A picked shelf narrowed by the second row's pick, if any.
    private func narrowed(_ shelf: SongIndex.Built.Shelf) -> SongIndex.Built.Shelf {
        guard let sub = shelfPicks[lens.rawValue + ".sub"],
              let part = subShelves(of: shelf).first(where: { $0.title == sub }) else { return shelf }
        return SongIndex.Built.Shelf(title: shelf.title + " · " + sub, subtitle: "\(part.entries.count)곡",
                                     entries: part.entries)
    }

    /// A song card tapped: every version of the song as one queue, as the
    /// song page's 「듣기」 plays it — the shelf's songs in a row are its ▶
    /// (user, 2026-11-20). A song with no video opens its page.
    private func listen(_ entry: SongIndex.Entry) {
        let queue = songIndex.versions(entry).map { songIndex.playable($0.id, title: entry.title) }
        guard !queue.isEmpty else { openedSong = entry; return }
        host.play(queue: queue, startIndex: 0, purpose: .worship, curated: true)
    }

    private var emptyLens: String {
        switch lens {
        case .key:
            return "키는 예배 순서, 정해 둔 원키, 악보, 찬양 카탈로그, 영상 제목·설명·세트리스트에서 옵니다. 아직 키를 아는 곡이 없습니다."
        case .tempo:
            // Not 「리더가 정합니다」: no one role sets it (user, 2026-11-20).
            return "아직 빠르기를 아는 곡이 없습니다."
        case .slot, .memory:
            return "예배 순서가 쌓이면 팀이 어디에 어떤 곡을 불렀는지 여기 모입니다."
        default:
            return "아직 주제를 읽은 곡이 없습니다."
        }
    }

    // MARK: - Derived

    private var worshipChannelIds: Set<String> {
        Set(channels.map(\.youtubeChannelId))
    }

    /// The tab's videos by title — worship channels plus topic results —
    /// for a search to go through at each letter: read when a search first
    /// asks, and again when the store's count or the channels have changed.
    /// Titles, not the store's rows: a row kept past a save can be one the
    /// store has dropped.
    private var searchTitles: [WorshipVideos.Title] {
        let count = videoCount, ids = worshipChannelIds
        if searchKept.count != count || searchKept.channels != ids {
            searchKept.titles = WorshipVideos.titles(channels: ids, in: modelContext)
            searchKept.count = count
            searchKept.channels = ids
        }
        return searchKept.titles
    }

    private var localMatches: [CachedVideo] {
        // Spaces, half-typed syllables and initials, as completion reads
        // them: 「주경외함」 finds 「주 경외함으로」.
        let needle = searchText.lowercased()
        let found = searchTitles.lazy
            .filter { $0.title.lowercased().contains(needle) || SongCompletion.matches(searchText, title: $0.title) }
            .prefix(20)
            .map(\.id)
        return WorshipVideos.videos(ids: Array(found), in: modelContext)
    }

    /// Playlists pinned to 찬양 by link.
    ///
    /// A church's worship playlist commonly lives on the same channel as its
    /// sermons, so it cannot be found by following channel purpose — it has
    /// to be pinned deliberately.
    ///
    /// The team's 콘티 playlist first (설정 › 팀 콘티 재생목록; 「CCC
    /// 찬양콘티」 unless changed there), then the pinned, then by title
    /// (user, 2026-11-28). By pin and title alone it stood last: it comes
    /// with the app unpinned, and each week's own playlist arrives pinned
    /// (SharedPlaylistSync) — so the one list the team keeps going sank a
    /// row with every service.
    private var pinnedPlaylists: [CachedPlaylist] {
        let conti = TeamPlaylist.id
        func place(_ playlist: CachedPlaylist) -> Int {
            playlist.playlistId == conti ? 0 : playlist.isPinned ? 1 : 2
        }
        return allPlaylists
            .filter { $0.purposeRaw == Purpose.worship.rawValue }
            .sorted { (place($0), $0.title) < (place($1), $1.title) }
    }

    /// A video's long-press: pin, and the song's 악보 · 음원 · 콘티 — by the
    /// song a person named (곡 제목 확인, the team's 순서), not the
    /// upload's title, as the player does.
    @ViewBuilder
    private func songActions(_ video: CachedVideo) -> some View {
        let song = SongTitleChoices.title(for: video.videoId) ?? team.songTitle(forVideo: video.videoId) ?? video.title
        pinToggle(video)
        SheetMusicMenu(title: song, channel: video.channelTitle) {
            Label("악보 검색", systemImage: "doc.text.magnifyingglass")
        }
        AudioSourceMenu(title: song, seconds: video.durationSeconds, artist: video.channelTitle) {
            Label("음원 찾기", systemImage: "waveform.badge.magnifyingglass")
        }
        AddToServiceMenu(title: song, videoId: video.videoId, channel: video.channelTitle) {
            Label("콘티에 추가", systemImage: "calendar.badge.plus")
        }
    }

    private func pinToggle(_ video: CachedVideo) -> some View {
        Button {
            video.isPinned.toggle()
            try? modelContext.save()
        } label: {
            Label(video.isPinned ? "고정 해제" : "찬양에 고정",
                  systemImage: video.isPinned ? "pin.slash" : "pin")
        }
    }

    private func playPlaylist(_ playlist: CachedPlaylist) async {
        guard auth.canReadYouTube else {
            searchError = "재생목록을 열려면 Google 로그인이 필요합니다."
            return
        }
        let client = AppServices.client(auth: auth, quota: quota)
        // Bounded: an auto-generated Live playlist runs to thousands of items
        // and is newest-first, so recent pages are what a "latest service" row
        // means. Filtered because such a playlist holds everything the channel
        // ever streamed, not the one kind you pinned it for.
        let filter = playlist.titleFilter
        guard let items = try? await client.recentPlaylistItems(
            playlistId: playlist.playlistId,
            // One page is 50 streams, about eight weeks — a dozen services
            // after filtering, which is more than a "latest service" row can
            // use. Two gives headroom if the mix shifts.
            pages: filter == nil ? 1 : 2
        ) else {
            searchError = "\(playlist.title): 재생목록을 불러오지 못했습니다."
            return
        }
        let queue = items.compactMap { item -> PlayableVideo? in
            guard !item.isUnavailable else { return nil }
            if let filter, !item.title.contains(filter) { return nil }
            return PlayableVideo(item: item)
        }
        guard !queue.isEmpty else {
            searchError = playlist.titleFilter == nil
                ? "\(playlist.title): 재생할 수 있는 영상이 없습니다."
                : "\(playlist.title): 최근 항목에서 찾지 못했습니다."
            return
        }
        // A filtered playlist is not the playlist: nothing is saved back.
        host.play(queue: queue, startIndex: 0, purpose: .worship, curated: true,
                  source: filter == nil ? .init(playlistId: playlist.playlistId, title: playlist.title) : nil)
    }

    /// The browse feed: the tab's videos, newest first, narrowed by the
    /// topic, channel and length chips — the first 120 the store has of
    /// them, asked for as the page is drawn (WorshipVideos.browse), not
    /// picked out of every cached video on each redraw.
    private var browseVideos: [CachedVideo] {
        let scope = WorshipVideos.Browse(
            channels: worshipChannelIds,
            channel: channelFilter,
            topic: topicFilter.flatMap { $0.isEmpty ? nil : $0.lowercased() },
            length: length,
            standIns: songIndex.built.standIns,
            skipsNotices: FeedFilter.skipsNotices)
        // Asked once a save, not once a drawing: the page is drawn twice
        // and more for each save of a feed coming in. The count and the
        // pinned stand beside the saves heard, so a row come, gone or
        // pinned is seen whatever was heard.
        let key = BrowseKept.Key(scope: scope, saves: WorshipVideos.saves, count: videoCount,
                                 pinned: pinnedVideos.map(\.videoId))
        if browseKept.key != key {
            browseKept.videos = WorshipVideos.browse(
                scope, cap: length == .news ? Self.newsReach : Self.browseCap, in: modelContext)
            browseKept.key = key
        }
        return browseKept.videos
    }

    /// How far back 소식·기타 looks for what is no song: most of a feed
    /// is songs, and the newest 120 videos hold a handful of anything else.
    private static let newsReach = 800

    /// Enough to browse, finite by design. The feed still ends.
    private static let browseCap = 120

    // MARK: - Actions

    private func playable(_ video: CachedVideo) -> PlayableVideo {
        PlayableVideo(cached: video)
    }

    /// 담아 둔 곡, each in the version picked when it was kept.
    private func playDraft(_ entries: [SongIndex.Entry]) {
        let queue = entries.compactMap { draft.playable($0, in: songIndex) }
        guard !queue.isEmpty else { showsFlow = true; return }
        host.play(queue: queue, startIndex: 0, purpose: .worship, curated: true)
    }

    /// The new songs from one on, one after another (LatestSongList).
    private func playLatest(_ songs: [LatestSong], from start: Int) {
        let queue = songs.map { songIndex.playable($0.video.videoId, title: $0.title) }
        host.play(queue: queue, startIndex: start, purpose: .worship, curated: true)
    }

    private func play(_ video: CachedVideo, in section: [CachedVideo]) {
        let queue = section.map(playable)
        let start = queue.firstIndex { $0.id == video.videoId } ?? 0
        host.play(queue: queue, startIndex: start, purpose: .worship)
    }

    private func runRemoteSearch() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, auth.canReadYouTube else {
            searchError = auth.canReadYouTube ? nil : "YouTube 전체 검색은 Google 로그인이 필요합니다."
            return
        }
        isSearching = true
        searchError = nil
        defer { isSearching = false }

        history.record(query)

        let client = AppServices.client(auth: auth, quota: quota)
        do {
            remoteResults = try await client.search(query: query)
            remoteQuery = query
            // One extra unit buys duration and view count for every hit —
            // without them you cannot tell a studio cut from a live set.
            let ids = remoteResults.compactMap(\.videoId)
            var keys: [String: SongKey] = [:]
            for result in remoteResults {
                if let id = result.videoId, let key = SongIndex.statedKey(title: result.title) { keys[id] = key }
            }
            if !ids.isEmpty, let videos = try? await client.videos(ids: ids) {
                var map: [String: (Int?, Int?)] = [:]
                for v in videos { map[v.id] = (v.durationSeconds, v.viewCount) }
                resultDetail = map
                // The same call's full descriptions: a key they state, and
                // the songs and keys of a set's list — into the song index
                // for this session, so a song looked up is known after.
                for v in videos where keys[v.id] == nil {
                    if let key = v.snippet?.description.flatMap(SongIndex.statedKey(description:)) { keys[v.id] = key }
                }
                let taken = songIndex.remember(searched: videos.map { v in
                    let title = v.snippet?.title ?? ""
                    return (video: SongIndex.Video(videoId: v.id, title: title, channel: v.snippet?.channelTitle,
                                                   channelId: v.snippet?.channelId, description: v.snippet?.description,
                                                   isSong: WorshipLength.song.matches(seconds: v.durationSeconds, title: title)),
                            facts: .init(title: title, channel: v.snippet?.channelTitle,
                                         thumbnail: v.snippet?.thumbnails?.best,
                                         seconds: v.durationSeconds, published: v.snippet?.publishedAt))
                })
                if taken {
                    searchedCount += 1
                    // At once: the view that rebuilds on a change is not
                    // on screen while results are.
                    updateSongIndex()
                }
            }
            resultKeys = keys
        } catch {
            searchError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func refreshIfNeeded() async {
        guard !channels.isEmpty || !topics.isEmpty else { return }
        let added = channels.map(\.addedAt) + topics.map(\.createdAt)
        guard FeedRefreshPolicy.isDue(last: FeedStore.lastFetched(.worship),
                                      newestAddition: added.max()) else { return }
        await refresh()
    }

    private func refresh() async {
        let client = auth.canReadYouTube ? AppServices.client(auth: auth, quota: quota) : nil
        await feed.refresh(purpose: .worship, context: modelContext, client: client)
        await feed.refreshTopics(context: modelContext, client: client)
    }

    /// A pull to refresh: the feed, and the 예배 실황 whatever their age —
    /// the one way to see a service an hour after it. (The feed's own
    /// refresh on opening does not ask for them again.)
    private func pulled() async {
        await refresh()
        await readRecordings(force: true)
    }
}

// MARK: - Sections

private struct ResultSection: View {
    let title: String
    let subtitle: String
    let videos: [CachedVideo]
    let onSelect: (CachedVideo) -> Void
    let onAdd: (CachedVideo) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.dense(.subheadline).weight(.semibold))
                Text(subtitle)
                    .font(.dense(.caption2))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            // By song: one row each, its other uploads folded under it.
            ForEach(Array(SongGroups.group(videos, title: \.title, channel: \.channelTitle).enumerated()),
                    id: \.offset) { _, group in
                VersionGroup(count: group.items.count) {
                    row(group.items[0])
                } others: {
                    ForEach(group.items.dropFirst()) { row($0) }
                }
            }
        }
    }

    private func row(_ video: CachedVideo) -> some View {
        HStack(spacing: 10) {
            Button { onSelect(video) } label: {
                HStack(spacing: 10) {
                    Thumbnail(url: video.thumbnailURL, width: 88, height: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title).font(.dense(.footnote)).lineLimit(2)
                        if let channel = video.channelTitle {
                            Text(channel).font(.dense(.caption2)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { onAdd(video) } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
        }
        .padding(.horizontal, 16)
    }
}

/// One song's uploads: the first as a row, the rest behind 「다른 버전 N개」,
/// opened in place — compared side by side, not hunted for down the list.
private struct VersionGroup<First: View, Others: View>: View {
    let count: Int
    @ViewBuilder let first: First
    @ViewBuilder let others: Others
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            first
            if count > 1 {
                Button {
                    withAnimation(.snappy(duration: 0.25)) { open.toggle() }
                } label: {
                    // A filled button, not a caption: as small text under
                    // the row it was missed, and the other versions with it.
                    HStack(spacing: 5) {
                        Image(systemName: "square.stack")
                            .foregroundStyle(.tint)
                        Text(open ? "버전 접기" : "다른 버전 \(count - 1)개")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tint)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .font(.dense(.footnote).weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.leading, 16 + 88 + 10)
                if open {
                    // Indented, on a card with a rule down its edge: what
                    // belongs to the song above, not the next results.
                    VStack(alignment: .leading, spacing: 8) { others }
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.accentColor.opacity(0.5))
                                .frame(width: 3)
                                .padding(.vertical, 8)
                        }
                        .padding(.leading, 28)
                        .padding(.trailing, 12)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }
}

private struct RemoteResultSection: View {
    let results: [YTSearchResult]
    let detail: [String: (Int?, Int?)]
    var keys: [String: SongKey] = [:]
    let onSelect: (YTSearchResult) -> Void
    let onAdd: (YTSearchResult) -> Void

    var body: some View {
        let groups = SongGroups.group(results, title: \.title, channel: { $0.snippet?.channelTitle })
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("YouTube 전체 검색 결과").font(.dense(.subheadline).weight(.semibold))
                Text(groups.count == results.count ? "\(results.count)개" : "\(groups.count)곡 · 영상 \(results.count)개")
                    .font(.dense(.caption2))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                VersionGroup(count: group.items.count) {
                    row(group.items[0])
                } others: {
                    ForEach(group.items.dropFirst()) { row($0) }
                }
            }
        }
    }

    private func row(_ result: YTSearchResult) -> some View {
        HStack(spacing: 10) {
            Button { onSelect(result) } label: {
                HStack(spacing: 10) {
                    Thumbnail(url: result.snippet?.thumbnails?.best, width: 88, height: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title).font(.dense(.footnote)).lineLimit(2)
                        if let channel = result.snippet?.channelTitle {
                            Text(channel).font(.dense(.caption2)).foregroundStyle(.secondary)
                        }
                        // Publish date, length and views — the three
                        // things that separate one upload of a song
                        // from another.
                        HStack(spacing: 5) {
                            if let published = result.snippet?.publishedAt {
                                Text(published, format: .dateTime.year().month())
                            }
                            let info = result.videoId.flatMap { detail[$0] }
                            if let secs = info?.0 {
                                Text("·")
                                Text(ISO8601Duration.format(secs)).monospacedDigit()
                            }
                            if let views = info?.1 {
                                Text("·")
                                Text(WatchScreen.compactCount(views)).monospacedDigit()
                            }
                            // What the upload itself says its key is.
                            if let key = result.videoId.flatMap({ keys[$0] }) {
                                Text("·")
                                Text("\(key.name) 키").foregroundStyle(.tint)
                                    .accessibilityLabel("영상에 적힌 키 \(key.name)")
                            }
                        }
                        .font(.dense(.caption2))
                        .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { onAdd(result) } label: { Image(systemName: "plus.circle") }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - Add topic

struct AddTopicSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var label = ""
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Label, e.g. 찬양 피아노", text: $label)
                    TextField("Search terms", text: $query)
                        .textInputAutocapitalization(.never)
                } footer: {
                    Text("Runs once a day and costs 100 units per run. Leave the search terms blank to reuse the label.")
                }
            }
            .navigationTitle("Saved topic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(label.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedLabel = label.trimmingCharacters(in: .whitespaces)
        let trimmedQuery = query.trimmingCharacters(in: .whitespaces)
        guard !trimmedLabel.isEmpty else { return }

        let existing = (try? modelContext.fetch(FetchDescriptor<TopicSearch>())) ?? []
        modelContext.insert(TopicSearch(
            label: trimmedLabel,
            query: trimmedQuery.isEmpty ? trimmedLabel : trimmedQuery,
            purpose: .worship,
            sortOrder: (existing.map(\.sortOrder).max() ?? 0) + 1
        ))
        try? modelContext.save()
        dismiss()
    }
}
