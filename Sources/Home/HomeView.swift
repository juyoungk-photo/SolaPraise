//
//  HomeView.swift
//  SolaPraise
//
//  오늘: the day's way from the Word to praise, on one screen that ends.
//
//      말씀   매일성경 — the day's passage, its QT, and one's own
//               church on it: on air, or the day's recording
//             오늘의 시편 — to read, to hear
//      찬양   이 말씀의 찬양 — the songs made from those readings
//             이번 주 예배 — what the team sings next
//      바로가기 — the channels and playlists one keeps within reach
//
//  WHY: this was a list of cards the user owned, every one the same
//  size and none leading to another — 「그냥 카드의 나열이라, 말씀이나
//  찬양으로 인도하는 집중도가 떨어져」 (user, 2026-11-28). The way is the
//  screen now, in an order: what is read leads to what is sung. The
//  cards are the shelf under it, small, still the user's own.
//
//  매일성경 stands over the psalm (user, 2026-11-29): it is the reading a
//  church shares, and the one its morning service preaches.
//
//  One thing moves with the day: on the day of a service and the day
//  before, 예배 stands first (TodayServiceStep).
//
//  iPhone reads it down one column; iPad sets 말씀 and 찬양 side by side.
//  Both have every step.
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
    /// on its step. Its own, not the psalm's — reading ahead in the QT
    /// should not move the psalm.
    @State private var qtDayOffset = 0
    /// One's own church on the 매일성경 day shown (ChurchDaily), found
    /// when the day or the videos change — not at every drawing: it reads
    /// the titles of every 말씀 channel's videos.
    @State private var church: ChurchDaily.Answer<CachedVideo> = .none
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

    /// The shelf: every card but the 매일성경 channel's, whose episode
    /// for the day is the 매일성경 step's own button — the same errand
    /// twice on one screen otherwise. The card stays where it is kept: it
    /// is what says which channel that step reads (qtChannelId).
    private var shelfCards: [HomeCard] {
        let qt = qtChannelId
        return cards.filter { card in
            switch card.kind {
            // Steps of the way now, and the bar under the screen: cards
            // of these from before are removed (removeStepCards); this is
            // for the moment before that runs.
            case .reading, .psalmAudio, .search: return false
            case .channel: return card.targetId != qt
            case .playlist, .video, .topic: return true
            }
        }
    }

    /// Reordering happens in a plain List rather than by dragging tiles
    /// around the shelf: a List's move handles are unambiguous and they
    /// are what iOS users reach for.
    private var reorderList: some View {
        let shelf = shelfCards
        return List {
            ForEach(shelf) { card in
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
                for index in offsets { modelContext.delete(shelf[index]) }
                renumber()
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(.active))
        .frame(height: CGFloat(shelf.count) * 46 + 16)
        .scrollDisabled(true)
    }

    /// The shelf's order. A card kept off the shelf goes after them: its
    /// place is not seen, and must not land among theirs.
    private func moveCards(from source: IndexSet, to destination: Int) {
        var ordered = shelfCards
        ordered.move(fromOffsets: source, toOffset: destination)
        let shown = Set(ordered.map(\.persistentModelID))
        ordered += cards.filter { !shown.contains($0.persistentModelID) }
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
                // A plain stack: the screen is a handful of steps, and the
                // shelf's grid is the only lazy thing in it (a lazy list
                // around a lazy list hung the app once — SongCardRow).
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        // In Korean whatever the device's region: the
                        // screen under it is, and 「Saturday, Nov 28」 over
                        // 「오늘의 시편」 read as another app's line.
                        Text(Date().formatted(.dateTime.month().day().weekday(.wide)
                            .locale(Locale(identifier: "ko_KR"))))
                            .font(.title2.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        // First on the day of a service and the day
                        // before; otherwise the last step of 찬양.
                        TodayServiceStep(place: .first) { selection = .team }
                    }
                    .padding(.horizontal, 16)

                    // The same steps on both devices; a wide screen sets
                    // the Word beside what it leads to, a phone above it.
                    Group {
                        if sizeClass == .regular {
                            HStack(alignment: .top, spacing: 16) {
                                wordSteps
                                praiseSteps
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 22) {
                                wordSteps
                                praiseSteps
                            }
                        }
                    }
                    .padding(.horizontal, 16)

                    shelf
                }
                .padding(.top, 8)

                FeedEndMarker(refreshedAt: nil, text: "오늘도 평안하세요")
            }
            .safeAreaInset(edge: .bottom) { searchBar }
            .bottomChrome()
            .navigationTitle("오늘")
            // Inline: the day itself is the large line, in the page.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 설정 alone. The alarm is on 오늘의 시편, which it wakes
                // to; adding and ordering shortcuts are on their shelf.
                // Four buttons over the screen were more than the screen.
                ToolbarItem(placement: .topBarTrailing) {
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
            .task { await autoFindPsalmVideo() }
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
                removeStepCards()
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

    // MARK: - 말씀

    private var wordSteps: some View {
        VStack(alignment: .leading, spacing: 10) {
            TodaySectionLabel(title: "말씀")
            qtStepBlock
            psalmStep
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// 오늘의 시편: to read and to hear, one step. They were two cards —
    /// the psalm and 「시편 듣기」 — of one chapter, and the arrows on the
    /// one moved the other.
    private var psalmStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TodayStepTitle(title: "오늘의 시편", symbol: "text.book.closed")
                if daily.isCurrentRead {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .accessibilityLabel("읽음")
                }
                Spacer(minLength: 8)
                // The morning alarm, on what the morning starts with —
                // filled while it is set.
                Button { showAlarm = true } label: {
                    Image(systemName: alarmOn ? "alarm.fill" : "alarm")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 34, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel(alarmOn ? "아침 알람 켜짐" : "아침 알람")
                stepArrow("minus", "앞 편") { daily.setChapter(Psalms.wrap(daily.chapter - 1)) }
                stepArrow("plus", "다음 편") { daily.setChapter(Psalms.wrap(daily.chapter + 1)) }
            }

            Text(daily.title(for: daily.translation))
                .font(.title3.weight(.semibold))

            HStack(spacing: 8) {
                Button { showReading = true } label: { Label("읽기", systemImage: "book") }
                    .buttonStyle(TodayActionStyle(prominent: true))
                Button { listenToPsalm() } label: { Label(psalmListenLabel, systemImage: "headphones") }
                    .buttonStyle(TodayActionStyle())
            }

            if let line = psalmAudioNote {
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .todayStep()
    }

    /// 「듣기 · 3:12」 with the reading in hand; 「듣기」 before it is.
    private var psalmListenLabel: String {
        if let found = psalmAudioVideo {
            return found.durationSeconds.map { "듣기 · " + ISO8601Duration.format($0) } ?? "듣기"
        }
        return isFindingPsalm ? "찾는 중…" : "듣기"
    }

    /// Said only when the channel was read and has no reading of this
    /// psalm — rather than implying another tap will produce it for free.
    private var psalmAudioNote: String? {
        guard psalmAudioVideo == nil, !isFindingPsalm,
              attemptedPsalmChannels.contains(psalmChannelId) else { return nil }
        return "시편 \(daily.chapter)편 낭독이 이 채널에 없습니다. 「듣기」에서 찾아볼 수 있습니다."
    }

    private func listenToPsalm() {
        // Without the reading in hand, always the sheet: it reports its
        // own state, so a tap can never look like nothing happened.
        guard let video = psalmAudioVideo else {
            showPsalmSheet = true
            return
        }
        host.play(queue: [PlayableVideo(cached: video)], startIndex: 0)
    }

    /// − / + and ‹ / ›: a step's own arrows. Buttons, not a Stepper.
    private func stepArrow(_ symbol: String, _ label: String, enabled: Bool = true,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .frame(width: 34, height: 30)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .disabled(!enabled)
        // Still legible when there is nowhere to go: an arrow faded to
        // nothing reads as a missing feature rather than an unavailable one.
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(label)
    }

    // MARK: - 찬양

    private var praiseSteps: some View {
        VStack(alignment: .leading, spacing: 10) {
            TodaySectionLabel(title: "찬양")
            TodaySongsStep(readings: readings) { selection = .worship }
            TodayServiceStep(place: .last) { selection = .team }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// What is read on the day shown, in the steps' order: the 매일성경
    /// passage — the one its arrows are on, so the songs follow the page
    /// — then the psalm.
    private var readings: [ScriptureReference.Passage] {
        [qtPassageForDay, ScriptureReference.passage(code: "PSA", chapter: daily.chapter, verses: nil)]
            .compactMap { $0 }
    }

    // MARK: - 바로가기

    /// The shelf: what the user keeps within reach. Adding and ordering
    /// are here, with what they add to and order.
    private var shelf: some View {
        let shown = shelfCards
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                TodaySectionLabel(title: "바로가기")
                Spacer(minLength: 8)
                if !shown.isEmpty || isEditing {
                    Button(isEditing ? "완료" : "편집") {
                        if isEditing { renumber() }
                        isEditing.toggle()
                    }
                    .font(.footnote)
                    .frame(minHeight: 30)
                }
                Button { showAddCard = true } label: {
                    Image(systemName: "plus")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 34, height: 30)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("바로가기 추가")
            }
            .padding(.horizontal, 16)

            if isEditing {
                reorderList
            } else if shown.isEmpty {
                Text("자주 여는 채널과 재생목록을 여기에 둡니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else if sizeClass == .regular {
                // All of them in sight where there is the width.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 14, alignment: .top)],
                          alignment: .leading, spacing: 14) {
                    ForEach(shown) { card in tile(card) }
                }
                .padding(.horizontal, 16)
            } else {
                // One row to slide along: the shelf stays one line high
                // under the day's way however many it holds.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(shown) { card in tile(card).frame(width: 148) }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if isLoadingPlaylist {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("플레이리스트 불러오는 중…").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
            }
            if let playlistError {
                Text(playlistError)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }
        }
    }

    private func tile(_ card: HomeCard) -> some View {
        ShortcutTile(card: card, subtitle: subtitle(for: card), thumbnailURL: thumbnail(for: card))
            // A tap gesture rather than a Button: a Button around a card
            // in this screen's nesting once stopped delivering taps on
            // device, silently.
            .onTapGesture { open(card) }
    }

    private func subtitle(for card: HomeCard) -> String? {
        switch card.kind {
        // Steps of the way, not shortcuts (shelfCards).
        case .reading, .psalmAudio, .search:
            return nil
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
            return "재생목록"
        case .video:
            return "영상"
        case .topic:
            return card.targetId ?? card.title
        }
    }

    private func thumbnail(for card: HomeCard) -> URL? {
        switch card.kind {
        case .channel:    return latestVideo(for: card)?.thumbnailURL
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

    /// 매일성경: the day's passage to read, and its QT to hear.
    ///
    /// WHY NOT A READING PLAN: 매일성경 publishes a yearly schedule, and
    /// shipping it would mean a table that is wrong every January and that
    /// nobody remembers to replace. The channel's own episode for the day
    /// already names its passage in the title — "(사사기 16:15-31)" — which
    /// is the same thing the 말씀 hero card reads, costs no network call,
    /// and cannot drift out of date.
    ///
    /// Its arrows are its own: reading ahead in the QT does not move the
    /// psalm. The songs under 찬양 follow the passage shown here.
    ///
    /// There while there is a 매일성경 channel to read it from; without
    /// one the step is not part of this reader's day.
    @ViewBuilder
    private var qtStepBlock: some View {
        if qtChannelId != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    // Away from today it names the day, since that is then
                    // the surprising part.
                    TodayStepTitle(title: qtDayOffset == 0
                                       ? "매일성경"
                                       : "매일성경 · " + qtDay.formatted(.dateTime.month().day()
                                           .locale(Locale(identifier: "ko_KR"))),
                                   symbol: "book")
                    Spacer(minLength: 8)
                    // Back to today in one press once you have wandered off it.
                    if qtDayOffset != 0 {
                        Button("오늘") { qtDayOffset = 0 }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(.tint)
                            .frame(minHeight: 30)
                    }
                    qtArrow(-1, "chevron.left", "전날")
                    qtArrow(1, "chevron.right", "다음날")
                }

                if let passage = qtPassageForDay {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(passage.display)
                            .font(.title3.weight(.semibold))
                        if let episode = qtEpisodeForDay {
                            Text(episode.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    HStack(spacing: 8) {
                        Button { qtPassage = passage } label: { Label("본문", systemImage: "book") }
                            .buttonStyle(TodayActionStyle(prominent: true))
                            .accessibilityLabel("매일성경 \(passage.display) 읽기")
                        if let episode = qtEpisodeForDay {
                            Button {
                                host.play(queue: [PlayableVideo(cached: episode)], startIndex: 0)
                            } label: { Label("QT 영상", systemImage: "play.fill") }
                                .buttonStyle(TodayActionStyle())
                        }
                    }
                    churchRow
                } else {
                    Text("오늘 본문을 아직 받지 못했습니다. 화면을 당기면 다시 받아 옵니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .todayStep()
            .task(id: ChurchAsk(day: qtDay, videos: videosChanged, channel: qtChannelId)) { findChurch() }
        }
    }

    /// What the church's row is found from: found again when one changes.
    private struct ChurchAsk: Equatable {
        let day: Date
        let videos: Int
        let channel: String?
    }

    /// One's own church on this passage: its morning service, on air or
    /// the day's recording, under the passage it preaches (ChurchDaily
    /// says which video that is, and why no channel is named for it).
    ///
    /// Said, too, when today's is not up yet — the recording comes hours
    /// after the service, and a step with no church in it on a weekday
    /// morning reads as the app not knowing of one.
    @ViewBuilder
    private var churchRow: some View {
        switch church {
        case .episode(let video, let series, let live):
            Divider()
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if live {
                            Text("● 실황")
                                .foregroundStyle(.red)
                        }
                        Text(churchName(of: video))
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    Text(Self.withoutMark(video.title))
                        .font(.footnote)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    host.play(queue: [PlayableVideo(cached: video)], startIndex: 0)
                } label: { Label(series, systemImage: live ? "dot.radiowaves.left.and.right" : "play.fill") }
                    .buttonStyle(TodayActionStyle(prominent: live))
                    .accessibilityLabel(live ? "\(series) 실황 보기" : "\(series) 듣기")
            }
        case .awaited(let series):
            Divider()
            Text("오늘 \(series) 영상은 아직 올라오지 않았습니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .none:
            EmptyView()
        }
    }

    /// A title without its leading 「[모닝워십]」: the button beside it
    /// says that, and two lines are all the row has.
    private static func withoutMark(_ title: String) -> String {
        let text = title.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("["), let end = text.firstIndex(of: "]") else { return title }
        let rest = text[text.index(after: end)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest
    }

    /// The church by the name its channel is kept under here — 「⛪
    /// 코너스톤교회」 — rather than YouTube's longer one.
    private func churchName(of video: CachedVideo) -> String {
        channels.first { $0.youtubeChannelId == video.channelId }?.shortTitle ?? video.channelTitle ?? "우리 교회"
    }

    /// Finds the church's service for the day shown, among the 말씀
    /// channels' videos: every one but the 매일성경 channel itself, which
    /// is what the others are read against, and the psalm readings', a
    /// thousand titles of chapters read aloud.
    private func findChurch() {
        guard let qt = qtChannelId else {
            church = .none
            return
        }
        var readings: [Date: String] = [:]
        for video in videos(ofChannel: qt) {
            guard let book = ScriptureReference.passage(in: video.title)?.bookCode,
                  let day = EpisodeDate.inTitle(video.title) else { continue }
            readings[day] = book
        }
        let others = channels
            .filter { $0.purpose == .word && $0.youtubeChannelId != qt && $0.youtubeChannelId != psalmChannelId }
            .flatMap { videos(ofChannel: $0.youtubeChannelId) }
        church = ChurchDaily.find(
            day: qtDay, isToday: qtDayOffset == 0, readings: readings, among: others,
            title: \.title, channel: \.channelId,
            isLive: { video in
                // Believed only if checked lately, as the shelf's tile does.
                video.isLiveNow == true && video.liveCheckedAt.map { Date().timeIntervalSince($0) < 3600 } == true
            },
            isWaiting: \.isUpcoming)
    }

    /// One step of the 매일성경 day.
    ///
    /// Steps to the next episode that EXISTS, not to the next calendar day.
    ///
    /// Requiring an episode dated exactly one day either side disabled both
    /// arrows whenever the cache was thin — which is most of the time, since
    /// it holds a handful of episodes rather than a year. Walking the days
    /// that are actually in hand means an arrow is offered whenever there is
    /// anywhere to go, and pressing it always lands on a reading.
    private func qtArrow(_ delta: Int, _ symbol: String, _ label: String) -> some View {
        let target = qtNeighbourDay(delta)
        return stepArrow(symbol, "매일성경 \(label)", enabled: target != nil) {
            guard let target else { return }
            let today = Calendar.current.startOfDay(for: Date())
            qtDayOffset = Calendar.current.dateComponents([.day], from: today, to: target).day ?? 0
        }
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
        // This used to be today + a day offset derived from the PSALM —
        // `daily.chapter - scheduledChapter()`. So anyone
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

    // MARK: - Actions

    private func open(_ card: HomeCard) {
        switch card.kind {
        // Steps of the way, never on the shelf (shelfCards).
        case .reading, .psalmAudio, .search:
            break

        case .channel:
            // Straight into today's episode — that is the whole point of a
            // channel on the shelf. The rest of the channel is one tab away.
            guard let video = latestVideo(for: card) else {
                selection = .word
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

    /// Removes the cards that are steps of the way now — 오늘의 시편 and
    /// 시편 듣기 — and a 검색 card from before the bar under the screen:
    /// none is drawn any more, and a card nobody can see cannot be
    /// removed by hand either.
    private func removeStepCards() {
        let stale = cards.filter { [.reading, .psalmAudio, .search].contains($0.kind) }
        guard !stale.isEmpty else { return }
        for card in stale { modelContext.delete(card) }
        try? modelContext.save()
    }

    /// Whether this device's shelf was ever filled: the defaults go in
    /// once. "While there are no cards" was the rule, and the psalm's own
    /// card kept the list from ever being empty; with that card gone, a
    /// shelf the user emptied on purpose would fill itself again at the
    /// next launch.
    private static let shelfSeededKey = "home.shelfSeeded"

    /// First run gets a shelf with something on it rather than an empty
    /// one: the 매일성경 channel — the one the 매일성경 step reads — the
    /// church's, and the team's 콘티.
    private func seedDefaultsIfEmpty() {
        #if DEBUG
        print("[SolaPraise] home seeding: existing cards=\(cards.count) channels=\(channels.count)")
        for c in cards {
            print("[SolaPraise]   card kind=\(c.kindRaw) title=\(c.title) target=\(c.targetId ?? "-")")
        }
        #endif
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.shelfSeededKey) else { return }
        defaults.set(true, forKey: Self.shelfSeededKey)
        // A device with cards from before the key has its shelf already.
        guard cards.isEmpty else { return }

        var order = 0
        func add(_ kind: HomeCardKind, _ title: String, target: String? = nil) {
            modelContext.insert(HomeCard(kind: kind, targetId: target, title: title, sortOrder: order))
            order += 1
        }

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
