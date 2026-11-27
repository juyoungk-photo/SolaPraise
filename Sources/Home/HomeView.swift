//
//  HomeView.swift
//  SolaPraise
//
//  The curated first screen: today's psalm, the QT channels that matter,
//  the praise-team playlist, and search — as cards the user owns.
//
//  Nothing appears here by algorithm. Every card was put there on purpose,
//  and any of them can be removed.
//

import Combine
import SwiftUI
import SwiftData

struct HomeView: View {
    @Binding var selection: ContentView.Tab

    /// Acted on, not drawn — see Unobserved.
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: GoogleAuthManager
    /// For clients; the counts shown observe it themselves (QuotaCount).
    @Environment(\.quotaLedger) private var quota: QuotaLedger!
    @EnvironmentObject private var daily: DailyReading

    @Query(sort: [SortDescriptor(\HomeCard.sortOrder), SortDescriptor(\HomeCard.addedAt)])
    private var cards: [HomeCard]

    @Query(sort: [SortDescriptor(\Channel.sortOrder), SortDescriptor(\Channel.addedAt)])
    private var channels: [Channel]

    // No `@Query` of every cached video here: the store reads such a list
    // again after each save, and this screen shows a handful of channels'
    // (HomeVideos). Each card asks for its channel's.

    /// The channels' videos asked for so far, kept between saves.
    ///
    /// Every card asked for its channel's videos by filtering all of them
    /// — twice a card, once for its line and once for its picture — and
    /// the screen was drawn again with every video a refresh saved, shown
    /// or not. That was nothing with a few hundred videos; with the 찬양
    /// tab's thousands it was the most the main thread did while another
    /// tab was opening (3.6 of 25 s, 2026-11-27).
    @State private var kept = HomeVideos.Kept()
    /// Counts the times a save changed which videos those channels have:
    /// what draws the screen again, as the query of every video did.
    @State private var videosChanged = 0

    private func videos(ofChannel id: String) -> [CachedVideo] {
        _ = videosChanged
        return kept.videos(ofChannel: id, in: modelContext)
    }

    /// Asks the store now whether what is kept still stands — after a
    /// save, and before code that has just saved reads what it saved.
    private func lookAgainAtVideos() {
        if kept.letGoOfChanged(in: modelContext) { videosChanged &+= 1 }
    }

    @State private var showSettings = false
    @State private var showAddCard = false
    @State private var showAlarm = false
    /// Read again when the alarm sheet closes, for the icon.
    @State private var alarmOn = MorningAlarm.isEnabled
    /// Pre-filled term when a 주제 card opens the search sheet.
    @State private var searchQuery = ""
    @State private var showReading = false
    @State private var isEditing = false
    @State private var showSearch = false
    @State private var isLoadingPlaylist = false
    @State private var playlistError: String?
    @State private var showError = false
    @State private var showPsalmSheet = false
    /// The 매일성경 passage the bar under 오늘의 시편 opened.
    @State private var qtPassage: ScriptureReference.Passage?
    /// Days from today for the 매일성경 bar and card, stepped by the arrows
    /// on the bar. Separate from `dayOffset`, which belongs to 오늘의 시편 —
    /// reading ahead in the QT should not move the psalm.
    @State private var qtDayOffset = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The channel 시편 듣기 reads from, as its sheet's picker left it in
    /// the defaults ("psalm.channelId").
    ///
    /// Read into state, not `@AppStorage`: that draws this whole screen
    /// again at every write to the defaults, whatever the key — and the
    /// quota ledger writes two for each call to YouTube while a feed comes
    /// in (found in the 찬양 tab, 2026-11-27; here it was 39 drawings for
    /// 40 writes of another key). The defaults are read again when they
    /// change, and the state set only when the channel is another one.
    @State private var psalmChannelId = HomeView.psalmChannelChosen

    private static var psalmChannelChosen: String {
        UserDefaults.standard.string(forKey: "psalm.channelId") ?? DefaultChannels.psalmAudioChannelId
    }

    private static let defaultsChanged = NotificationCenter.default
        .publisher(for: UserDefaults.didChangeNotification)
        .map { _ in () }
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    @State private var isFindingPsalm = false
    @State private var attemptedPsalmChannels: Set<String> = []
    @State private var autoFindTask: Task<Void, Never>?
    @StateObject private var feed = FeedStore()

    /// Cards laid out as explicit rows.
    ///
    /// LazyVGrid cannot do mixed-width cells — `gridCellColumns` only applies
    /// inside SwiftUI's `Grid`, and in a LazyVGrid it is silently ignored,
    /// which left wide cards rendering narrow with holes beside them. So the
    /// rows are built by hand: a wide card takes a row to itself, narrow ones
    /// pair up.
    /// Two across on a phone, five on an iPad — matching the feed's card
    /// width, so a home tile and a video tile are the same size. At two, an
    /// iPad card grew to roughly 350pt and four tiles filled the screen.
    private var narrowCardsPerRow: Int { sizeClass == .regular ? 5 : 2 }

