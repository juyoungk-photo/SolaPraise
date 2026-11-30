//
//  WatchScreen.swift
//  SolaPraise
//
//  The focused player screen. Deliberately bare: player, title, actions.
//  No comments, no related rail, no up-next feed. "Next" exists only when
//  you are inside a playlist, and never fires on its own — nothing here
//  advances without a tap.
//

import AVFoundation
import SwiftUI
import SwiftData

// MARK: - What can be played

struct PlayableVideo: Identifiable, Hashable {
    let id: String              // YouTube video id
    /// What tells two songs of a queue apart: the video, and where in it
    /// the song begins — a queue may hold one video twice, for two songs
    /// of it (a medley's, each a line of a 순서).
    var partId: String { start.map { "\(id)@\($0)" } ?? id }
    let title: String
    let channelTitle: String?
    let durationSeconds: Int?
    /// Carried so the player can show which upload this is — comparing
    /// versions of the same worship song is routine, and title plus channel
    /// alone does not distinguish a studio cut from a live set.
    let publishedAt: Date?
    let viewCount: Int?
    /// Which channel this came from, so the player can tell a 찬양 upload from
    /// a 말씀 one without guessing from the title.
    let channelId: String?
    /// Which tab it was started from, when that says what it is. A 말씀
    /// search result from a channel nobody filed is still 말씀, and gets the
    /// reduced player; see WatchScreen.isWorship.
    var purpose: Purpose?
    /// Where it begins, in seconds, when the link it came by names a place
    /// (YouTubeID.start) — a song of a 순서 linked into the middle of a
    /// long recording. Nil for the start. The player begins there each
    /// time the song is come to, and 「처음부터」 means there.
    var start: Int?
    /// Where it stops, when its link names that too (YouTubeID.end): the
    /// song is over there, and the queue goes on. Not common.
    var end: Int?

    init(id: String, title: String, channelTitle: String? = nil,
         durationSeconds: Int? = nil, publishedAt: Date? = nil, viewCount: Int? = nil,
         channelId: String? = nil, start: Int? = nil, end: Int? = nil) {
        self.start = start
        self.end = end
        self.id = id
        self.title = title
        self.channelTitle = channelTitle
        self.durationSeconds = durationSeconds
        self.publishedAt = publishedAt
        self.viewCount = viewCount
        self.channelId = channelId
    }

    /// Built from the cache with everything it holds.
    ///
    /// Constructing these by hand at a dozen call sites meant most of them
    /// passed only id, title and channel, so the player showed no publish date
    /// for videos whose date the app already had sitting in the cache.
    init(cached video: CachedVideo) {
        self.init(id: video.videoId,
                  title: video.title,
                  channelTitle: video.channelTitle,
                  durationSeconds: video.durationSeconds,
                  publishedAt: video.publishedAt,
                  viewCount: video.viewCount,
                  channelId: video.channelId)
    }

    /// Built from a playlist item, whose `videoPublishedAt` is the upload
    /// date — not the date it was added to the playlist.
    init?(item: YTPlaylistItem) {
        guard let id = item.videoId else { return nil }
        self.init(id: id,
                  title: item.title,
                  channelTitle: item.channelTitle,
                  publishedAt: item.contentDetails?.videoPublishedAt,
                  channelId: item.channelId)
    }

    /// i.ytimg.com serves art for every video at a fixed path, so the queue and
    /// the add-sheet can show a thumbnail without every call site having to
    /// carry one through.
    var thumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
    }
}

// MARK: - Screen

struct WatchScreen: View {
    @EnvironmentObject private var host: PlayerHost

    /// All of these read through the host, so the screen is a view onto a
    /// player that outlives it rather than the thing that owns it.
    private var queue: [PlayableVideo] { host.queue }
    private var index: Int { host.index }
    private var player: PlayerCoordinator { host.coordinator }

    @State private var addTarget: PlayableVideo?
    @State private var shareButtonFrame: CGRect?
    @StateObject private var detection = DetectionSession()
    @EnvironmentObject private var auth: GoogleAuthManager
    /// For clients only — see Unobserved.
    @Environment(\.quotaLedger) private var quota: QuotaLedger!
    @EnvironmentObject private var planning: PlanningAuth
    @Environment(\.modelContext) private var context
    @State private var worshipSet: [WorshipSetItem] = []
    /// The video `worshipSet` was read for, and each line's title as a
    /// song — read once, not on every redraw.
    @State private var worshipSetVideo: String?
    @State private var worshipSetTitles: [UUID: String] = [:]
    @State private var sheetLinks: [SheetMusicLink] = []
    @State private var managingQueue = false
    /// 책갈피 in what is playing (SongBookmarks).
    @State private var bookmarks: [SongBookmarks.Mark] = []
    @EnvironmentObject private var team: TeamStore
    @ObservedObject private var draft = SongDraft.shared
    /// A chart already up for a song, on the stand.
    @State private var standChart: ScoreStandItem?
    // `@Kept`, not `@AppStorage`: that draws the whole player again at
    // every write to the defaults, whatever the key (KeptDefault).
    @Kept("word.series.direction") private var seriesDirection = DailySeries.Direction.off.rawValue
    @State private var leadSheet: SavedSong?
    /// A channel whose page is open, from tapping its name.
    @State private var channelPage: ChannelRef?
    /// A search a suggestion chip asked for.
    @State private var searching: SearchRequest?
    /// Descriptions fetched for videos that were not in the cache, by id.
    @State private var fetchedDescription: [String: String] = [:]
    /// A whole set handed to the music stand, identified so fullScreenCover
    /// can key off it.
    private struct PerformanceSet: Identifiable {
        let id = UUID()
        let songs: [SavedSong]
    }
    @State private var performanceSet: PerformanceSet?
    @State private var hasExternalInput = AudioEngine.hasExternalInput
    @State private var startedEngineForRecording = false
    @Query private var channels: [Channel]
    @Query(sort: [SortDescriptor(\SavedSong.sourceStart)])
    private var allSongs: [SavedSong]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL


    private var current: PlayableVideo? {
        queue.indices.contains(index) ? queue[index] : nil
    }
    private var hasNext: Bool { index + 1 < queue.count }
    private var hasPrevious: Bool { index > 0 }
    private var isPlaylist: Bool { queue.count > 1 }

