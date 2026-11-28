//
//  WordFeedView.swift
//  SolaPraise
//
//  Purpose 2: the daily Word — QT and prayer from whitelisted channels.
//
//  Everything here is finite by construction: a pinned hero card, then a hard
//  cap of `perChannelCap` videos per channel, then an explicit end marker.
//  There is no pagination and nothing below the fold that loads more.
//

import SwiftUI
import SwiftData

struct WordFeedView: View {

    /// The hard cap. Changing this number is the only way to see more, which
    /// is exactly the point.
    private static var perChannelCap: Int {
        #if DEBUG
        if let override = DebugHarness.perChannelCap { return override }
        #endif
        return 4
    }

    /// Acted on, not drawn — see Unobserved.
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: GoogleAuthManager
    /// For clients only — see Unobserved.
    @Environment(\.quotaLedger) private var quota: QuotaLedger!
    @StateObject private var feed = FeedStore()

    // A combined filter+sort @Query blows the SwiftUI type-checker's budget
    // here; querying all channels and filtering in a computed property is both
    // faster to compile and cheap at this size.
    @Query(sort: [SortDescriptor(\Channel.sortOrder), SortDescriptor(\Channel.addedAt)])
    private var allChannels: [Channel]

    private var channels: [Channel] {
        allChannels.filter { $0.purposeRaw == Purpose.word.rawValue }
    }

    // No `@Query` of every cached video here: the store reads such a list
    // again after each save, and this tab shows its own channels' — a few
    // hundred of the thousands the 찬양 tab's channels bring (HomeVideos,
    // where the home screen was the same). Each channel's are asked for
    // when first wanted and kept until a save changes which it has.
    @State private var kept = HomeVideos.Kept()
    /// Counts the times a save changed which videos those channels have:
    /// what draws the tab again, as the query of every video did.
    @State private var videosChanged = 0

    /// A channel's videos, newest first.
    private func videos(ofChannel id: String) -> [CachedVideo] {
        _ = videosChanged
        return kept.videos(ofChannel: id, in: modelContext)
    }

    @Query(sort: [SortDescriptor(\CachedPlaylist.title)])
    private var allPlaylists: [CachedPlaylist]

    @State private var showSettings = false
    @State private var showAddChannel = false
    @State private var isLoadingPlaylist = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The passage a hero card offered to open.
    @State private var reading: ScriptureReference.Passage?
    @EnvironmentObject private var daily: DailyReading
    @State private var showReading = false
    @State private var playlistError: String?
    /// 「요 3:16」: the Bible opened where it is typed (BibleOpenView).
    @State private var bibleTyped = ""
    @State private var bibleOpening: BibleOpening?
    /// `@Kept`, not `@AppStorage`: this tab was drawn again at every write
    /// to the defaults, behind whichever tab was refreshing (KeptDefault).
    /// BibleOpenView writes the key; it is followed as before.
    @Kept("bible.lastOpened") private var lastOpened = ""