    private var rows: [[HomeCard]] {
        var result: [[HomeCard]] = []
        var pending: [HomeCard] = []

        for card in cards {
            // 시편 is pinned above the scroll, so it must not also be laid
            // out inside it.
            if card.kind == .reading { continue }
            if card.kind.isWide {
                if !pending.isEmpty { result.append(pending); pending = [] }
                result.append([card])
            } else {
                pending.append(card)
                if pending.count == narrowCardsPerRow {
                    result.append(pending); pending = []
                }
            }
        }
        if !pending.isEmpty { result.append(pending) }
        return result
    }

    /// Reordering happens in a plain List rather than by dragging tiles
    /// around the grid. The grid mixes full-width and half-width cards, so a
    /// drop target is ambiguous by construction — and this same nesting has
    /// already swallowed a Button's taps once. A List's move handles are
    /// unambiguous and they are what iOS users reach for.
    private var reorderList: some View {
        List {
            ForEach(cards) { card in
                HStack(spacing: 10) {
                    Image(systemName: card.kind.symbolName)
                        .font(.footnote)
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                    Text(card.title).font(.subheadline)
                    Spacer()
                }
            }
            .onMove(perform: moveCards)
            .onDelete { offsets in
                for index in offsets { modelContext.delete(cards[index]) }
                renumber()
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(.active))
        .frame(height: CGFloat(cards.count) * 46 + 16)
        .scrollDisabled(true)
    }

    private func moveCards(from source: IndexSet, to destination: Int) {
        var ordered = cards
        ordered.move(fromOffsets: source, toOffset: destination)
        for (position, card) in ordered.enumerated() { card.sortOrder = position }
        try? modelContext.save()
    }

    /// Keeps sortOrder dense after a delete, so a later insert cannot land on
    /// a duplicate index and reorder itself.
    private func renumber() {
        for (position, card) in cards.enumerated() { card.sortOrder = position }
        try? modelContext.save()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if isEditing {
                        reorderList
                    } else {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(row) { card in
                                cardView(card)
                                    .frame(maxWidth: .infinity)
                            }
                            // Keeps a lone narrow card at half width instead
                            // of stretching across the row.
                            // Pad a short final row so its cards keep the
                            // width of a full one instead of stretching.
                            if !row.contains(where: { $0.kind.isWide }),
                               row.count < narrowCardsPerRow {
                                ForEach(0 ..< (narrowCardsPerRow - row.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Button {
                    showAddCard = true
                } label: {
                    Label("카드 추가", systemImage: "plus")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if isLoadingPlaylist {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("플레이리스트 불러오는 중…").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.top, 12)
                }
                if let playlistError {
                    Text(playlistError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                }

                FeedEndMarker(refreshedAt: nil, text: "오늘도 평안하세요")
            }
            .safeAreaInset(edge: .top) { pinnedReading }
            .safeAreaInset(edge: .bottom) { searchBar }
            .bottomChrome()
            .navigationTitle("홈")
            // Inline: a large title collapses as you scroll, and with the
            // 시편 card pinned right under it the two moved against each
            // other every time the feed was touched.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isEditing ? "완료" : "편집") {
                        if isEditing { renumber() }
                        isEditing.toggle()
                    }
                    .font(.subheadline)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // The morning alarm, one tap from where the morning
                    // starts — filled while it is set.
                    Button { showAlarm = true } label: {
                        Image(systemName: alarmOn ? "alarm.fill" : "alarm")
                    }
                    .accessibilityLabel(alarmOn ? "아침 알람 켜짐" : "아침 알람")
                    Button { showAddCard = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("카드 추가")
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("설정")
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { alarmOn = MorningAlarm.isEnabled }) { SettingsView() }
            .sheet(isPresented: $showAlarm, onDismiss: { alarmOn = MorningAlarm.isEnabled }) {
                NavigationStack {
                    MorningAlarmSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("완료") { showAlarm = false }
                            }
                        }
                }
            }
            .sheet(isPresented: $showAddCard) { AddHomeCardSheet() }
            .sheet(isPresented: $showSearch) { HomeSearchSheet(initialQuery: searchQuery) }
            .sheet(isPresented: $showPsalmSheet) { PsalmAudioSheet() }
            .sheet(item: $qtPassage) { passage in
                NavigationStack {
                    ScrollView { ScripturePanel(passage: passage).padding(.horizontal, 16) }
                        .navigationTitle(passage.display)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("닫기") { qtPassage = nil }
                            }
                        }
                }
            }
            // Debounced, because -/+ is held down: stepping ten chapters
            // should be one lookup after you stop, not ten while you go.
            .onChange(of: daily.chapter) { _, _ in
                autoFindTask?.cancel()
                autoFindTask = Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    await autoFindPsalmVideo()
                }
            }
            .task {
                migrateCardTitles()
                await autoFindPsalmVideo()
            }
            .alert("시편 듣기", isPresented: $showError, presenting: playlistError) { _ in
                Button("확인", role: .cancel) { }
            } message: { message in
                Text(message)
            }
            .fullScreenCover(isPresented: $showReading) {
                ReadingView { showReading = false }
            }
            .feedRefreshable { await refreshFeeds() }
            .onReceive(HomeVideos.saved) { lookAgainAtVideos() }
            .onReceive(Self.defaultsChanged) {
                let chosen = Self.psalmChannelChosen
                if chosen != psalmChannelId { psalmChannelId = chosen }
            }
            .task {
                seedDefaultsIfEmpty()
                removeObsoleteSearchCards()
                // Refresh once a day. "Only when empty" meant a device that
                // already had videos never picked up new default channels or
                // the psalm playlist — it would sit stale forever.
                // Refreshed on a few hours, not once a day.
                //
                // "Before today" meant whatever time you first opened the app
                // became the day's only fetch — so 모닝워십, which goes up at
                // six in the morning, was missed by anyone who had already
                // opened the app that day and did not appear until tomorrow.
                let stale = feed.lastRefreshedAt
                    .map { Date().timeIntervalSince($0) > 3 * 3600 } ?? true
                if HomeVideos.none(in: modelContext) || stale { await refreshFeeds() }
                #if DEBUG
                if DebugHarness.showHomeSearch { showSearch = true }
                #endif
            }
        }
    }

    /// Always-reachable search. Pinned to the bottom rather than living in a
    /// card, so it stays under your thumb no matter how far you scroll — and
    /// so searching is never something you have to hunt for.
    private var searchBar: some View {
        Button {
            showSearch = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text("찬양·말씀 검색")
                    .foregroundStyle(.secondary)
                Spacer()
                QuotaCount { quota in
                    Text("\(quota.searchesRemaining)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(quota.canSearch ? Color.secondary : Color.orange)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                Capsule().fill(Color(.secondarySystemBackground))
            )
            .overlay(
                Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(Color(.systemBackground).opacity(0.94))
    }

    /// Today's psalm stays put while everything else scrolls under it.
    ///
    /// It is the one card that is the same errand every day, and scrolling
    /// past it to reach a channel meant scrolling back to read. Hidden while
    /// editing, where the card belongs in the reorder list instead.
    @ViewBuilder
    private var pinnedReading: some View {
        if !isEditing, let card = cards.first(where: { $0.kind == .reading }) {
            VStack(spacing: 7) {
                cardView(card)
                qtPassageBar
            }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                // An explicit colour, not .bar: on device that material
                // rendered as a black band with the content invisible behind
                // it, the same way it did in the channel jump bar.
                .background(Color(.systemBackground))
        }
    }

    // MARK: - Card rendering

    @ViewBuilder
    private func cardView(_ card: HomeCard) -> some View {
        ZStack(alignment: .topTrailing) {
            // The search card's subtitle is the count left, and only it
            // observes the ledger. Every card used to: each API call of a
            // feed refresh worked out every card again, on whichever tab
            // was showing.
            Group {
                if card.kind == .search {
                    QuotaCount { quota in
                        cardFace(card, subtitle: "\(quota.searchesRemaining)회 남음")
                    }
                } else {
                    cardFace(card, subtitle: subtitle(for: card))
                }
            }
            // A tap gesture rather than a Button. Wrapping the card in
            // `Button { } label: { }` inside this nesting — ZStack in an
            // HStack in a LazyVStack in a ScrollView that also carries a
            // safeAreaInset — silently stopped delivering taps; the action
            // never ran, verified by logging inside it on device.
            .contentShape(Rectangle())
            .onTapGesture {
                #if DEBUG
                print("[SolaPraise] TAP card=\(card.kindRaw) editing=\(isEditing)")
                #endif
                guard !isEditing else { return }
                open(card)
            }

            if isEditing {
                Button {
                    modelContext.delete(card)
                    try? modelContext.save()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                }
                .buttonStyle(.plain)
                .padding(8)
            }
        }
    }

    private func cardFace(_ card: HomeCard, subtitle: String?) -> some View {
        HomeCardView(
            card: card,
            subtitle: subtitle,
            thumbnailURL: thumbnail(for: card),
            isRead: card.kind == .reading ? daily.isCurrentRead : false,
            // Only the 시편 card steps. 시편 듣기 reads the same
            // `daily.chapter`, so it follows along without a second pair
            // of buttons competing for the same value.
            // 시편 steps its chapter, which is the same thing as its
            // day. A channel card steps through that channel's episodes.
            onStep: stepper(for: card)
        )
    }

    /// Only 오늘의 시편 carries the arrows; everything else follows the day
    /// they set.
    private func stepper(for card: HomeCard) -> ((Int) -> Void)? {
        guard card.kind == .reading else { return nil }
        return { delta in daily.setChapter(Psalms.wrap(daily.chapter + delta)) }
    }

    private func subtitle(for card: HomeCard) -> String? {
        switch card.kind {
        case .reading:
            return daily.title(for: daily.translation)
        case .psalmAudio:
            if let found = psalmAudioVideo {
                var parts = [found.title]
                if let secs = found.durationSeconds {
                    parts.append(ISO8601Duration.format(secs))
                }
                return parts.joined(separator: " · ")
            }
            if isFindingPsalm { return "찾는 중…" }
            // After the playlist has been read, a still-missing chapter means
            // the channel has not published it — say so, rather than implying
            // another tap will produce it for free.
            return attemptedPsalmChannels.contains(psalmChannelId)
                ? "시편 \(daily.chapter)편 · 채널에 없음, 탭하면 검색"
                : "시편 \(daily.chapter)편 · 탭하면 찾기"
        case .channel:
            guard let video = latestVideo(for: card) else { return nil }
            // The date is the point of a QT card, so it leads — but it has
            // to be the day the episode is FOR, not the day it was uploaded.
            //
            // 매일성경 publishes two or three days ahead, so today's reading
            // is stamped with an upload date from earlier in the week: the
            // card led with "Oct 6" while showing the episode for Oct 8,
            // which reads as the app being three days behind when it is in
            // fact exactly right.
            if video.isLiveNow == true,
               video.liveCheckedAt.map({ Date().timeIntervalSince($0) < 3600 }) == true {
                return "● LIVE · \(video.title)"
            }
            let day = EpisodeDate.inTitle(video.title) ?? video.publishedAt
            guard let day else { return video.title }
            return "\(Self.relativeDay(day)) · \(video.title)"
        case .playlist:
            return "탭하면 재생"
        case .video:
            return "탭하면 재생"
        case .topic:
            return card.targetId ?? card.title
        case .search:
            return "\(quota.searchesRemaining)회 남음"
        }
    }

    private func thumbnail(for card: HomeCard) -> URL? {
        switch card.kind {
        case .channel:    return latestVideo(for: card)?.thumbnailURL
        case .psalmAudio: return psalmAudioVideo?.thumbnailURL
        case .video:
            return card.targetId.flatMap {
                URL(string: "https://i.ytimg.com/vi/\($0)/mqdefault.jpg")
            }
        default:          return nil
        }
    }

    /// 오늘 · 어제 · 3일 전 — not a bare date.
    ///
    /// WHY: 코너스톤 모닝워십 streams at six in the morning but YouTube only
    /// publishes the archive around seven that evening, so for most of the
    /// day the newest episode that EXISTS is yesterday's. The app was right
    /// to show it and said so only as "Oct 7", which next to a card you
    /// opened on the 8th reads as the app being a day behind rather than as
    /// the recording not being up yet. 매일성경 has the opposite habit —
    /// published days ahead — so the same label has to handle both
    /// directions.
    static func relativeDay(_ date: Date, from now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day ?? 0

        switch days {
        case 0:  return "오늘"
        case 1:  return "내일"
        case -1: return "어제"
        case 2...6:    return "\(days)일 후"
        case -6 ... -2: return "\(-days)일 전"
        default: return date.formatted(.dateTime.month().day())
        }
    }

    // MARK: - 매일성경

    /// The day's 매일성경 passage, under 오늘의 시편.
    ///
    /// WHY NOT A READING PLAN: 매일성경 publishes a yearly schedule, and
    /// shipping it would mean a table that is wrong every January and that
    /// nobody remembers to replace. The channel's own episode for the day
    /// already names its passage in the title — "(사사기 16:15-31)" — which
    /// is the same thing the 말씀 hero card reads, costs no network call,
    /// and cannot drift out of date. It also follows the day stepper, so
    /// stepping back a day on 오늘의 시편 steps the QT passage with it.
    @ViewBuilder
    private var qtPassageBar: some View {
        if let passage = qtPassageForDay {
            HStack(spacing: 0) {
                qtStep(-1, "chevron.left", "전날")

                Button { qtPassage = passage } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "book")
                        // Named, because this is NOT the psalm on the card
                        // above it — two readings sitting together need to
                        // say which is which. Away from today it names the
                        // day instead, since that is then the surprising
                        // part.
                        Text(qtDayOffset == 0
                             ? "매일성경"
                             : qtDay.formatted(.dateTime.month().day()))
                            .foregroundStyle(.secondary)
                        Text(passage.display)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("매일성경 \(passage.display) 읽기")

                qtStep(1, "chevron.right", "다음날")
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
            )
            .foregroundStyle(Color.accentColor)
            // Back to today in one press once you have wandered off it.
            .overlay(alignment: .topTrailing) {
                if qtDayOffset != 0 {
                    Button("오늘") {
                        withAnimation(.snappy(duration: 0.2)) { qtDayOffset = 0 }
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.plain)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.22)))
                    .offset(y: -9)
                }
            }
        }
    }

    /// One step of the 매일성경 day, which moves the passage AND the card.
    ///
    /// Steps to the next episode that EXISTS, not to the next calendar day.
    ///
    /// Requiring an episode dated exactly one day either side disabled both
    /// arrows whenever the cache was thin — which is most of the time, since
    /// it holds a handful of episodes rather than a year — and a disabled
    /// arrow at low opacity on a tinted bar is one nobody can see. Walking
    /// the days that are actually in hand means an arrow is offered whenever
    /// there is anywhere to go, and pressing it always lands on a reading.
    private func qtStep(_ delta: Int, _ symbol: String, _ label: String) -> some View {
        let target = qtNeighbourDay(delta)
        return Button {
            guard let target else { return }
            let today = Calendar.current.startOfDay(for: Date())
            let days = Calendar.current.dateComponents([.day], from: today, to: target).day ?? 0
            withAnimation(.snappy(duration: 0.2)) { qtDayOffset = days }
        } label: {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                // A fixed tap target, NOT maxHeight: .infinity — inside the
                // pinned block that has the whole screen to grow into, the
                // greedy height took it and the bar became a tinted slab
                // down the page.
                .frame(width: 36, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        // Still legible when there is nowhere to go: an arrow faded to
        // nothing reads as a missing feature rather than an unavailable one.
        .opacity(target == nil ? 0.45 : 1)
        .accessibilityLabel("매일성경 \(label)")
    }

    /// The days the cached 매일성경 readings are for, in order.
    private var qtDays: [Date] {
        guard let id = qtChannelId else { return [] }
        let days = videos(ofChannel: id)
            .filter { ScriptureReference.passage(in: $0.title) != nil }
            .compactMap { EpisodeDate.inTitle($0.title) }
        return Array(Set(days)).sorted()
    }

    /// The nearest day with a reading, in the given direction.
    private func qtNeighbourDay(_ delta: Int) -> Date? {
        let days = qtDays
        guard !days.isEmpty else { return nil }
        return delta < 0 ? days.last { $0 < qtDay } : days.first { $0 > qtDay }
    }

    private var qtPassageForDay: ScriptureReference.Passage? {
        guard let video = qtEpisodeForDay else { return nil }
        return ScriptureReference.passage(in: video.title)
    }

    private var qtEpisodeForDay: CachedVideo? {
        guard let id = qtChannelId else { return nil }
        return episode(fromChannel: id, on: qtDay, needingPassage: true)
    }

    /// The home card first, so a reader who swapped in a different 매일성경
    /// channel gets theirs; the channel list second, so the bar still works
    /// for someone who removed the card but kept the channel.
    private var qtChannelId: String? {
        if let id = cards.first(where: {
            $0.kind == .channel && $0.title.contains("매일성경")
        })?.targetId {
            return id
        }
        return channels.first {
            $0.title.contains("매일성경") || $0.title.contains("성서유니온")
        }?.youtubeChannelId
    }

    /// 공동체성경읽기's reading of whichever psalm is showing today.
    ///
    /// Matched from the local cache, so it costs nothing at lookup time. The
    /// cache is filled by FeedStore, which fetches this channel 1000 uploads
    /// deep — the individual psalm readings sit far behind its daily
    /// 30분 신구약 uploads, so a shallow fetch never reaches them.
    private var psalmAudioVideo: CachedVideo? {
        // The same channel the 시편 듣기 sheet is set to. Hard-coding the
        // default here meant a reading found after changing the channel
        // there never reached this card.
        videos(ofChannel: psalmChannelId).first { video in
            ScriptureReference.psalmChapter(in: video.title) == daily.chapter
        }
    }

    /// The episode for the day this card is currently showing.
    ///
    /// A QT channel publishes one episode per day, so "the newest upload" is
    /// only the right answer before today's has gone up — after which
    /// yesterday's is unreachable without leaving the home screen. The card
    /// picks by date and steps a day at a time, the way you would turn a page.
    private func latestVideo(for card: HomeCard) -> CachedVideo? {
        guard let id = card.targetId else { return nil }
        // The 매일성경 card and the bar under 오늘의 시편 are the same errand,
        // so they move together: stepping the bar steps the card.
        if id == qtChannelId {
            return episode(fromChannel: id, on: qtDay, needingPassage: true)
        }
        return episode(fromChannel: id)
    }

    /// One channel's episode for the day the home screen is showing.
    ///
    /// Shared with the 매일성경 bar so the two cannot disagree about which
    /// day they are on.
    private func episode(fromChannel id: String,
                         on day: Date? = nil,
                         needingPassage: Bool = false) -> CachedVideo? {
        var episodes = videos(ofChannel: id)
        guard !episodes.isEmpty else { return nil }

        // 매일성경 interleaves book introductions and 묵상 among the daily
        // readings, and only a reading names its passage. Asking for one
        // keeps a 책소개 out of the slot that is meant to be today's QT.
        if needingPassage {
            let readings = episodes.filter { ScriptureReference.passage(in: $0.title) != nil }
            if !readings.isEmpty { episodes = readings }
        }

        // A LIVE BROADCAST WINS OVER EVERYTHING.
        //
        // 코너스톤 모닝워십 streams just before six in the morning and
        // YouTube does not publish the archive until that evening, so for
        // the whole day in between the service exists only as the broadcast
        // itself. Nothing dated today is in the uploads feed yet, and the
        // card would otherwise offer yesterday's — which is exactly what it
        // did. While the stream is on, it is the answer.
        //
        // Believed only if it was checked recently: liveBroadcastContent
        // becomes "none" the moment a stream ends, and a cached "live" from
        // this morning must not still be claiming it at lunchtime.
        if let live = episodes.first(where: { video in
            video.isLiveNow == true
                && video.liveCheckedAt.map { Date().timeIntervalSince($0) < 3600 } == true
        }) {
            return live
        }

        // THE DATE IN THE TITLE WINS.
        //
        // Both daily channels publish on a different clock from the one they
        // serve: 매일성경 uploads days ahead, and 모닝워십 goes out at six in
        // the morning but is timestamped whenever the stream finished
        // processing. So "the newest upload" was regularly tomorrow's
        // reading, or yesterday's worship at breakfast. The title says which
        // day it is for; nothing else in the feed does.
        // TODAY, unless a caller names a day.
        //
        // This used to be today + `dayOffset`, and `dayOffset` is derived
        // from the PSALM — `daily.chapter - scheduledChapter()`. So anyone
        // whose psalm reading had drifted from the schedule, by pressing the
        // 시편 card's arrows or simply by being a few days behind, had every
        // channel card silently asking for a different day: 모닝워십 showed a
        // sermon from last Thursday with nothing on screen saying why.
        //
        // Being behind in Psalms is not a request to watch an older sermon.
        // The psalm steps the psalm, and 매일성경 has arrows of its own.
        let wanted = day ?? Calendar.current.startOfDay(for: Date())
        let sameDay = episodes.filter { EpisodeDate.inTitle($0.title) == wanted }
        // Of two that claim the day, the channel's regular series.
        if let exact = DailySeries.regularFirst(sameDay, among: episodes, title: \.title).first {
            return exact
        }

        // No episode claims that day. Before falling back to upload order,
        // try the most recent episode that is dated AT OR BEFORE it.
        //
        // This is the case where the cache has not caught up yet: today's
        // episode exists on the channel but has not been fetched, and the
        // newest thing in hand is from two days ago. Answering with the
        // latest dated episode that is not in the future gives the nearest
        // honest answer — and because the subtitle now shows the day the
        // episode is FOR, it says plainly which day you are looking at
        // rather than implying it is today's.
        let dated = episodes.compactMap { video -> (CachedVideo, Date)? in
            EpisodeDate.inTitle(video.title).map { (video, $0) }
        }
        if !dated.isEmpty {
            if let latest = dated.filter({ $0.1 <= wanted }).map(\.1).max() {
                let onThatDay = dated.filter { $0.1 == latest }.map(\.0)
                return DailySeries.regularFirst(onThatDay, among: episodes, title: \.title).first
            }
            // Everything in hand is in the future — the channel publishes
            // ahead and the older ones have fallen out of the cache. The
            // earliest of them is the closest.
            return dated.min { $0.1 < $1.1 }?.0
        }

        // No title here carries a date at all. Walk the uploads, which is
        // what this did before and is still right for a channel that simply
        // posts when it posts.
        let offset = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: Date()), to: wanted).day ?? 0
        guard offset != 0 else { return episodes.first }

        // Step through what exists rather than through the calendar: a channel
        // that skips a Saturday should go back to Friday, not to an empty day.
        let index = min(max(-offset, 0), episodes.count - 1)
        return episodes[index]
    }

    /// The day the 매일성경 bar and card are showing.
    private var qtDay: Date {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: qtDayOffset, to: today) ?? today
    }

    /// How far back the whole screen is looking, in days.
    ///
    /// One control, not three. The psalm chapter advances a day at a time, so
    /// the distance between the chapter on screen and today's is exactly the
    /// number of days stepped — which means 시편 듣기 and the QT cards can
    /// follow it without a stepper of their own. Three sets of arrows that
    /// each moved a different card was the confusing part, not the stepping.
    /// How far the psalm reading has drifted from the schedule.
    ///
    /// NOT a day offset for anything else. It once moved every channel card
    /// too — see `episode(fromChannel:on:needingPassage:)` for why that was
    /// wrong — and now only the psalm's own card reads it.
    private var dayOffset: Int {
        let today = DailyReading.scheduledChapter()
        var delta = daily.chapter - today
        // Psalms wrap at 150, so a small step near the boundary must not read
        // as a 149-day jump.
        if delta > 75 { delta -= Psalms.chapterCount }
        if delta < -75 { delta += Psalms.chapterCount }
        return delta
    }

    // MARK: - Actions

    private func open(_ card: HomeCard) {
        switch card.kind {
        case .reading:
            showReading = true

        case .channel:
            // Straight into today's episode — that is the whole point of a
            // QT card. The rest of the channel is one tab away.
            guard let video = latestVideo(for: card) else {
                selection = .word
                return
            }
            host.play(queue: [PlayableVideo(cached: video)], startIndex: 0)

        case .psalmAudio:
            // Always open the sheet: it reports its own state, so a tap can
            // never look like nothing happened.
            guard let video = psalmAudioVideo else {
                showPsalmSheet = true
                return
            }
            host.play(queue: [PlayableVideo(cached: video)], startIndex: 0)

        case .playlist:
            guard let playlistId = card.targetId else { selection = .library; return }
            Task { await playPlaylist(playlistId, title: card.title) }

        case .video:
            guard let videoId = card.targetId else { return }
            host.play(queue: [PlayableVideo(id: videoId, title: card.title)], startIndex: 0)

        case .topic:
            // Opens search pre-filled but does NOT spend a search: the cached
            // matches appear immediately and the 100-unit call stays a
            // deliberate second tap.
            searchQuery = card.targetId ?? card.title
            showSearch = true

        case .search:
            // Stay on Home — the sheet opens with the keyboard already up.
            searchQuery = ""
            showSearch = true
        }
    }

    /// Loads a playlist's items and starts playing, rather than dumping the
    /// user in the Library tab to find it themselves.
    private func playPlaylist(_ playlistId: String, title: String) async {
        guard auth.canReadYouTube else {
            playlistError = "플레이리스트를 재생하려면 Google 로그인이 필요합니다."
            return
        }
        isLoadingPlaylist = true
        playlistError = nil
        defer { isLoadingPlaylist = false }

        let client = AppServices.client(auth: auth, quota: quota)
        do {
            let items = try await client.playlistItems(playlistId: playlistId)
            let queue = items.compactMap { item -> PlayableVideo? in
                guard !item.isUnavailable else { return nil }
                return PlayableVideo(item: item)
            }
            guard !queue.isEmpty else {
                playlistError = "\(title): 재생할 수 있는 곡이 없습니다."
                return
            }
            host.play(queue: queue, startIndex: 0, curated: true, source: .init(playlistId: playlistId, title: title))
        } catch {
            playlistError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func report(_ message: String) {
        playlistError = message
        showError = true
    }

    /// Pulls the channel's whole psalm playlist in, once, when a chapter the
    /// cache does not hold comes into view.
    ///
    /// This is the half of the lookup that is safe to run without asking. It
    /// is one playlistItems.list — about 3 units — and it brings back every
    /// psalm the channel has published at once, so after it runs, stepping
    /// through chapters costs nothing and shows the video immediately.
    ///
    /// The other half, a targeted search, is 100 units against a budget of
    /// 100 searches a day. Firing that on a step would mean holding + through
    /// ten chapters spent a tenth of the day's searching, so it stays behind
    /// the explicit 영상 찾기 button. That is the whole reason a step did not
    /// just produce a video: not caution about the playlist, caution about
    /// the search.
    private func autoFindPsalmVideo() async {
        lookAgainAtVideos()
        guard psalmAudioVideo == nil, auth.canReadYouTube, !isFindingPsalm else { return }
        // The ingest refuses to repeat once the channel is cached, but a
        // channel with few readings would retry on every step otherwise.
        guard !attemptedPsalmChannels.contains(psalmChannelId) else { return }

        isFindingPsalm = true
        defer { isFindingPsalm = false }

        let client = AppServices.client(auth: auth, quota: quota)
        let ingested = await feed.ingestPsalmPlaylist(
            context: modelContext, client: client, channelId: psalmChannelId
        )
        // Only mark it done when there was actually a playlist to read; a
        // zero means the playlist has not been cached yet, and a later
        // refresh may well make it work.
        if ingested > 0 { attemptedPsalmChannels.insert(psalmChannelId) }
    }

    /// Searches 공동체성경읽기 for today's psalm and caches it.
    private func findTodaysPsalmVideo() async {
        #if DEBUG
        print("[SolaPraise] PSALM tap chapter=\(daily.chapter) signedIn=\(auth.isSignedIn) canSearch=\(quota.canSearch) finding=\(isFindingPsalm)")
        #endif
        guard !isFindingPsalm else { return }
        guard auth.canReadYouTube else {
            report("시편 영상을 찾으려면 Google 로그인이 필요합니다.")
            return
        }
        isFindingPsalm = true
        playlistError = nil
        defer { isFindingPsalm = false }

        let client = AppServices.client(auth: auth, quota: quota)
        // Try the free route first: the channel's own psalm playlist.
        _ = await feed.ingestPsalmPlaylist(context: modelContext, client: client)
        lookAgainAtVideos()
        #if DEBUG
        let pls = (try? modelContext.fetch(FetchDescriptor<CachedPlaylist>())) ?? []
        let mine = pls.filter { $0.channelId == DefaultChannels.psalmAudioChannelId }
        print("[SolaPraise] PSALM after ingest: playlists=\(mine.count) match=\(psalmAudioVideo != nil)")
        #endif
        if psalmAudioVideo != nil { return }

        // Still nothing — one targeted search (100 units).
        guard quota.canSearch else {
            report("오늘 검색 예산을 모두 사용했습니다.")
            return
        }
        let found = await feed.findPsalmVideo(
            chapter: daily.chapter, context: modelContext, client: client
        )
        #if DEBUG
        print("[SolaPraise] PSALM search → \(found?.title ?? "nil")  quota=\(quota.unitsUsed)")
        #endif
        if found == nil {
            report("시편 \(daily.chapter)편 영상을 공동체성경읽기 채널에서 찾지 못했습니다.")
        } else {
            report("시편 \(daily.chapter)편을 찾았습니다. 카드를 다시 탭하면 재생됩니다.")
        }
    }

    private func refreshFeeds() async {
        let client = auth.canReadYouTube ? AppServices.client(auth: auth, quota: quota) : nil
        await feed.refresh(purpose: nil, context: modelContext, client: client)
        // Independent of the purpose-scoped refreshes, so a Worship-tab
        // refresh claiming "already refreshed today" cannot starve it.
        _ = await feed.ingestPsalmPlaylist(context: modelContext, client: client)
    }

    // MARK: - Defaults

    /// First run gets a usable screen rather than an empty one: today's psalm,
    /// a card per Word channel, and search.
    /// Removes a 검색 card left over from before the pinned bottom search bar
    /// existed — it would otherwise sit there duplicating the bar forever,
    /// since seeding only runs when the card list is empty.
    private func removeObsoleteSearchCards() {
        let stale = cards.filter { $0.kind == .search }
        guard !stale.isEmpty else { return }
        for card in stale { modelContext.delete(card) }
        try? modelContext.save()
    }

    /// Renames a card created before the title changed, so an existing home
    /// screen does not keep the old one forever.
    private func migrateCardTitles() {
        var changed = false
        for card in cards where card.kind == .reading && card.title == "시편" {
            card.title = "오늘의 시편"
            changed = true
        }
        if changed { try? modelContext.save() }
    }

    private func seedDefaultsIfEmpty() {
        #if DEBUG
        print("[SolaPraise] home seeding: existing cards=\(cards.count) channels=\(channels.count)")
        for c in cards {
            print("[SolaPraise]   card kind=\(c.kindRaw) title=\(c.title) target=\(c.targetId ?? "-")")
        }
        #endif
        guard cards.isEmpty else { return }

        var order = 0
        func add(_ kind: HomeCardKind, _ title: String, target: String? = nil) {
            modelContext.insert(HomeCard(kind: kind, targetId: target, title: title, sortOrder: order))
            order += 1
        }

        add(.reading, "오늘의 시편")
        add(.psalmAudio, "시편 듣기", target: DefaultChannels.psalmAudioChannelId)
        add(.channel, "매일성경 QT", target: "UCroCQn7T3UZsE8N5oyaIP1w")
        add(.channel, "⛪ 코너스톤교회", target: "UCr1z2X_zyeC8GMbLv4swMVA")
        add(.playlist, "CCC 찬양콘티", target: "PLAMZz0bkBBUA")

        do {
            try modelContext.save()
            #if DEBUG
            print("[SolaPraise] home seeded \(order) cards")
            #endif
        } catch {
            #if DEBUG
            print("[SolaPraise] home seed SAVE FAILED: \(error)")
            #endif
        }
    }
}