    /// Everything except the player itself.
    ///
    /// The video is drawn by PlayerStage and stays in one place in the view
    /// tree across both presentations. Moving it between a cover and an
    /// overlay re-parented the WKWebView, which briefly cut the audio and
    /// made the change a jump rather than a movement.
    var body: some View {
        VStack(spacing: 0) {
            header
                // Videos queued with a title alone get the upload's own.
                .task(id: host.queue.map(\.id).joined(separator: ",")) { await fillQueueDetails() }
            // What is playing stays under the player, where it belongs. It
            // used to scroll away with everything else, so reading the psalm
            // meant losing sight of which upload you were hearing — exactly
            // the thing you compare versions by.
            nowPlayingBlock
            ScrollView {
                VStack(spacing: 0) {
                    extrasBlock
                    if isPlaylist { queueBlock }
                }
                // Clear of the iPad's floating tab bar, which now stays on
                // top of the expanded player. Without this the last song in
                // a 재생목록 sat behind it.
                .padding(.bottom, AppLayout.usesCustomTabBar
                         ? AppLayout.tabBarHeight + AppLayout.floatingInset
                         : 0)
            }
        }
        .background(Color(.systemBackground))
        .onChange(of: player.didEnd) { _, ended in
            guard ended else { return }
            // Asked first, always: an unanswered 「이 영상 끝나면」 would
            // stop the next video instead.
            // Reached only when nothing comes next: a song with a next one
            // moves on where it ends (PlayerHost, advanceAtEnd).
            _ = host.takeSleepAtEnd()
            finishDetection(showSheet: SolaPraiseConfig.endBehavior == .overlay)
            if SolaPraiseConfig.endBehavior == .dismiss { host.close() }
        }
        // A video the player can never show should stop being offered.
        //
        // FeedStore has no prune: a 찬양 upload that is later deleted, made
        // private, or set to block embedding stays in the cache for good,
        // and its thumbnail keeps resolving from Google's CDN — so the feed
        // shows a perfectly normal card that says "Video unavailable" the
        // moment it is pressed, every time, forever. Checked against the
        // live channels: embeddable=true and no region or age restriction on
        // 45 recent uploads, which leaves the stale cache entry as the thing
        // actually producing this.
        //
        // Dropped on the player's own verdict rather than by polling every
        // cached video's status, which would be a call per fifty videos per
        // refresh to catch something that happens rarely.
        .onChange(of: host.coordinator.errorCode) { _, code in
            guard let code, [100, 101, 150, 152].contains(code),
                  let id = current?.id else { return }
            dropFromFeed(id)
        }
        #if DEBUG
        // -uiTestOpenSheetSearch: the 악보 검색 link, as the menu opens it,
        // ten seconds into playback.
        .task {
            guard DebugHarness.args.contains("-uiTestOpenSheetSearch") else { return }
            try? await Task.sleep(for: .seconds(10))
            guard let current,
                  let url = SheetMusicSources.plan(title: searchTitle(current), channel: current.channelTitle).searchURL else { return }
            print("[FocusPlayer] opening 악보 검색, state \(player.state)")
            openKeepingSong(url)
        }
        #endif
        .onChange(of: player.isReady) { _, ready in
            #if DEBUG

            guard ready, DebugHarness.seeksToEnd, player.duration > DebugHarness.tailSeconds else { return }
            player.seek(to: player.duration - DebugHarness.tailSeconds)
            player.play()
            #endif
        }
        .sheet(item: $addTarget) { AddToPlaylistSheet(video: $0) }
        .sheet(isPresented: $managingQueue) { QueueManageSheet() }
        // Sheets with their own NavigationStack: the player is an overlay on
        // the stage, not inside any tab's navigation, so a NavigationLink
        // from here would have nowhere to push.
        .sheet(item: $channelPage) { ref in
            NavigationStack {
                ChannelPageView(channelId: ref.id, fallbackTitle: ref.title)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("닫기") { channelPage = nil }
                        }
                    }
            }
        }
        // The same two-tier search the 찬양 tab uses: your channels first,
        // free and instant, then all of YouTube on a deliberate tap.
        .sheet(item: $searching) { request in
            HomeSearchSheet(initialQuery: request.query)
        }
        .sheet(item: $leadSheet) { song in
            NavigationStack { LeadSheetView(song: song) }
        }
        .fullScreenCover(item: $performanceSet) { set in
            PerformanceModeView(songs: set.songs)
        }
        .fullScreenCover(item: $standChart) { item in
            ScoreStandView(items: [item],
                           versions: [item.song: charts(for: item.song, videoId: nil)])
        }
        .onAppear {
            loadWorshipSet()
            hasExternalInput = AudioEngine.hasExternalInput
            host.onAdvance = { advance() }
            host.onClose = { finishAndClose() }
            #if DEBUG
            Task { await runMarkStartHarness() }
            Task { await runSetSongHarness() }
            #endif
            host.onFindAlternate = { await findPlayableAlternate() }
        }
        // Plugging an interface in mid-video should make the button appear.
        .onReceive(NotificationCenter.default.publisher(
            for: AVAudioSession.routeChangeNotification
        )) { _ in
            hasExternalInput = AudioEngine.hasExternalInput
        }
        // The song, not its place in the queue alone: a new queue chosen
        // while this screen is up begins at the place the last one was
        // at — 0 after 0 — and the page kept the last video's 찬양 순서
        // under the new one.
        .onChange(of: "\(index)|\(current?.id ?? "")") { _, _ in
            // Otherwise the next song's chords land in the previous song's
            // chart, at timestamps from a different recording.
            finishDetection(showSheet: false)
            loadWorshipSet()
        }
        // No detach here: leaving this screen for the mini player must not
        // tear the player down. Teardown belongs to host.close().
        .onDisappear {
            detection.stop()
            startedEngineForRecording = false
        }
    }

    // MARK: - Header

    /// A plain row rather than a navigation bar: the player screen has no
    /// push destinations, and a NavigationStack would have put its own chrome
    /// between the video and the metadata.
    private var header: some View {
        HStack(spacing: 16) {
            Button {
                host.dock()
            } label: { Image(systemName: "chevron.down") }
                .accessibilityLabel("작게 보기")

            Button { finishAndClose() } label: { Image(systemName: "xmark") }
                .accessibilityLabel("닫기")

            Spacer()

            if isPlaylist {
                Text("\(index + 1) / \(queue.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button { goPrevious() } label: { Image(systemName: "backward.end.fill") }
                    .disabled(!hasPrevious)
                    .accessibilityLabel("이전 곡")

                Button { advance() } label: { Image(systemName: "forward.end.fill") }
                    .disabled(!hasNext)
                    .accessibilityLabel("다음 곡")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // A tap on the wrong song: back to the one before, where it was.
        // Hung under ⏮ ⏭, over the page rather than in it: as a row under
        // the title it pushed everything down when it came and pulled it
        // back when it went, in the busiest part of the screen.
        .overlay(alignment: .bottomTrailing) {
            if let back = host.returnTo {
                Button { host.goBack() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                        Text("이전 곡 · \(ISO8601Duration.format(Int(back.at)))")
                            .monospacedDigit()
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(.regularMaterial))
                    .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.4)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("이전 곡으로: \(PlanSongTitle.split(back.video.title).title)")
                .padding(.trailing, 12)
                // Just below the row, not over ⏮ ⏭.
                .offset(y: 34)
                .transition(.opacity)
            }
        }
        .zIndex(1)
    }

    static let stageAnimation = Animation.spring(response: 0.34, dampingFraction: 0.86)

    // MARK: - Queue

    /// The rest of the playlist, in order, so you can see what is coming and
    /// jump straight to it. Scrolls with the metadata rather than pinning to
    /// the bottom — the player stays put, everything below it moves together.
    private var queueBlock: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 8) {
                Divider().padding(.top, 16)

                HStack(spacing: 8) {
                    Text("재생목록 \(queue.count)곡")
                        .font(.dense(.subheadline).weight(.semibold))
                    // Order and take out, as 순서 추가 및 조정 does — beside
                    // the count it is about, not off at the far edge.
                    if queue.count > 1 {
                        Button { managingQueue = true } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.arrow.down")
                                Text("관리")
                            }
                            .font(.dense(.caption).weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("재생목록 관리")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                ForEach(Array(queue.enumerated()), id: \.element.partId) { position, item in
                    SwipeToRemoveRow {
                        removeFromQueue(position)
                    } content: {
                        HStack(spacing: 10) {
                            Group {
                                if position == index {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .foregroundStyle(.tint)
                                } else {
                                    Text("\(position + 1)")
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .font(.dense(.caption))
                            .frame(width: 22)

                            VStack(alignment: .leading, spacing: 3) {
                                VideoMetaRow(video: item, thumbnailWidth: 72)
                                // One of several songs in its video: which,
                                // and from where. Two lines of one video —
                                // a medley's two songs — read alike without it.
                                if let span = YouTubeID.spanText(start: item.start, end: item.end) {
                                    Label([team.partTitle(forVideo: item.id, from: item.start), span]
                                            .compactMap { $0 }.joined(separator: " · "),
                                          systemImage: "flag.fill")
                                        .font(.dense(.caption2))
                                        .foregroundStyle(.tint)
                                        .lineLimit(1)
                                }
                            }

                            // Per song, not just for whatever is playing.
                            // A 콘티 is worked through one song at a time,
                            // and the chart you want is usually for the one
                            // you are about to rehearse rather than the one
                            // currently sounding.
                            // A status, not a search: whether the song has a
                            // chart up — and if so, one tap opens it on the
                            // stand. Grey with none. Searching lives under
                            // the song playing.
                            if isWorship(item) {
                                let chart = charts(for: searchTitle(item), videoId: item.id).first
                                Button { standChart = chart.map { var chart = $0; chart.videoId = item.id; return chart } } label: {
                                    Image(systemName: "music.note.list")
                                        .font(.dense(.footnote).weight(chart == nil ? .regular : .semibold))
                                        .foregroundStyle(chart == nil ? Color.secondary.opacity(0.35) : Color.accentColor)
                                        .frame(width: 36, height: 40)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(chart == nil)
                                .accessibilityLabel(chart == nil ? "올린 악보 없음" : "악보 연주 모드")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 5)
                        // Opaque, so the row slides over the delete button
                        // behind it instead of letting it show through.
                        .background(
                            position == index
                                ? Color.accentColor.opacity(0.12)
                                : Color(.systemBackground)
                        )
                        // A tap gesture rather than a Button wrapping the
                        // row: a Button takes the drag before the swipe can
                        // see it, which is why nothing moved when a queue row
                        // was pulled sideways. The same trap the playlist
                        // rows fell into.
                        .contentShape(Rectangle())
                        .onTapGesture { jump(to: position) }
                    }
                    .id(position)
                }
            }
            .padding(.bottom, 24)
            .onChange(of: index) { _, new in
                withAnimation { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    /// Jumping counts as finishing the current video for watch stats, the same
    /// as pressing Next — otherwise a skipped song is silently unrecorded.
    private func removeFromQueue(_ position: Int) {
        let nowPlayingChanged = host.remove(at: position)
        guard nowPlayingChanged, host.queue.indices.contains(host.index) else { return }
        player.load(videoId: host.queue[host.index].id)
    }

    private func jump(to position: Int) {
        guard queue.indices.contains(position), position != index else { return }
        host.index = position
        player.load(videoId: queue[position].id)
    }

    // MARK: - Metadata + actions

    private var nowPlayingBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let current {
                VStack(alignment: .leading, spacing: 4) {
                    Text(current.title)
                        .font(.headline)
                        .lineLimit(2)

                    VStack(alignment: .leading, spacing: 3) {
                        if let channel = current.channelTitle {
                            // The way to "what else have they done". Hearing a
                            // version you like is how you find a team you did
                            // not know, and the answer used to mean leaving
                            // for the YouTube app and the song behind.
                            if let channelId = current.channelId {
                                Button {
                                    channelPage = ChannelRef(id: channelId, title: channel)
                                } label: {
                                    HStack(spacing: 3) {
                                        Text(channel).font(.subheadline)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                    }
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.tint)
                            } else {
                                Text(channel).font(.subheadline)
                            }
                        }
                        metaLine(current)
                    }
                    .foregroundStyle(.secondary)
                }
            }

            actionRow

            if showsChordButton { searchSuggestionRow } else { seriesRow }

            // Unfolds directly under the player the moment 코드 is pressed.
            //
            // It used to live in extrasBlock, further down a page that
            // scrolls — below the fold on a phone. So pressing 코드 changed
            // nothing you could see: the app was already listening, and the
            // screen read as frozen. The feedback has to be where the button
            // is.
            if detection.isRecording || detection.isStarting || detection.permissionDenied || liveChordsDemo {
                chordPanel
                    .padding(.top, 10)
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
        }
        .animation(.snappy(duration: 0.25), value: detection.isRecording)
        .animation(.snappy(duration: 0.25), value: detection.isStarting)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    /// 찬양 gets the whole player — 코드, 음원, 악보 and the search row of
    /// 다른 버전 · 중심 가사 · 첫소절 — wherever it was started from: the 콘티,
    /// the 찬양 tab, its search, 홈. 말씀 and 교제 get the reduced one.
    ///
    /// Where playback started decides first, then the channel's filing.
    /// Unknown channels — a search across all of YouTube from 홈 — are 찬양,
    /// since that is where songs come from.
    private var showsChordButton: Bool { isWorship(current) }

    /// The same rule for any video — the one playing, or a row in the
    /// queue, whose 악보 and 음원 buttons follow it too.
    private func isWorship(_ video: PlayableVideo?) -> Bool {
        if let purpose = video?.purpose { return purpose == .worship }
        guard let channelId = video?.channelId else { return true }
        guard let channel = channels.first(where: { $0.youtubeChannelId == channelId })
        else { return true }
        return channel.purpose == .worship
    }

    // MARK: - Where this song leads

    // MARK: - 이어 듣기

    /// A daily episode — 모닝워십, 매일성경 — continues to the day before or
    /// the day after, as chosen here and remembered. See DailySeries.
    @ViewBuilder
    private var seriesRow: some View {
        if let current, seriesQueue(for: current, direction: .previous) != nil {
            HStack(spacing: 10) {
                Label("이어 듣기", systemImage: "text.line.first.and.arrowtriangle.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Picker("이어 듣기", selection: Binding(
                    get: { seriesDirection },
                    set: { seriesDirection = $0; applySeries(to: current) })) {
                    Text("끔").tag(DailySeries.Direction.off.rawValue)
                    Text("◀ 전날").tag(DailySeries.Direction.previous.rawValue)
                    Text("다음날 ▶").tag(DailySeries.Direction.next.rawValue)
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            // Played alone — a hero card, a search result — it picks up the
            // run once it is on.
            .task(id: current.id) {
                if host.queue.count == 1 { applySeries(to: current) }
            }
        }
    }

    private func seriesQueue(for video: PlayableVideo,
                             direction: DailySeries.Direction) -> (videos: [CachedVideo], start: Int)? {
        let id = video.id
        guard let own = (try? context.fetch(FetchDescriptor<CachedVideo>(
            predicate: #Predicate { $0.videoId == id })))?.first,
              let channel = own.channelId else { return nil }
        let siblings = (try? context.fetch(FetchDescriptor<CachedVideo>(
            predicate: #Predicate { $0.channelId == channel }))) ?? []
        return DailySeries.queue(for: own, among: siblings, direction: direction,
                                 title: \.title, channel: \.channelId, id: \.videoId)
    }

    private func applySeries(to video: PlayableVideo) {
        guard let direction = DailySeries.Direction(rawValue: seriesDirection), direction != .off,
              let run = seriesQueue(for: video, direction: direction) else { return }
        host.play(queue: run.videos.map(PlayableVideo.init(cached:)), startIndex: run.start, purpose: .word)
    }

    /// 다른 버전 · 찬송가 · 중심 가사 · 첫소절 · 말씀 — see SongSearchSuggestions.
    ///
    /// Only on 찬양: a sermon or a reading has no "other version" to find,
    /// and the same rule already keeps 코드 off them.
    @ViewBuilder
    private var searchSuggestionRow: some View {
        if let current {
            // A zero-height anchor, so the task runs even while there are no
            // chips — an empty `if` is no view, and a task on it never runs.
            VStack(spacing: 0) {
                Color.clear.frame(height: 0)
                suggestionChips(for: current)
            }
                // Outside the chips: a video not in the cache — every search
                // result — has no description until this fetches it, and
                // with the task inside, an empty row never asked. That is
                // why the 콘티 player had the row and the search player not.
                .task(id: current.id) { await loadDescriptionIfNeeded() }
        }
    }

    /// The song this video is, when a person has said: chosen in 곡 제목
    /// 확인 on this device, else the team's 순서 title for it — for the
    /// part of the video being played, where a name was given to a part.
    /// Searches, 악보, 음원 and 콘티에 추가 go by it; nil leaves them to
    /// the reading.
    private func namedSong(_ video: PlayableVideo) -> String? {
        SongTitleChoices.title(for: video.id, from: video.start, to: video.end)
            ?? team.songTitle(forVideo: video.id, from: video.start)
    }

    /// The song this video goes into 담아 둔 곡 as: the index's song for
    /// it, else the named song, else the video's title tidied as the sheet
    /// would have it — a song, not 「… | LIVE | 팀」.
    private func draftTitle(_ video: PlayableVideo) -> String {
        partSong(video)
            ?? SongIndexStore.shared.built.entry(video: video.id)?.title
            ?? namedSong(video)
            ?? PlanSongTitle.forSheet(video.title, channel: video.channelTitle).title
    }

    /// The title things are searched by: the named song, else the video's.
    private func searchTitle(_ video: PlayableVideo) -> String {
        partSong(video) ?? namedSong(video) ?? video.title
    }

    /// The song a marked part of a video is, where the video holds
    /// several: as this device named that very part (곡 정보, 곡 제목
    /// 확인), else as the team's 순서 names it on a line of its own (the
    /// leader's wording), else as the channel's 찬양 순서 does. Before
    /// any name the whole video goes by. Nil for a video played whole.
    private func partSong(_ video: PlayableVideo) -> String? {
        guard video.start != nil || video.end != nil else { return nil }
        return SongTitleChoices.partTitle(for: video.id, from: video.start, to: video.end)
            ?? team.partTitle(forVideo: video.id, from: video.start)
            ?? setSong(video)?.title
    }

    /// The line of the channel's own 찬양 순서 that the marked part of
    /// this video is — a video of several songs, one of them marked or
    /// come to by a link into it. That line's title is then the song, for
    /// 담아 두기, 콘티에 추가, 악보 and searches, before any name the
    /// whole video goes by: the mark says which part, and a name given to
    /// the video cannot. Nil while nothing is marked.
    private func setSong(_ video: PlayableVideo) -> (item: WorshipSetItem, title: String)? {
        guard video.id == current?.id, video.id == worshipSetVideo,
              let item = WorshipSetParser.item(from: video.start, to: video.end, in: worshipSet)
        else { return nil }
        return (item, worshipSetTitles[item.id] ?? item.title)
    }

    @ViewBuilder
    private func suggestionChips(for current: PlayableVideo) -> some View {
        let suggestions = SongSearchSuggestions.make(
            title: current.title, description: descriptionForSuggestions,
            channel: current.channelTitle, song: partSong(current) ?? namedSong(current))
        if !suggestions.isEmpty || showsChordButton || DevGate.isUnlocked(auth: auth, planning: planning) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // 악보 검색 first, on 찬양. It was a full-width card of
                    // its own under the date; here it is one chip among the
                    // searches it belongs with. Where the team's own chart is
                    // known — a link in the description, or a store the
                    // team sells from — it says 공식 on the chip: a signal
                    // worth more than any search result.
                    if showsChordButton {
                        let official = !sheetLinks.isEmpty
                            || SheetMusicSources.publisher(channel: current.channelTitle, title: searchTitle(current)) != nil
                        // Searched in the app's finder: the song plays on
                        // underneath, and the chart found opens on the stand.
                        SheetMusicMenu(title: searchTitle(current), channel: current.channelTitle, published: sheetLinks,
                                       videoId: current.id) {
                            HStack(spacing: 5) {
                                Label("악보 검색", systemImage: "doc.text.magnifyingglass")
                                    .labelStyle(.titleAndIcon)
                                if official {
                                    Text("공식")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.green))
                                }
                            }
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                            .foregroundStyle(Color.accentColor)
                        }
                        .accessibilityLabel(official ? "악보 검색, 공식 악보 있음" : "악보 검색")
                    }
                    // 음원 찾기, as one chip at the head of the row rather
                    // than a full-width row of its own. Development only —
                    // AudioSourceMenu hides itself otherwise.
                    AudioSourceMenu(title: searchTitle(current), seconds: current.durationSeconds,
                                    artist: current.channelTitle) {
                        Label("음원", systemImage: "waveform.badge.magnifyingglass")
                            .labelStyle(.titleAndIcon)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                            .foregroundStyle(Color.accentColor)
                    }
                    if !suggestions.isEmpty {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    // Each search two ways: for other uploads in YouTube, or
                    // on the web — where the lyrics, the story behind a song
                    // and its 악보 are.
                    ForEach(suggestions) { suggestion in
                        Menu {
                            Button {
                                searching = SearchRequest(query: suggestion.query)
                            } label: {
                                Label("YouTube에서 찾기", systemImage: "play.rectangle")
                            }
                            Button {
                                if let url = Self.googleURL(suggestion.query) { openKeepingSong(url) }
                            } label: {
                                Label("Google에서 찾기", systemImage: "globe")
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(suggestion.caption)
                                    .foregroundStyle(.secondary)
                                Text(suggestion.label)
                                    .lineLimit(1)
                            }
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color(.secondarySystemBackground)))
                        }
                        .menuOrder(.fixed)
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// The description, from the cache when the video is cached, otherwise
    /// fetched once. One unit, and only for 찬양 being played — the lyrics
    /// in it are what 중심 가사 and 첫소절 are read from.
    private var descriptionForSuggestions: String? {
        guard let current else { return nil }
        if let fetched = fetchedDescription[current.id] { return fetched }
        let id = current.id
        return (try? context.fetch(FetchDescriptor<CachedVideo>(
            predicate: #Predicate { $0.videoId == id }
        )).first)?.descriptionText
    }

    static func googleURL(_ query: String) -> URL? {
        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        return components?.url
    }

    /// The clip's own title, channel, date, length and views for queued
    /// videos that came with a title alone: from the cache when it has
    /// them, else one request for all of them (a unit per 50).
    private func fillQueueDetails() async {
        let missing = host.queue.filter { $0.publishedAt == nil }.map(\.id)
        guard !missing.isEmpty else { return }
        var found: [PlayableVideo] = []
        var unknown: [String] = []
        for id in missing {
            if let cached = try? context.fetch(FetchDescriptor<CachedVideo>(
                predicate: #Predicate { $0.videoId == id })).first, cached.publishedAt != nil {
                found.append(PlayableVideo(cached: cached))
            } else {
                unknown.append(id)
            }
        }
        if !unknown.isEmpty {
            let client = AppServices.client(auth: auth, quota: quota)
            for start in stride(from: 0, to: unknown.count, by: 50) {
                let ids = Array(unknown[start..<min(start + 50, unknown.count)])
                guard let videos = try? await client.videos(ids: ids) else { continue }
                found += videos.map { video in
                    PlayableVideo(id: video.id, title: video.snippet?.title ?? "",
                                  channelTitle: video.snippet?.channelTitle,
                                  durationSeconds: video.durationSeconds,
                                  publishedAt: video.snippet?.publishedAt,
                                  viewCount: video.viewCount,
                                  channelId: video.snippet?.channelId)
                }
            }
        }
        host.fillDetails(found.filter { !$0.title.isEmpty })
    }

    private func loadDescriptionIfNeeded() async {
        guard let current, descriptionForSuggestions == nil,
              fetchedDescription[current.id] == nil else { return }
        let client = AppServices.client(auth: auth, quota: quota)
        guard let video = try? await client.videos(ids: [current.id]).first else { return }
        fetchedDescription[current.id] = video.snippet?.description ?? ""
        // A video come to by a link is in no cache: its 찬양 순서 is read
        // from what was just fetched.
        loadWorshipSet()
    }

    /// The facts that separate one upload of a worship song from another.
    ///
    /// The date is absolute AND relative: "2019년 5월 3일" says which release
    /// this is, "6년 전" says at a glance how old it is, and a title very
    /// often carries neither.
    @ViewBuilder
    private func metaLine(_ video: PlayableVideo) -> some View {
        HStack(spacing: 6) {
            if let published = video.publishedAt {
                Text(published, format: .dateTime.year().month().day())
                Text(published, format: .relative(presentation: .named))
                    .foregroundStyle(.tertiary)
            } else {
                Text("게시일 정보 없음").foregroundStyle(.tertiary)
            }
            if let secs = video.durationSeconds {
                Text("·")
                Text(ISO8601Duration.format(secs)).monospacedDigit()
            }
            if let views = video.viewCount {
                Text("·")
                Text("조회 \(Self.compactCount(views))").monospacedDigit()
            }
        }
        .font(.caption)
    }

    private var actionRow: some View {
        // Scrollable, and every label fixed at its natural width.
        //
        // The row has grown to five buttons. On an iPad the stack still
        // overflowed, and SwiftUI answers an overflowing HStack by squeezing
        // its children — so the labels were truncated rather than a button
        // dropped, and 「콘티에 추가」 came out cut. A button whose name is cut
        // is a button you have to guess at.
        ScrollView(.horizontal, showsIndicators: false) {
            actionButtons
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// 「여기부터」: marks where this song begins — the place playing now —
    /// in a video that holds more than the song: a set, a medley, a long
    /// introduction. Shown as 「4:58부터」 once marked; from then 담아 두기
    /// and 콘티에 추가 take the place with the video, and a song already
    /// kept as this video follows the mark.
    ///
    /// A button of its own, pressed at the moment — not a choice inside
    /// 콘티에 추가: by the time a menu is open and a service picked, the
    /// place has gone by. Third in the row, where it is on the screen of
    /// an iPhone without scrolling, after the two it serves (user,
    /// 2026-11-28: 「타임스탬프가 포함된 이 앱의 플레이리스트」).
    ///
    /// Where it stops — 「여기까지」 — is in the marked button's menu, and
    /// under a long press before anything is marked: needed now and then,
    /// not often (user, 2026-11-28), so it takes no place in the row.
    @ViewBuilder
    private func startButton(_ current: PlayableVideo) -> some View {
        if let span = YouTubeID.spanText(start: current.start, end: current.end) {
            Menu {
                Button { markStart(at: player.currentTime, of: current) } label: {
                    Label("여기부터 — 시작을 지금 위치로", systemImage: "flag")
                }
                Button { markEnd(at: player.currentTime, of: current) } label: {
                    Label("여기까지 — 끝을 지금 위치로", systemImage: "flag.checkered")
                }
                if current.end != nil {
                    Button { markEnd(at: nil, of: current) } label: {
                        Label("끝 표시 지우기 — 영상 끝까지", systemImage: "arrow.right.to.line")
                    }
                }
                if current.start != nil {
                    Button(role: .destructive) { markStart(at: nil, of: current) } label: {
                        Label("시작 표시 지우기 — 처음부터", systemImage: "flag.slash")
                    }
                }
            } label: {
                Label(span, systemImage: "flag.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("이 곡의 구간 \(span) — 바꾸기")
        } else {
            Button { markStart(at: player.currentTime, of: current) } label: {
                Label("여기부터", systemImage: "flag")
            }
            .buttonStyle(.bordered)
            .contextMenu {
                Button { markEnd(at: player.currentTime, of: current) } label: {
                    Label("여기까지 — 끝을 지금 위치로", systemImage: "flag.checkered")
                }
            }
            .accessibilityLabel("지금 위치를 이 곡의 시작으로 표시")
        }
    }

    private func markEnd(at position: Double?, of current: PlayableVideo) {
        let seconds = position.map { Int($0) }
        if let seconds, seconds <= (current.start ?? 0) + 1 {
            Toast.shared.show("끝은 시작보다 뒤에서 눌러 주세요", symbol: "flag.checkered", tint: .secondary)
            return
        }
        host.markEnd(seconds)
        draft.setSpan(start: current.start, end: seconds, for: draftTitle(current), video: current.id)
        if let seconds {
            Toast.shared.show("이 곡은 \(YouTubeID.clockText(seconds))까지 — 거기서 다음 곡으로 넘어갑니다",
                              symbol: "flag.checkered")
        } else {
            Toast.shared.show("끝 표시를 지웠습니다", symbol: "arrow.right.to.line")
        }
    }

    /// 담아 두기, and back out of it: this video as the song's version,
    /// with where it begins when a place is marked or its link named one.
    private func keep(_ current: PlayableVideo) {
        let song = draftTitle(current)
        let kept = draft.contains(song)
        draft.toggle(song, video: current.id, start: current.start, end: current.end)
        Toast.shared.show(kept ? "담아 둔 곡에서 뺐습니다"
                          : "「\(song)」 담아 두었습니다"
                            + (YouTubeID.spanText(start: current.start, end: current.end).map { " · \($0)" } ?? ""),
                          symbol: kept ? "tray" : "tray.and.arrow.down.fill")
    }

    #if DEBUG
    /// -uiTestSetSong N: 「이 곡만」 on line N of the description's 찬양
    /// 순서 (−1: no press, the link's place alone), 담아 두기, the song
    /// into the first coming service, the player closed
    /// (DebugHarness.setSongLine).
    private func runSetSongHarness() async {
        guard let lines = DebugHarness.setSongLines else { return }
        for _ in 0..<100 where worshipSet.isEmpty {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
        }
        print("[Harness] 찬양 순서: " + worshipSet.map { "\($0.timeLabel) \($0.title)" }.joined(separator: " | "))
        for line in lines {
            guard let playing = current else { return }
            // The line already marked is pressed off by a second press:
            // pressed only when it is not the one marked.
            if worshipSet.indices.contains(line), setSong(playing)?.item.id != worshipSet[line].id {
                markSetSong(worshipSet[line], of: playing)
            }
            try? await Task.sleep(for: .seconds(6))
            guard let marked = current else { return }
            print("[Harness] song 「\(searchTitle(marked))」 kept as 「\(draftTitle(marked))」, "
                  + "\(marked.start ?? 0)s to \(marked.end.map(String.init) ?? "the end"), at \(Int(player.currentTime))s")
            if DebugHarness.args.contains("-uiTestSetSongStay") { continue }
            if !draft.contains(draftTitle(marked)) { keep(marked) }
            if let service = team.upcomingForConti.first(where: team.mayEditConti), let sheetId = TeamSheetSource.current {
                let result = await team.appendSong(title: searchTitle(marked), videoId: marked.id,
                                                   key: setSong(marked)?.item.key,
                                                   channel: marked.channelTitle, start: marked.start,
                                                   end: marked.end, to: service, sheetId: sheetId)
                print("[Harness] 콘티에 추가 「\(searchTitle(marked))」: \(result)")
            }
        }
        if DebugHarness.args.contains("-uiTestSetSongStay") { return }
        try? await Task.sleep(for: .seconds(4))
        host.close()
    }

    /// -uiTestMarkStart N: 「여기부터」 at N seconds, 담아 두기, the song
    /// into the first coming service this person plays in, then the
    /// player closed so the tab under it shows (DebugHarness.markStartAt).
    private func runMarkStartHarness() async {
        guard let at = DebugHarness.markStartAt else { return }
        while player.currentTime < Double(at) {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
        }
        guard let playing = current else { return }
        markStart(at: player.currentTime, of: playing)
        if let endAt = DebugHarness.markEndAt {
            while player.currentTime < Double(endAt) {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            if let started = current { markEnd(at: player.currentTime, of: started) }
        }
        try? await Task.sleep(for: .seconds(2))
        guard let marked = current else { return }
        print("[Harness] marked \(marked.id) from \(marked.start ?? 0)s to \(marked.end.map(String.init) ?? "the end")")
        keep(marked)
        if let service = team.upcomingForConti.first(where: team.mayEditConti), let sheetId = TeamSheetSource.current {
            let result = await team.appendSong(title: searchTitle(marked), videoId: marked.id, key: nil,
                                               channel: marked.channelTitle, start: marked.start,
                                               end: marked.end, to: service, sheetId: sheetId)
            print("[Harness] 콘티에 추가: \(result)")
        }
        try? await Task.sleep(for: .seconds(4))
        host.close()
    }
    #endif

    private func markStart(at position: Double?, of current: PlayableVideo) {
        let seconds = position.map { Int($0) }
        if let seconds, seconds < 1 {
            Toast.shared.show("곡이 시작되는 곳에서 눌러 주세요", symbol: "flag", tint: .secondary)
            return
        }
        host.markStart(seconds)
        // A song already kept as this video begins where it is now marked;
        // an end the new start has passed goes with it (PlayerHost.markStart).
        let end = current.end.flatMap { $0 > (seconds ?? 0) ? $0 : nil }
        draft.setSpan(start: seconds, end: end, for: draftTitle(current), video: current.id)
        // A service's recording: the place is where its 찬양 begins, kept
        // for the 예배 실황 row that opens it (ServiceRecordingStore —
        // which keeps nothing for a video that is no recording).
        ServiceRecordingStore.shared.mark(seconds, video: current.id)
        if let seconds {
            Toast.shared.show("이 곡은 \(YouTubeID.clockText(seconds))부터 — 담아 두기·콘티에 함께 들어갑니다",
                              symbol: "flag.fill")
        } else {
            Toast.shared.show("시작 위치 표시를 지웠습니다", symbol: "flag.slash")
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 10) {
            // 담아 두기 first (user, 2026-11-20): one's own list, kept on
            // this device, this video as the version — the same list the
            // song page fills (SongDraft), played from 「담아 둔 곡」.
            // For everyone: nothing is written anywhere.
            if showsChordButton, let current {
                let song = draftTitle(current)
                let kept = draft.contains(song)
                Button { keep(current) } label: {
                    Label(kept ? "담아 둠" : "담아 두기",
                          systemImage: kept ? "checkmark.circle.fill" : "tray.and.arrow.down")
                }
                .buttonStyle(.bordered)
            }

            // Deciding a song belongs on Sunday happens while listening
            // to it, so the action lives next to the player, near the
            // front: as the sixth button it sat past the edge of an
            // iPhone, in a row that shows no sign of scrolling, and read as
            // missing.
            if showsChordButton, let current {
                AddToServiceMenu(
                    title: searchTitle(current),
                    videoId: current.id,
                    // The key the team put up, not one a listening run
                    // detected: that beat the team's last key (lastKey).
                    key: setSong(current)?.item.key ?? existingSheet(forVideo: current.id)?.publishedKey,
                    channel: current.channelTitle,
                    start: current.start,
                    end: current.end
                ) {
                    Label("콘티에 추가", systemImage: "calendar.badge.plus")
                }
                .buttonStyle(.bordered)

                startButton(current)
            }

            Button {
                addTarget = current
            } label: {
                Label("Playlist", systemImage: "plus.circle")
            }
            .buttonStyle(.bordered)
            .disabled(current == nil)

            // Share, though YouTube's player has its own: that one shows only
            // while YouTube's controls are up, and reads as missing from the
            // row where every other action is.
            // Presented by UIKit from the top: a ShareLink inside the player
            // stage, an overlay, did nothing when tapped.
            if let current {
                Button {
                    SharePresenter.present(items: [current.title, URL(string: "https://youtu.be/\(current.id)")!],
                                           anchor: shareButtonFrame)
                } label: {
                    Label("공유", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                // Where the iPad popover points.
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { shareButtonFrame = geo.frame(in: .global) }
                        .onChange(of: geo.frame(in: .global)) { _, frame in shareButtonFrame = frame }
                })
            }

            // 책갈피: places in this video to come back to — the same marks
            // the chart's player row shows for the song.
            if let current {
                SongBookmarkMenu(videoId: current.id, marks: $bookmarks, canMark: true,
                                 now: { player.currentTime },
                                 jump: { player.seek(to: $0) }) { hasMarks in
                    Label(hasMarks ? "책갈피 \(bookmarks.count)" : "책갈피",
                          systemImage: hasMarks ? "bookmark.fill" : "bookmark")
                }
                .buttonStyle(.bordered)
                .task(id: current.id) { bookmarks = SongBookmarks.load(current.id) }
            }

            // PiP: the embed offers none.
            PictureInPictureButton(coordinator: player)

            SleepTimerButton()

            // Recording while the video plays.
            //
            // Offered only with an interface connected, because it is only
            // meaningful then: what gets written is the INPUT — you playing
            // along — not the app's output. On the built-in microphone that
            // would be a room recording of a tablet speaker, which is worth
            // nothing to anybody.
            if hasExternalInput {
                Button {
                    if detection.audio.isWritingFile { stopSideRecording() }
                    else { startSideRecording() }
                } label: {
                    Label(
                        detection.audio.isWritingFile
                            ? clock(detection.audio.recordedSeconds)
                            : "녹음",
                        systemImage: detection.audio.isWritingFile
                            ? "stop.circle" : "record.circle"
                    )
                    .monospacedDigit()
                }
                .buttonStyle(.bordered)
                .tint(detection.audio.isWritingFile ? .red : .accentColor)
            }

            // 코드 is for 찬양. A QT or a psalm reading has nothing to
            // detect, and the button only invited a pointless wait there.
            // It is also still under development — see DevGate.
            if showsChordButton, DevGate.isUnlocked(auth: auth, planning: planning) {
                Button {
                    if detection.isStarting {
                        detection.cancelStart()
                    } else if detection.isRecording {
                        finishDetection(showSheet: true)
                    } else {
                        startDetection()
                    }
                } label: {
                    if detection.isStarting {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("취소")
                        }
                    } else {
                        Label(
                            detection.isRecording ? "정지" : "코드",
                            systemImage: detection.isRecording ? "stop.circle" : "music.note"
                        )
                    }
                }
                .buttonStyle(.bordered)
                .tint(detection.isRecording || detection.isStarting ? .red : .accentColor)
                .disabled(current == nil)
            }
        }
        .font(.subheadline)
        .controlSize(.small)
        // Each button keeps its own width instead of being compressed to
        // fit — the scroll view is what absorbs the overflow now.
        .fixedSize(horizontal: true, vertical: false)
        .padding(.vertical, 1)
    }

    /// Everything that is worth reading but not worth pinning.
    private var extrasBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            // A reading or a sermon shows one static frame for an hour, and
            // the passage it is working through is named in the title. Any
            // book, not just the Psalms — 모닝워십 walks 사사기 for weeks.
            if let passage = current.flatMap({ ScriptureReference.passage(in: $0.title) }) {
                ScripturePanel(passage: passage, openOutside: openKeepingSong)
            }

            // The team's charts for this song first, then any the app made
            // by listening.
            if let current, !sheetsForThisVideo.isEmpty || !charts(for: searchTitle(current), videoId: current.id).isEmpty {
                savedSheetsList
            }

            if !worshipSet.isEmpty {
                worshipSetList
            }

            // 악보 검색 is a chip at the head of the search row now — see
            // suggestionChips.
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    /// Opens a page outside the app with the song still going: into PiP
    /// first, then — once the floating window has had a moment to start —
    /// the page. Coming back closes the window again.
    private func openKeepingSong(_ url: URL) {
        if host.coordinator.carryIntoPictureInPicture() {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                await UIApplication.shared.open(url)
            }
        } else {
            UIApplication.shared.open(url)
        }
    }

    /// 12,300 → "1.2만", 4,500,000 → "450만"
    static func compactCount(_ n: Int) -> String {
        switch n {
        case 100_000_000...: return String(format: "%.1f억", Double(n) / 100_000_000)
        case 10_000...:      return String(format: "%.0f만", Double(n) / 10_000)
        case 1_000...:       return String(format: "%.1f천", Double(n) / 1_000)
        default:             return "\(n)"
        }
    }

    // MARK: - Sheets already made from this video

    /// Charts this video has already produced.
    ///
    /// Without this a detection run vanished into 악보 and the video had no
    /// memory of it, so the only way to tell whether a set had been analysed
    /// was to analyse it again.
    private var sheetsForThisVideo: [SavedSong] {
        guard let id = current?.id else { return [] }
        return allSongs.filter { $0.videoId == id }
    }

    /// Charts up for a song — attached on a 콘티, a 콘티 file's pages, or
    /// kept in 작업실 (ChartLookup).
    private func charts(for title: String, videoId: String?) -> [ScoreStandItem] {
        ChartLookup.charts(videoId: videoId, title: title, team: team)
    }

    private var savedSheetsList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("이 영상의 악보")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !sheetsForThisVideo.isEmpty {
                    Button { performanceSet = PerformanceSet(songs: sheetsForThisVideo) } label: {
                        Label("연주 모드", systemImage: "music.note.tv")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            // Uploaded: each opens on the stand, in the 순서's key.
            // By the named song, as the section's own check: a chart filed
            // under the chosen title showed the header with no rows.
            ForEach(current.map { charts(for: searchTitle($0), videoId: $0.id) } ?? []) { chart in
                Button {
                    var chart = chart
                    chart.videoId = current?.id
                    standChart = chart
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "music.note.list")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(chart.versionLabel ?? chart.attachment.name)
                                .font(.footnote)
                                .lineLimit(1)
                                .foregroundStyle(Color.primary)
                            Text([chart.teamKey.map { "연주 키 \($0)" },
                                  chart.attachment.fileId.hasPrefix("local-") ? "작업실" : "팀 악보"]
                                    .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text("연주 모드").font(.caption2.weight(.semibold)).foregroundStyle(.tint)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            ForEach(sheetsForThisVideo) { song in
                Button { leadSheet = song } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "music.quarternote.3")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title)
                                .font(.footnote)
                                .lineLimit(1)
                                .foregroundStyle(Color.primary)
                            HStack(spacing: 5) {
                                if let key = song.keyLabel {
                                    Text(key)
                                    if song.keyIsPublished {
                                        Text("공식").foregroundStyle(.green)
                                    }
                                }
                                if song.hasLyrics { Text("· 가사") }
                                Text("· ^[\(song.chords.count) chord](inflect: true)")
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 0)

                        if song.sourceStart > 0 {
                            Button {
                                player.seek(to: song.sourceStart)
                                player.play()
                            } label: {
                                Image(systemName: "arrow.turn.down.right")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.tint)
                        }
                        // Detection is a guess, and a wrong chart is worth
                        // less than none — it has to be removable where you
                        // are looking at it, not three screens away in
                        // 작업실. Nothing leaves the device, so there is no
                        // undo bar: running it again is cheap.
                        Button(role: .destructive) {
                            delete(song)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .accessibilityLabel("악보 삭제")

                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Removes a video the player has just refused from the cached feed.
    ///
    /// The cache only, never the playlist or the sheet: this says "the app
    /// cannot show this", which is not the same as "the team did not choose
    /// it". A 콘티 row keeps its song, and the next feed refresh will bring
    /// the video back if YouTube was simply having a bad minute.
    private func dropFromFeed(_ videoId: String) {
        let descriptor = FetchDescriptor<CachedVideo>(
            predicate: #Predicate { $0.videoId == videoId }
        )
        guard let stale = try? modelContext.fetch(descriptor), !stale.isEmpty else { return }
        for video in stale { modelContext.delete(video) }
        try? modelContext.save()
    }

    private func delete(_ song: SavedSong) {
        if leadSheet?.id == song.id { leadSheet = nil }
        modelContext.delete(song)
        try? modelContext.save()
    }

    // MARK: - Published worship set

    /// The set list the channel published in its description: song order,
    /// start times and the key they actually played in. Tapping jumps there.
    private var worshipSetList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("찬양 순서")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            let marked = current.flatMap { setSong($0)?.item.id }
            ForEach(worshipSet) { item in
                HStack(spacing: 6) {
                    Button {
                        player.seek(to: item.start)
                        player.play()
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.timeLabel)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                                .frame(minWidth: 44, alignment: .leading)

                            Text(item.title)
                                .font(.footnote.weight(item.id == marked ? .semibold : .regular))
                                .lineLimit(1)
                                .foregroundStyle(Color.primary)

                            Spacer(minLength: 4)

                            if let key = item.key {
                                Text(key)
                                    .font(.caption.weight(.semibold).monospaced())
                                    .foregroundStyle(Color.primary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(Color(.secondarySystemBackground))
                                    )
                            }
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)

                    // 「이 곡만」: this line as the song — its start and,
                    // where another line follows, its end — so 담아 두기 and
                    // 콘티에 추가 take the one song out of a video of
                    // several. On both devices, beside every line.
                    if showsChordButton, let current {
                        Button { markSetSong(item, of: current) } label: {
                            Image(systemName: item.id == marked ? "flag.fill" : "flag")
                                .font(.footnote)
                                .foregroundStyle(item.id == marked ? Color.accentColor : Color.secondary)
                                .frame(width: 32, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.id == marked
                            ? "\(item.title) — 구간 표시 지우기"
                            : "\(item.title) — 이 곡만 구간으로 표시")
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground).opacity(0.6))
        )
    }

    /// Where this worship team publishes its own 악보 — the authoritative
    /// chart, rather than an estimate of one.
    private var sheetMusicRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("공식 악보")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(sheetLinks) { link in
                Button {
                    openURL(link.url)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.richtext")
                            .foregroundStyle(Color.accentColor)
                        Text(link.label)
                            .font(.footnote)
                            .lineLimit(1)
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.forward.square")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground).opacity(0.6))
        )
    }

    private func loadWorshipSet() {
        guard let current else {
            worshipSet = []; worshipSetVideo = nil; worshipSetTitles = [:]; sheetLinks = []
            return
        }
        // The cache's description, else the one fetched for this video
        // (loadDescriptionIfNeeded) — a pasted link's video is not cached.
        let description = descriptionForSuggestions ?? ""
        let items = WorshipSetParser.parse(description)
        worshipSet = items
        worshipSetVideo = current.id
        // 「나는 예배자입니다 I'm a Worshipper」 as the song it is; a line
        // that is two songs, or none (「말씀」), as it is written.
        worshipSetTitles = Dictionary(uniqueKeysWithValues: items.map { item in
            let songs = SongIndex.songParts(item.title, channel: current.channelTitle)
            return (item.id, songs.count == 1 ? songs[0] : item.title)
        })
        sheetLinks = WorshipSetParser.sheetMusicLinks(description)
    }

    /// 「이 곡만」 on a line of the 찬양 순서: the song is from that line
    /// to the next, and plays from its start. On the line already marked,
    /// the marks come off and the video is whole again.
    private func markSetSong(_ item: WorshipSetItem, of current: PlayableVideo) {
        if setSong(current)?.item.id == item.id {
            host.markEnd(nil)
            host.markStart(nil)
            Toast.shared.show("구간 표시를 지웠습니다 — 영상 전체", symbol: "flag.slash")
            return
        }
        let start = Int(item.start)
        let end = WorshipSetParser.end(of: item, in: worshipSet)
        // Marked while playing past it, an end is for the next time
        // (songEndMarkedHere) — and the seek to the line's start, below,
        // is that next time.
        host.markStart(start)
        host.markEnd(end)
        let title = worshipSetTitles[item.id] ?? item.title
        draft.setSpan(start: start, end: end, for: title, video: current.id)
        player.seek(to: item.start)
        player.play()
        let span = YouTubeID.spanText(start: start, end: end)
        Toast.shared.show("「\(title)」" + (span.map { " \($0)" } ?? "") + " — 담아 두기·콘티에 이 곡으로 들어갑니다",
                          symbol: "flag.fill")
    }

    // MARK: - Finding a playable upload

    /// Searches for another upload of the same song that permits embedding.
    /// Costs one search (100 units), so it is a deliberate tap rather than
    /// something that fires automatically on every blocked video.
    private func findPlayableAlternate() async {
        guard let current else { return }
        // Search runs on the app's API key, signed in or not; only a build
        // without one needs the sign-in, and says so — not as if playing
        // or searching always asked for an account.
        guard auth.canReadYouTube else {
            host.alternateError = "이 빌드에는 YouTube 검색 키가 없어, 다른 영상을 찾으려면 YouTube 로그인이 필요합니다."
            return
        }
        host.isFindingAlternate = true
        host.alternateError = nil
        defer { host.isFindingAlternate = false }

        // Strip bracketed prefixes and channel suffixes so the query is the
        // song, not the uploader's decoration.
        var query = searchTitle(current)
        query = query.replacingOccurrences(
            of: "\\[[^\\]]*\\]", with: " ", options: .regularExpression
        )
        query = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let client = AppServices.client(auth: auth, quota: quota)
        do {
            // search already requests videoEmbeddable=true, so anything
            // returned here is playable in-app.
            let results = try await client.search(query: query, maxResults: 10)
            guard let match = results.first(where: { $0.videoId != nil && $0.videoId != current.id }),
                  let id = match.videoId else {
                host.alternateError = "재생 가능한 다른 영상을 찾지 못했습니다."
                return
            }
            player.load(videoId: id)
        } catch {
            host.alternateError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func existingSheet(forVideo id: String) -> SavedSong? {
        allSongs.first { $0.videoId == id }
    }

    // MARK: - Recording alongside playback

    /// Adds file writing to whatever is already running, or starts the engine
    /// for recording alone. Chord detection and recording share one engine, so
    /// turning one on must not disturb the other.
    private func startSideRecording() {
        let name = current?.title ?? "녹음"
        if detection.isRecording {
            let url = Recordings.newFileURL(title: name)
            try? detection.audio.startWriting(
                to: url, sampleRate: detection.audio.currentSampleRate
            )
        } else {
            startedEngineForRecording = true
            detection.startRecordingToFile(title: name, analyzing: false)
        }
    }

    private func stopSideRecording() {
        detection.audio.stopWriting()
        // Only tear the engine down if recording was the reason it came up —
        // otherwise this would silently end a chord run too.
        if startedEngineForRecording, !detection.isRecording {
            detection.stop()
        }
        startedEngineForRecording = false
    }

    private func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Chord detection panel

    /// Live readout while listening. Audio comes out of the speaker and back
    /// in through the mic, so this needs a real device — the Simulator has no
    /// microphone and will simply sit at "듣는 중".
    private var chordPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if detection.permissionDenied {
                Label("마이크 권한이 필요합니다. 설정에서 허용해 주세요.", systemImage: "mic.slash")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            } else {
                InputSourceBanner(audio: detection.audio, compact: true)

                // The chord now, large at the right; the ones before it
                // move off to the left as each new one comes in, smaller
                // and fainter — read as a line going by, not a number
                // replaced. No 「곡 조성(추정)」 here: it is a running guess
                // from everything heard so far (KeyEstimator), wrong for the
                // first stretch of a song, and it sat beside the chord as if
                // it were as sure. It is still kept with the saved chart.
                HStack(alignment: .center, spacing: 12) {
                    chordLine
                    VStack(alignment: .trailing, spacing: 3) {
                        ProgressView(value: Double(detection.confidence))
                            .frame(width: 44)
                            .accessibilityLabel("신뢰도")
                        Text("\(detection.history.count)개")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                bassLine
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var liveChordsDemo: Bool {
        #if DEBUG
        return DebugHarness.liveChordsDemo
        #else
        return false
        #endif
    }

    /// The bass heard now, on its own line under the chords, and the notes
    /// heard on one octave of keys beside it (both beta): a player follows
    /// the bass first, and a slash chord is read from it. The line keeps
    /// its height whether or not anything is heard, so the chords above do
    /// not jump.
    private var bassLine: some View {
        HStack(spacing: 6) {
            Group {
                if let reason = detection.bassUnavailable {
                    Image(systemName: "speaker.slash")
                    Text(reason).lineLimit(3)
                } else {
                    Text("베이스").foregroundStyle(.secondary)
                    Text(detection.currentBass.map { Chord.sharpNames[$0.pitchClass] } ?? "—")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(detection.currentBass == nil ? Color.secondary : OctaveKeyboard.bassColor)
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.15), value: detection.currentBass?.pitchClass)
                    Text("베타").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            OctaveKeyboard(heard: detection.heardNotes, bass: detection.currentBass?.pitchClass)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(minHeight: 40)
    }

    /// The last chords heard, oldest left, the newest largest at the right.
    private var chordLine: some View {
        let recent = Array(detection.history.suffix(7))
        return HStack(alignment: .lastTextBaseline, spacing: 14) {
            Spacer(minLength: 0)
            if recent.isEmpty {
                Text(detection.isStarting ? "준비 중…" : "듣는 중…")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(recent.enumerated()), id: \.element.id) { offset, heard in
                let age = recent.count - 1 - offset
                ChordDisplay.text(heard.chord.symbol(), size: age == 0 ? 38 : max(15, 24 - CGFloat(age) * 2),
                                  weight: age == 0 ? .bold : .medium, design: .rounded)
                    .foregroundStyle(age == 0 ? Color.primary : Color.secondary)
                    .opacity(age == 0 ? 1 : max(0.25, 0.85 - Double(age) * 0.12))
                    .lineLimit(1)
                    .fixedSize()
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        // The oldest fade out at the left edge rather than being cut.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25)],
                             startPoint: .leading, endPoint: .trailing))
        .clipped()
        .animation(.easeOut(duration: 0.35), value: detection.history.last?.id)
        #if DEBUG
        .task {
            guard liveChordsDemo else { return }
            let steps: [(Int, ChordQuality)] = [(7, .major), (2, .major), (4, .minor), (0, .major),
                                                (7, .major), (2, .major), (0, .major), (2, .dominant7)]
            for i in 0..<40 {
                try? await Task.sleep(for: .milliseconds(1300))
                let step = steps[i % steps.count]
                detection.history.append(DetectedChord(chord: Chord(root: step.0, quality: step.1),
                                                       timestamp: Double(i), confidence: 0.8))
                detection.currentBass = BassDetector.Result(pitchClass: step.0, strength: 0.8, midi: 36 + step.0)
                detection.heardNotes = Dictionary(uniqueKeysWithValues:
                    DetectionSession.pitchClasses(of: Chord(root: step.0, quality: step.1))
                        .map { ($0, $0 == step.0 ? Float(1) : 0.5) })
            }
        }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("지금 코드 \(recent.last?.chord.symbol() ?? "없음")")
    }

    // MARK: - Chord detection

    /// Chords are timed against the video, and only while it is actually
    /// playing — a paused player produces silence, and silence analysed is
    /// just noise filed as chords.
    private func startDetection() {
        detection.positionProvider = { [player] in
            guard player.state == .playing else { return nil }
            return player.currentTime
        }
        // Back to the top, and playing.
        //
        // Detection starts hearing at the moment it is switched on, so
        // pressing 코드 three minutes into a song produced a chart that began
        // at the bridge — with the first three minutes simply missing and
        // nothing saying so. The structure pass then read that fragment as
        // the whole song. Rewinding costs the listener the few seconds they
        // had already heard and makes the chart cover the song.
        player.seek(to: player.songStart)
        player.play()
        detection.start()
    }

    private func finishDetection(showSheet: Bool) {
        guard detection.isRecording else { return }
        detection.stop()
        guard !detection.history.isEmpty else { return }

        let songs = buildSongs()
        guard !songs.isEmpty else { return }
        for song in songs { modelContext.insert(song) }
        try? modelContext.save()
        if showSheet { leadSheet = songs.first }
    }

    /// One sheet per song, not one sheet per video.
    ///
    /// A 찬양 upload is usually a forty-minute set of five songs, and a single
    /// chart spanning all of them is not a chart of anything. The channel
    /// publishes the boundaries itself — start time, title, and very often the
    /// key the team actually played in — so a run is sliced along them.
    ///
    /// This only became possible once chord timestamps came from the video's
    /// position rather than the wall clock: the set list's times and the
    /// detection's times are now the same clock.
    private func buildSongs() -> [SavedSong] {
        let history = detection.history.sorted { $0.timestamp < $1.timestamp }
        let url = current.flatMap { YouTubeID.watchURL($0.id) }

        guard worshipSet.count > 1 else {
            let session = Session(
                title: current?.title ?? "Untitled",
                youTubeURL: url,
                detectedKey: detection.detectedKey,
                createdAt: Date(),
                chords: history.map { SessionChord(chord: $0.chord, timestamp: $0.timestamp) }
            )
            return [SavedSong(
                session: session,
                sections: SongStructure.detect(chords: session.chords),
                videoId: current?.id,
                publishedKey: worshipSet.first?.key
            )]
        }

        var result: [SavedSong] = []
        for (index, item) in worshipSet.enumerated() {
            let end = index + 1 < worshipSet.count
                ? worshipSet[index + 1].start
                : TimeInterval.greatestFiniteMagnitude

            // Rebased to the song's own start, so its chart reads from 0:00
            // rather than from 24 minutes into someone else's set.
            let chords = history
                .filter { $0.timestamp >= item.start && $0.timestamp < end }
                .map { SessionChord(chord: $0.chord, timestamp: $0.timestamp - item.start) }

            // A handful of readings is a transition or a spoken introduction,
            // not a song worth filing.
            guard chords.count >= 4 else { continue }

            let session = Session(
                title: item.title,
                youTubeURL: url,
                detectedKey: detection.detectedKey,
                createdAt: Date(),
                chords: chords
            )
            result.append(SavedSong(
                session: session,
                sections: SongStructure.detect(chords: chords),
                videoId: current?.id,
                publishedKey: item.key,
                sourceStart: item.start
            ))
        }
        return result
    }

    // MARK: - Actions

    private func advance() { move(by: 1) }

    private func goPrevious() { move(by: -1) }

    /// Steps through the queue, swapping the video inside the live player
    /// rather than reloading the document.
    private func move(by delta: Int) {
        let target = index + delta
        guard queue.indices.contains(target) else { return }
        host.index = target
        if let next = current {
            player.load(videoId: next.id)
        }
    }

    private func finishAndClose() {
        host.close()
    }

}


// MARK: - Small identifiable wrappers for the sheets above

struct ChannelRef: Identifiable {
    let id: String
    let title: String
}

struct SearchRequest: Identifiable {
    let query: String
    var id: String { query }
}

/// Its own view so it observes the coordinator: WatchScreen observes the
/// host, and would not redraw when the embed reports that PiP is possible.
private struct PictureInPictureButton: View {
    @ObservedObject var coordinator: PlayerCoordinator

    var body: some View {
        if coordinator.canPictureInPicture {
            Button {
                coordinator.togglePictureInPicture()
            } label: {
                Label("PiP", systemImage: coordinator.isPictureInPicture
                      ? "pip.exit" : "pip.enter")
            }
            .buttonStyle(.bordered)
        }
    }
}