    /// What 성경 펴기 opens on: the books, a book's chapters, or a place.
    struct BibleOpening: Identifiable {
        var spot: BibleSpot? = nil
        var book: String? = nil
        var id: String { spot.map { "\($0.code)\($0.chapter)\($0.verses.map { "\($0)" } ?? "")" } ?? book ?? "books" }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !bibleTyped.trimmingCharacters(in: .whitespaces).isEmpty {
                    bibleJump
                } else if channels.isEmpty {
                    emptyState
                } else {
                    feedScroll
                }
            }
            // A place in the Bible straight from the tab: 「요 3:16」, as a
            // printed Bible is opened (user, 2026-11-20).
            .appSearchable(
                text: $bibleTyped,
                prompt: "성경 펴기 · 요 3:16",
                drawer: true,
                suggestions: ScriptureReference.books(startingWith: bibleTyped).map {
                    SearchSuggestion(text: $0 + " ", symbol: "book.closed")
                },
                onSubmit: {
                    if let spot = ScriptureReference.lookUp(bibleTyped).flatMap(BibleSpot.init) {
                        bibleOpening = BibleOpening(spot: spot)
                    }
                }
            )
            .sheet(item: $bibleOpening) { opening in
                BibleOpenView(start: opening.spot, startBook: opening.book).pageSizedOnIPad()
            }
            #if DEBUG
            // -uiTestBible "요 3:16": the Bible opened there; 「책」 for the
            // books, 「검색 롬」 for the search box with 롬 typed.
            .onAppear {
                guard let i = DebugHarness.args.firstIndex(of: "-uiTestBible"), i + 1 < DebugHarness.args.count else { return }
                let asked = DebugHarness.args[i + 1]
                if asked == "책" { bibleOpening = BibleOpening() }
                else if asked.hasPrefix("검색 ") { bibleTyped = String(asked.dropFirst(3)) }
                else if let spot = ScriptureReference.lookUp(asked).flatMap(BibleSpot.init) { bibleOpening = BibleOpening(spot: spot) }
            }
            #endif
            .fullScreenCover(isPresented: $showReading) {
                ReadingView { showReading = false }
            }
            .bottomChrome()
            .navigationTitle("말씀")
            // Inline, because a large title plus the pinned channel bar leaves
            // a dead band roughly 200pt tall and pushes the chips off screen.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("설정")
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showAddChannel) { AddChannelView(defaultPurpose: .word) }
            .sheet(item: $reading) { passage in
                NavigationStack {
                    ScrollView { ScripturePanel(passage: passage).padding(.horizontal, 16) }
                        .navigationTitle(passage.display)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("닫기") { reading = nil }
                            }
                        }
                }
            }
            .feedRefreshable { await refresh() }
            .task {
                #if DEBUG
                print("[SolaPraise] WordFeed channels=\(channels.count) allChannels=\(allChannels.count)")
                #endif
                // Only auto-refresh when there is nothing to show; otherwise
                // the cached feed is already correct and a fetch is waste.
                if !channels.isEmpty && HomeVideos.none(in: modelContext) { await refresh() }
            }
            .onReceive(HomeVideos.saved) {
                if kept.letGoOfChanged(in: modelContext) { videosChanged &+= 1 }
            }
            .onChange(of: channels.count) { _, count in
                // First channel just added — fill the feed straight away
                // rather than making the user pull to refresh.
                guard count > 0, HomeVideos.none(in: modelContext) else { return }
                Task { await refresh() }
            }
        }
    }

    // MARK: - Feed

    private var feedScroll: some View {
        ScrollViewReader { proxy in
            scrollBody(proxy)
        }
    }

    private func scrollBody(_ proxy: ScrollViewProxy) -> some View {
        ScrollView {
            // Pinned section header rather than a top safe-area inset: the
            // inset moved vertically as the navigation chrome animated, which
            // read as the bar flickering away.
            LazyVStack(alignment: .leading, spacing: 26, pinnedViews: [.sectionHeaders]) {
                Section {
                bibleBar
                bibleOpenBar
                heroRow

                if !pinnedPlaylists.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("고정됨", systemImage: "pin.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(pinnedPlaylists) { playlist in
                            Button { Task { await openPlaylist(playlist) } } label: {
                                PlaylistBar(playlist: playlist)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                PlaylistPinButton(playlist: playlist, purpose: .word) {
                                    try? modelContext.save()
                                }
                                PlaylistMoveButton(playlist: playlist, to: .worship) {
                                    try? modelContext.save()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }

                ForEach(channels) { channel in
                    let videos = videos(for: channel)
                    if !videos.isEmpty {
                        ChannelSection(
                            channel: channel,
                            videos: videos,
                            playlists: playlists(for: channel),
                            onSelect: { video in play(video, in: videos) },
                            onSelectPlaylist: { playlist in
                                Task { await playPlaylist(playlist) }
                            },
                            onPinChanged: { try? modelContext.save() }
                        )
                        .id(channel.youtubeChannelId)
                    }
                }

                if isLoadingPlaylist {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("불러오는 중…").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
                if let playlistError {
                    Text(playlistError).font(.caption).foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                }
                if let message = feed.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                }

                FeedEndMarker(refreshedAt: feed.lastRefreshedAt, text: "여기까지입니다")
                } header: {
                    if !channels.isEmpty {
                        ChannelJumpBar(channels: channels) { channel in
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(channel.youtubeChannelId, anchor: .top)
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No channels yet", systemImage: "book.closed")
        } description: {
            Text("Add your church and QT channels — 매일성경, 주일예배, 새벽기도 — and their newest videos appear here each morning.")
        } actions: {
            Button("Add a channel") { showAddChannel = true }
                .buttonStyle(.borderedProminent)
            // The Bible opens without any channel.
            Button("성경 펴기") { bibleOpening = BibleOpening() }
        }
    }

    // MARK: - Derived data

    /// What the 말씀 search box opens: the passage typed, else the books
    /// its letters start.
    private var bibleJump: some View {
        let passage = ScriptureReference.lookUp(bibleTyped)
        let books = ScriptureReference.books(startingWith: bibleTyped)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let passage, let spot = BibleSpot(passage) {
                    Button { bibleOpening = BibleOpening(spot: spot) } label: {
                        Label("\(passage.display) 펴기", systemImage: "book")
                            .font(.dense(.headline))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                } else if !books.isEmpty {
                    ForEach(books, id: \.self) { name in
                        Button {
                            let code = ScriptureReference.canonicalCodes.first { ScriptureReference.koreanName($0) == name }
                            bibleOpening = BibleOpening(book: code)
                        } label: {
                            Label(name, systemImage: "book.closed")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                } else {
                    Text("「요 3:16」「로마서 8」「시편 23편」처럼 책과 장·절을 적으세요.")
                        .font(.dense(.footnote))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
    }

    /// 성경 펴기: the books, or where reading stopped.
    private var bibleOpenBar: some View {
        let last = BibleSpot(stored: lastOpened)
        return HStack(spacing: 8) {
            Button { bibleOpening = BibleOpening() } label: {
                Label("성경 펴기", systemImage: "book")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: last == nil ? .infinity : nil, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            if let last {
                Button { bibleOpening = BibleOpening(spot: last) } label: {
                    Label("이어 읽기 · \(last.title)", systemImage: "bookmark")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    /// The text itself, before any video.
    ///
    /// 말씀 opened straight into uploads, which put watching ahead of
    /// reading on the tab named for the word. The reading is the errand;
    /// the videos are how someone else works through it.
    private var bibleBar: some View {
        Button { showReading = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "text.book.closed.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)

                VStack(alignment: .leading, spacing: 2) {
                    Text(daily.title(for: daily.translation))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    Text(daily.isCurrentRead ? "읽음" : "오늘의 성경 읽기")
                        .font(.caption2)
                        .foregroundStyle(daily.isCurrentRead ? .green : .secondary)
                }

                Spacer(minLength: 0)

                if daily.isCurrentRead {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// One hero on a phone, two side by side on an iPad.
    ///
    /// The two are the day's two obligations and they are not the same
    /// errand: today's devotional, and last Sunday's preaching. On a phone
    /// there is only room to lead with one, so the daily one wins.
    @ViewBuilder
    private var heroRow: some View {
        let today = pinnedVideo
        let sermon = latestSermon
        if today != nil || sermon != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    if let today {
                        heroCard(today)
                    }
                    if sizeClass == .regular, let sermon,
                       sermon.videoId != today?.videoId {
                        heroCard(sermon)
                    }
                    // A card alone should not grow to fill the row. On a
                    // Monday there is no QT video, so the sermon card
                    // stretched the whole width of an iPad — one enormous
                    // thumbnail where two normal ones usually sit.
                    if sizeClass == .regular { Spacer(minLength: 0) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }

    /// One hero card, with a way straight into the passage it preaches.
    ///
    /// The reference is in the title — "(사사기 16:15-31)" — so the app can
    /// offer the text without anyone typing anything. Watching the sermon
    /// and reading the passage are the same errand, and until now the second
    /// half of it meant opening a different app.
    @ViewBuilder
    private func heroCard(_ video: CachedVideo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { play(video, in: [video]) } label: {
                PinnedVideoCard(video: video)
            }
            .buttonStyle(.plain)

            if let passage = ScriptureReference.passage(in: video.title) {
                Button { reading = passage } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "book")
                        Text(passage.display)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    // As wide as the card it belongs to. A small capsule
                    // under a large thumbnail read as something stuck on;
                    // matching the width makes it part of the card.
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.16))
                    )
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        // Half an iPad at most, so two sit side by side and one does not
        // sprawl across the whole screen.
        .frame(maxWidth: sizeClass == .regular ? 380 : .infinity, alignment: .leading)
    }

    /// Today's from the pinned channel — which on a Saturday is 토요예배,
    /// because that is what the channel published that day. Following the
    /// channel's own newest upload gets this right without the app having to
    /// know the week's shape.
    private var pinnedVideo: CachedVideo? {
        guard let pinned = channels.first(where: \.isPinned) else { return nil }
        return videos(ofChannel: pinned.youtubeChannelId).first
    }

    /// The most recent Sunday sermon cut, by the church's own title marker
    /// — among this tab's channels, where the church's is filed
    /// (DefaultChannels): the newest of each channel's newest.
    private var latestSermon: CachedVideo? {
        channels.compactMap { channel in
            videos(ofChannel: channel.youtubeChannelId).first { $0.title.contains("코너스톤교회-") }
        }
        .max { ($0.publishedAt ?? .distantPast) < ($1.publishedAt ?? .distantPast) }
    }

    /// Playlists added to 말씀 by link, from channels that have no section
    /// below. One pinned from a channel's own list is shown under that
    /// channel, and only there.
    private var pinnedPlaylists: [CachedPlaylist] {
        let shownChannels = Set(channels.map(\.youtubeChannelId))
        return allPlaylists
            .filter { $0.purposeRaw == Purpose.word.rawValue }
            .filter { playlist in !(playlist.isPinned && shownChannels.contains(playlist.channelId)) }
            .sorted { ($0.isPinned ? 0 : 1, $0.title) < ($1.isPinned ? 0 : 1, $1.title) }
    }

    private func openPlaylist(_ playlist: CachedPlaylist) async {
        guard auth.canReadYouTube else {
            playlistError = "재생목록을 열려면 Google 로그인이 필요합니다."
            return
        }
        let client = AppServices.client(auth: auth, quota: quota)
        let filter = playlist.titleFilter
        guard let items = try? await client.recentPlaylistItems(
            playlistId: playlist.playlistId,
            pages: filter == nil ? 1 : 2
        ) else {
            playlistError = "\(playlist.title): 재생목록을 불러오지 못했습니다."
            return
        }
        let queue = items.compactMap { item -> PlayableVideo? in
            guard !item.isUnavailable else { return nil }
            if let filter, !item.title.contains(filter) { return nil }
            return PlayableVideo(item: item)
        }
        guard !queue.isEmpty else {
            playlistError = "\(playlist.title): 최근 항목에서 찾지 못했습니다."
            return
        }
        host.play(queue: queue, startIndex: 0, purpose: .word)
    }

    /// Latest N for a channel, minus whatever is already a hero card.
    private func videos(for channel: Channel) -> [CachedVideo] {
        let heroIds = Set([pinnedVideo?.videoId, latestSermon?.videoId].compactMap { $0 })
        return Array(videos(ofChannel: channel.youtubeChannelId).lazy
            .filter { !heroIds.contains($0.videoId) }
            .prefix(Self.perChannelCap))
    }

    // MARK: - Actions

    private func playlists(for channel: Channel) -> [CachedPlaylist] {
        allPlaylists.filter { $0.channelId == channel.youtubeChannelId }
    }

    /// Loads a channel playlist and starts playing it.
    private func playPlaylist(_ playlist: CachedPlaylist) async {
        guard auth.canReadYouTube else {
            playlistError = "플레이리스트를 재생하려면 Google 로그인이 필요합니다."
            return
        }
        isLoadingPlaylist = true
        playlistError = nil
        defer { isLoadingPlaylist = false }

        let client = AppServices.client(auth: auth, quota: quota)
        do {
            let items = try await client.playlistItems(playlistId: playlist.playlistId)
            let queue = items.compactMap { item -> PlayableVideo? in
                guard !item.isUnavailable else { return nil }
                return PlayableVideo(item: item)
            }
            guard !queue.isEmpty else {
                playlistError = "\(playlist.title): 재생할 수 있는 영상이 없습니다."
                return
            }
            host.play(queue: queue, startIndex: 0, purpose: .word, curated: true,
                      source: playlist.titleFilter == nil ? .init(playlistId: playlist.playlistId, title: playlist.title) : nil)
        } catch {
            playlistError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func play(_ video: CachedVideo, in section: [CachedVideo]) {
        let queue = section.map {
            PlayableVideo(cached: $0)
        }
        let start = queue.firstIndex { $0.id == video.videoId } ?? 0
        host.play(queue: queue, startIndex: start, purpose: .word)
    }

    private func refresh() async {
        let client = auth.canReadYouTube ? AppServices.client(auth: auth, quota: quota) : nil
        await feed.refresh(purpose: .word, context: modelContext, client: client)
    }
}

// MARK: - Channel section

struct ChannelSection: View {
    let channel: Channel
    let videos: [CachedVideo]
    var playlists: [CachedPlaylist] = []
    let onSelect: (CachedVideo) -> Void
    var onSelectPlaylist: ((CachedPlaylist) -> Void)? = nil
    var onPinChanged: (() -> Void)? = nil

    private var columns: [GridItem] { FeedGrid.columns }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let url = channel.thumbnailURL {
                    CachedAsyncImage(url: url) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Circle().fill(.quaternary)
                    }
                    .frame(width: 22, height: 22)
                    .clipShape(Circle())
                }
                Text(channel.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(videos.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(videos) { video in
                    Button { onSelect(video) } label: { VideoCard(video: video) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)

            // Channels like 공동체성경읽기 organise by playlist, so the videos
            // alone are only half the channel. After the grid, not before:
            // the newest episode is what the 말씀 tab is for, and a strip of
            // playlists above it pushed that below the fold.
            if !playlists.isEmpty { playlistBlock }
        }
    }

    /// The playlists the reader pinned for this channel, and a way through
    /// to all of them to pin or unpin.
    ///
    /// Nothing is chosen for the reader any more. The app used to show three
    /// it picked — pinned first, then the newest worth opening — and for most
    /// channels those were lists nobody had asked for. Now a channel shows
    /// exactly what was pinned, and a channel with none shows one line.
    private var playlistBlock: some View {
        let pinned = playlists.filter(\.isPinned).sorted { $0.title < $1.title }
        return VStack(alignment: .leading, spacing: 8) {
            NavigationLink {
                ChannelPlaylistsView(channel: channel, playlists: playlists, onSelect: { playlist in
                    onSelectPlaylist?(playlist)
                }, onPinChanged: onPinChanged)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: pinned.isEmpty ? "pin" : "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.tint)
                    Text(pinned.isEmpty ? "재생목록 \(playlists.count)개 · 고정해서 여기 두기"
                                        : "고정한 재생목록")
                        .font(.footnote.weight(pinned.isEmpty ? .regular : .semibold))
                    Spacer()
                    if !pinned.isEmpty {
                        Text("전체 \(playlists.count)").font(.caption2)
                    }
                    Image(systemName: "chevron.right").font(.caption2)
                }
                .foregroundStyle(pinned.isEmpty ? Color.secondary : Color.primary)
            }
            .buttonStyle(.plain)

            if !pinned.isEmpty {
                VStack(spacing: 6) {
                    ForEach(pinned) { playlist in
                        Button { onSelectPlaylist?(playlist) } label: {
                            PlaylistBar(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            PlaylistPinButton(playlist: playlist, purpose: channel.purpose) {
                                onPinChanged?()
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }
}

