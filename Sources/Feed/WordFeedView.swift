//
//  WordFeedView.swift
//  SolaPraise
//
//  말씀: the week's way with the Word, on one screen that ends.
//
//      주일 말씀   — the Sunday's preaching, its passage, the whole
//                    service from where it begins; what one took from it
//      매일 묵상   — the week's days, each with its 매일성경 passage, its
//                    QT, one's own church on it; what one wrote that day
//      이번 주 묵상 — those notes in their order: Sunday's, then each day's
//      암송        — the verse being learnt, one learnt verse to say again
//      성경        — 성경 펴기, 이어 읽기, 오늘의 시편
//      말씀 채널    — the channels themselves, on a shelf
//
//  WHY: this was each channel's four newest videos, one block under
//  another, with a strip of chips to jump between them — 「여러 개의
//  모음집처럼 화면이 복잡하고 잘 안 들어와」 (user, 2026-11-29, who had
//  just had 오늘 made a way instead of a list of cards). What matters
//  here is that Sunday's word goes on being meditated, that each day's QT
//  follows it and the meditation grows — and then, memorising. So the
//  screen is the week, in that order, and the channels are the shelf
//  under it (WordChannelView is where a tile leads).
//
//  오늘 is one day's way; this is the week it belongs to. Both read the
//  day's passage from the same channel by the same rule (WordChannels).
//
//  iPhone reads it down one column; iPad sets 주일 beside 매일. Both have
//  every step.
//

import SwiftUI
import SwiftData

struct WordFeedView: View {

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

    /// For which channel is the 매일성경 one: the home card says, where
    /// there is one (WordChannels.qt).
    @Query(sort: [SortDescriptor(\HomeCard.sortOrder), SortDescriptor(\HomeCard.addedAt)])
    private var cards: [HomeCard]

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

    /// The reader's own notes: drawn here, and changed only by writing.
    @ObservedObject private var notes = MeditationStore.shared
    @EnvironmentObject private var daily: DailyReading

    @State private var showSettings = false
    @State private var showAddChannel = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// The passages a step offered to open.
    @State private var reading: PassageSet?
    @State private var showReading = false
    @State private var playlistError: String?
    /// 「요 3:16」: the Bible opened where it is typed (BibleOpenView).
    @State private var bibleTyped = ""
    @State private var bibleOpening: BibleOpening?
    /// `@Kept`, not `@AppStorage`: this tab was drawn again at every write
    /// to the defaults, behind whichever tab was refreshing (KeptDefault).
    /// BibleOpenView writes the key; it is followed as before.
    @Kept("bible.lastOpened") private var lastOpened = ""

    // MARK: The week

    /// The week as the videos say it, worked out when they change — not
    /// at every drawing: it reads every title of the 말씀 channels.
    private struct Week: Equatable {
        var sunday: WordWeek.Sunday<WordVideo>?
        var readings: [Date: WordWeek.Reading<WordVideo>] = [:]
        /// The church's videos, for its service on a day's reading.
        var church: [WordVideo] = []
        /// What 매일성경 reads each day, by book (ChurchDaily).
        var books: [Date: String] = [:]
    }

    @State private var week = Week()
    /// One's own church on the day shown (ChurchDaily).
    @State private var church: ChurchDaily.Answer<WordVideo> = .none
    /// Weeks from this one, stepped by the arrows on 매일 묵상.
    @State private var weekOffset = 0
    /// The day pressed on the strip; nil for the day the week opens on.
    @State private var selected: Date?
    /// The note being written.
    @State private var writing: NoteTarget?
    @State private var pushed: Pushed?
    #if DEBUG
    @State private var harnessRan = false
    #endif

    /// What the tab leads on to: every week's notes, or a channel's page.
    enum Pushed: Hashable {
        case journal
        case channel(String)
    }

    /// What 성경 펴기 opens on: the books, a book's chapters, or a place.
    struct BibleOpening: Identifiable {
        var spot: BibleSpot? = nil
        var book: String? = nil
        var id: String { spot.map { "\($0.code)\($0.chapter)\($0.verses.map { "\($0)" } ?? "")" } ?? book ?? "books" }
    }

    private var calendar: Calendar { Calendar.current }
    private var today: Date { calendar.startOfDay(for: Date()) }

    /// The Sunday of the week shown.
    private var shownSunday: Date {
        calendar.date(byAdding: .day, value: 7 * weekOffset, to: WordWeek.sunday(of: today)) ?? today
    }

    /// The day 매일 묵상 shows: the one pressed, else today, else — in
    /// another week — the last day that has a reading.
    private var shownDay: Date {
        let days = WordWeek.days(from: shownSunday)
        if let selected, days.contains(selected) { return selected }
        if days.contains(today) { return today }
        return days.last { week.readings[$0] != nil } ?? days.first ?? today
    }

    private var qtChannelId: String? { WordChannels.qt(cards: cards, channels: channels) }

    /// What the week is worked out from: worked out again when one changes.
    private struct WeekAsk: Equatable {
        let videos: Int
        let channels: [String]
        let qt: String?
        let day: Date
    }

    var body: some View {
        NavigationStack {
            Group {
                if !bibleTyped.trimmingCharacters(in: .whitespaces).isEmpty {
                    bibleJump
                } else {
                    way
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
            // Inline: the week itself is the large line, in the page.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("설정")
                }
            }
            .navigationDestination(item: $pushed) { where_ in
                switch where_ {
                case .journal:
                    MeditationJournalView()
                case .channel(let id):
                    if let channel = channels.first(where: { $0.youtubeChannelId == id }) {
                        WordChannelView(channel: channel)
                    }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showAddChannel) { AddChannelView(defaultPurpose: .word) }
            .sheet(item: $writing) { MeditationSheet(target: $0) }
            .sheet(item: $reading) { set in
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(set.passages) { ScripturePanel(passage: $0) }
                        }
                        .padding(.horizontal, 16)
                    }
                    .navigationTitle(set.passages.first?.display ?? "본문")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("닫기") { reading = nil }
                        }
                    }
                }
            }
            .feedRefreshable { await refresh() }
            // Arriving at the tab, and coming back to the app on it: what
            // the channels put up since is fetched, a quarter of an hour
            // apart at the most (FeedRefreshPolicy).
            //
            // It was fetched only when nothing was cached, or by a pull —
            // so on a Sunday night the tab still showed last week's
            // sermon, with the day's service and its cut both on the
            // channel for hours (user, 2026-11-29).
            .task { await arrive() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await arrive() } }
            }
            // The streams read: the week is read again with them.
            .onReceive(ServiceRecordingStore.shared.$recordings.dropFirst()) { readWeek(recordings: $0) }
            .task(id: WeekAsk(videos: videosChanged, channels: channels.map(\.youtubeChannelId),
                              qt: qtChannelId, day: today)) { readWeek() }
            .onChange(of: shownDay) { _, _ in findChurch() }
            .onReceive(HomeVideos.saved) {
                if kept.letGoOfChanged(in: modelContext) { videosChanged &+= 1 }
                // A row's title or live state changed is the same row: the
                // week is read again whichever, and kept only if another.
                readWeek()
            }
            .onChange(of: channels.count) { _, count in
                // First channel just added — fill the feed straight away
                // rather than making the user pull to refresh.
                guard count > 0, HomeVideos.none(in: modelContext) else { return }
                Task { await refresh() }
            }
        }
    }

    // MARK: - The way

    private var way: some View {
        ScrollView {
            // A plain stack: the screen is a handful of steps, and the
            // shelf's grid is the only lazy thing in it (a lazy list
            // around a lazy list hung the app once — SongCardRow).
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("한 주의 말씀")
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(weekText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)

                // The same steps on both devices; a wide screen sets the
                // Sunday beside the days, a phone above them.
                Group {
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 10) {
                                sundayStep
                                weekNotesStep
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            VStack(alignment: .leading, spacing: 10) {
                                dailyStep
                                MemoryStep(sources: memorySources)
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            sundayStep
                            dailyStep
                            weekNotesStep
                            MemoryStep(sources: memorySources)
                        }
                    }
                }
                .padding(.horizontal, 16)

                bibleStep
                    .padding(.horizontal, 16)

                shelf

                if let message = feed.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)

            FeedEndMarker(refreshedAt: feed.lastRefreshedAt, text: "여기까지입니다")
        }
    }

    /// 「11월 29일 주일 – 12월 5일 토」: the week this is.
    private var weekText: String {
        let sunday = WordWeek.sunday(of: today)
        let saturday = calendar.date(byAdding: .day, value: 6, to: sunday) ?? sunday
        let style = Date.FormatStyle.dateTime.month().day().locale(Locale(identifier: "ko_KR"))
        return "\(sunday.formatted(style)) 주일 – \(saturday.formatted(style)) 토"
    }

    // MARK: - 주일 말씀

    /// The Sunday's word: what the week is rooted in. It stays at the top
    /// of the tab all week — heard again, its passage read again, and one
    /// line of one's own kept under it.
    ///
    /// The latest Sunday that has a video. On a Sunday before the day's
    /// own is up that is last week's, and it is said so.
    private var sundayStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sunday = week.sunday {
                let thisWeek = sunday.day == WordWeek.sunday(of: today)
                HStack(spacing: 8) {
                    TodayStepTitle(title: thisWeek ? "주일 말씀" : "지난 주일 말씀", symbol: "text.book.closed")
                    Spacer(minLength: 8)
                    Text(sunday.day.formatted(.dateTime.month().day().locale(Locale(identifier: "ko_KR"))))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(sunday.headline)
                        .font(.title3.weight(.semibold))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    let about = [Self.together(sunday.passages), sunday.preacher].compactMap { $0 }
                        .joined(separator: " · ")
                    if !about.isEmpty {
                        Text(about)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                // All three in a row where they fit; the service under
                // the other two on a phone.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        sermonButton(sunday)
                        passageButton(sunday)
                        serviceButton(sunday)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            sermonButton(sunday)
                            passageButton(sunday)
                        }
                        serviceButton(sunday)
                    }
                }
                WordNoteRow(note: notes.note(.sunday, on: sunday.day), prompt: "이 말씀에서 붙든 것 적기") {
                    writing = NoteTarget(kind: .sunday, day: sunday.day,
                                         passage: Self.together(sunday.passages), heading: sunday.headline)
                }
            } else {
                TodayStepTitle(title: "주일 말씀", symbol: "text.book.closed")
                Text(channels.isEmpty
                     ? "교회 채널을 추가하면 주일 말씀이 여기에 놓입니다."
                     : "주일 말씀 영상을 아직 받지 못했습니다. 화면을 당기면 다시 받아 옵니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if channels.isEmpty {
                    Button { showAddChannel = true } label: { Label("채널 추가", systemImage: "plus") }
                        .buttonStyle(TodayActionStyle(prominent: true))
                }
            }
        }
        .todayStep()
    }

    /// 「룻기 3:7-11, 4:13-22」: passages said together, a book named once.
    private static func together(_ passages: [ScriptureReference.Passage]) -> String? {
        guard let first = passages.first else { return nil }
        // By the book itself: 「마」 and 「마태복음」 are one.
        var book = first.englishBook
        return passages.enumerated().map { index, passage in
            defer { book = passage.englishBook }
            guard index > 0, passage.englishBook == book, let verses = passage.verses else { return passage.display }
            return "\(passage.chapter):\(verses)"
        }.joined(separator: ", ")
    }

    @ViewBuilder
    private func sermonButton(_ sunday: WordWeek.Sunday<WordVideo>) -> some View {
        if let sermon = sunday.sermon {
            Button {
                host.play(queue: [sermon.playable], startIndex: 0, purpose: .word)
            } label: {
                Label(sermon.lengthText.map { "설교 · \($0)" } ?? "설교", systemImage: "play.fill")
            }
            .buttonStyle(TodayActionStyle(prominent: true))
            .accessibilityLabel("\(sunday.headline) 설교 듣기")
        } else {
            // The service is up and the preaching is not yet cut out of
            // it — that comes the same night or early in the week. Said
            // in the button's own place, so the step is not last week's
            // until then (user, 2026-11-29: 「점선 칩으로 표시해도 되고」).
            WaitingChip(text: "설교 클립 준비 중")
                .accessibilityLabel("설교만 따로 올린 영상은 아직 올라오지 않았습니다")
        }
    }

    @ViewBuilder
    private func passageButton(_ sunday: WordWeek.Sunday<WordVideo>) -> some View {
        if !sunday.passages.isEmpty {
            Button { reading = PassageSet(passages: sunday.passages) } label: { Label("본문", systemImage: "book") }
                .buttonStyle(TodayActionStyle())
                .accessibilityLabel("주일 본문 \(Self.together(sunday.passages) ?? "") 읽기")
        }
    }

    /// The whole service, from where it begins (SundayServiceButton).
    private func serviceButton(_ sunday: WordWeek.Sunday<WordVideo>) -> some View {
        SundayServiceButton(day: sunday.day, service: sunday.service,
                            filters: ServiceRecordingStore.livePlaylists(among: allPlaylists).compactMap(\.titleFilter),
                            prominent: sunday.sermon == nil)
    }

    // MARK: - 매일 묵상

    /// The week's days, and the one shown: its 매일성경 passage to read,
    /// its QT to hear, one's own church on it, and what one wrote.
    ///
    /// WHY THE WHOLE WEEK IN SIGHT: a day's reading is one of a run —
    /// 이사야 40, 41, 42 — and the dots say which days were written on.
    /// Yesterday's is one press away, not a channel's list away.
    private var dailyStep: some View {
        let days = WordWeek.days(from: shownSunday)
        let day = shownDay
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TodayStepTitle(title: "매일 묵상", symbol: "book")
                Spacer(minLength: 8)
                // Back to this week in one press once you have left it.
                if weekOffset != 0 {
                    Button("이번 주") {
                        weekOffset = 0
                        selected = nil
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .frame(minHeight: 30)
                }
                weekArrow(-1, "chevron.left", "지난 주")
                weekArrow(1, "chevron.right", "다음 주")
            }

            WeekStrip(days: days, today: today, selected: day,
                      hasReading: { week.readings[$0] != nil },
                      hasNote: { notes.note(.daily, on: $0) != nil },
                      onSelect: { selected = $0 })

            let date = day.formatted(.dateTime.month().day().locale(Locale(identifier: "ko_KR")))
            let dayLabel = (day == today ? "오늘 · " : "") + "\(date) \(WordWeek.weekdayName(day))"
            if let found = week.readings[day] {
                VStack(alignment: .leading, spacing: 3) {
                    Text(dayLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                    Text(found.headline ?? found.passage.display)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if found.headline != nil {
                        Text(found.passage.display)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                // The passage, then who opens it: one's own church first
                // — its morning service is the day's QT among its own
                // people — then 매일성경's (user, 2026-11-29). Each by
                // its channel's own picture, so the two are told apart.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        dayPassageButton(found)
                        churchChip
                        qtButton(found)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            dayPassageButton(found)
                            churchChip
                        }
                        qtButton(found)
                    }
                }
                WordNoteRow(note: notes.note(.daily, on: day),
                            prompt: day == today ? "오늘의 묵상 적기" : "이 날의 묵상 적기") {
                    writing = NoteTarget(kind: .daily, day: day,
                                         passage: found.passage.display, heading: found.headline)
                }
            } else {
                Text(dayLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                Text(noReadingText(day))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if qtChannelId == nil {
                    Button { showAddChannel = true } label: { Label("채널 추가", systemImage: "plus") }
                        .buttonStyle(TodayActionStyle())
                } else if let note = notes.note(.daily, on: day) {
                    // Written when its reading was in hand, and still kept.
                    WordNoteRow(note: note, prompt: "") { writing = NoteTarget(note) }
                }
            }

            // What the week reads through: the days are one reading.
            if let span = WordWeek.span(of: days.compactMap { week.readings[$0]?.passage }) {
                Text((weekOffset == 0 ? "이번 주 · " : "이 주 · ") + span)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .todayStep()
    }

    private func dayPassageButton(_ found: WordWeek.Reading<WordVideo>) -> some View {
        Button { reading = PassageSet(passages: [found.passage]) } label: { Label("본문", systemImage: "book") }
            .buttonStyle(TodayActionStyle(prominent: true))
            .accessibilityLabel("매일성경 \(found.passage.display) 읽기")
    }

    /// 매일성경QT: the 매일성경 channel's own episode on the day's
    /// passage, by that channel's picture — called so, and not 「QT」, to
    /// be told from the church's (user, 2026-11-29).
    private func qtButton(_ found: WordWeek.Reading<WordVideo>) -> some View {
        Button {
            host.play(queue: [found.video.playable], startIndex: 0, purpose: .word)
        } label: {
            HStack(spacing: 6) {
                ChannelAvatar(url: avatar(ofChannel: qtChannelId), fallback: "play.fill")
                // Its length where there is the width for it.
                Text(sizeClass == .regular ? found.video.lengthText.map { "매일성경QT · \($0)" } ?? "매일성경QT"
                                           : "매일성경QT")
            }
        }
        .buttonStyle(TodayActionStyle())
        .accessibilityLabel("매일성경 QT 영상 듣기")
    }

    /// One's own church on the day's passage: its morning service, on air
    /// or recorded (ChurchDaily says which video that is) — before
    /// 매일성경's. On a morning it meets and is not up yet, a dotted chip
    /// in its place: the recording comes hours after the service.
    @ViewBuilder
    private var churchChip: some View {
        switch church {
        case .episode(let video, let series, let live):
            Button {
                host.play(queue: [video.playable], startIndex: 0, purpose: .word)
            } label: {
                HStack(spacing: 6) {
                    ChannelAvatar(url: avatar(ofChannel: video.channelId),
                                  fallback: live ? "dot.radiowaves.left.and.right" : "building.columns")
                    Text(live ? "\(series) 실황" : series)
                }
            }
            .buttonStyle(TodayActionStyle(prominent: live))
            .accessibilityLabel(live ? "\(series) 실황 보기" : "우리 교회 \(series) 듣기, \(video.title)")
        case .awaited(let series):
            WaitingChip(text: "\(series) 준비 중")
                .accessibilityLabel("오늘 \(series) 영상은 아직 올라오지 않았습니다")
        case .none:
            EmptyView()
        }
    }

    /// A channel's own picture, where it has been read.
    private func avatar(ofChannel id: String?) -> URL? {
        guard let id else { return nil }
        return channels.first { $0.youtubeChannelId == id }?.thumbnailURL
    }

    private func noReadingText(_ day: Date) -> String {
        if qtChannelId == nil { return "매일성경 채널을 추가하면 날마다의 본문이 여기에 놓입니다." }
        return day > today ? "이 날 본문은 아직 올라오지 않았습니다."
                           : "이 날 본문을 받지 못했습니다. 화면을 당기면 다시 받아 옵니다."
    }

    /// A week back or on — only where a reading is in hand there: the
    /// feed holds a few weeks, and an empty week is nowhere to go.
    private func weekArrow(_ delta: Int, _ symbol: String, _ label: String) -> some View {
        let target = calendar.date(byAdding: .day, value: 7 * delta, to: shownSunday) ?? shownSunday
        let enabled = WordWeek.days(from: target).contains { week.readings[$0] != nil }
        return Button {
            weekOffset += delta
            selected = nil
        } label: {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .frame(width: 34, height: 30)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .disabled(!enabled)
        // Still legible when there is nowhere to go (as 오늘's arrows).
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(label)
    }

    // MARK: - 이번 주 묵상

    /// What was written this week, in the order it was lived: Sunday's
    /// line, then each day's. This is the meditation going on — read
    /// here, it is seen to.
    private var weekNotesStep: some View {
        let written = MeditationNotes.week(from: shownSunday, in: notes.notes)
        let run = MeditationNotes.run(endingAt: today, in: notes.notes)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TodayStepTitle(title: weekOffset == 0 ? "이번 주 묵상" : "이 주의 묵상", symbol: "square.and.pencil")
                Spacer(minLength: 8)
                if run > 1 {
                    Text("\(run)일째 이어 적는 중")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if written.isEmpty {
                Text("주일 말씀과 날마다의 본문에 한 줄씩 적으면, 한 주의 묵상이 여기 차례로 이어집니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(written) { note in
                        Button { writing = NoteTarget(note) } label: {
                            MeditationLine(note: note, lineLimit: 3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(note.heading ?? note.passage ?? "묵상"): \(note.text). 고치기")
                        if note.id != written.last?.id { Divider() }
                    }
                }
            }
            if !notes.notes.isEmpty {
                Button { pushed = .journal } label: {
                    HStack(spacing: 5) {
                        Text("묵상 노트 \(notes.notes.count)")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(TodayActionStyle())
                .accessibilityLabel("묵상 노트 모두 보기")
            }
        }
        .todayStep()
    }

    // MARK: - 암송

    /// The week's own passages, to choose a verse from: the Sunday's and
    /// the shown day's.
    private var memorySources: [MemoryAddSheet.Source] {
        var out = (week.sunday?.passages ?? []).map { MemoryAddSheet.Source(label: "주일 본문", passage: $0) }
        if let found = week.readings[shownDay] {
            out.append(.init(label: shownDay == today ? "오늘 본문" : "\(WordWeek.weekdayName(shownDay)) 본문",
                             passage: found.passage))
        }
        return out
    }

    // MARK: - 성경

    /// The Bible itself: opened at its books, where reading stopped, or
    /// at the day's psalm. (Typing 「요 3:16」 over the screen opens it
    /// there.)
    private var bibleStep: some View {
        let last = BibleSpot(stored: lastOpened)
        return VStack(alignment: .leading, spacing: 10) {
            TodayStepTitle(title: "성경", symbol: "books.vertical")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    openButton
                    continueButton(last)
                    psalmButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        openButton
                        psalmButton
                    }
                    continueButton(last)
                }
            }
        }
        .todayStep()
    }

    private var openButton: some View {
        Button { bibleOpening = BibleOpening() } label: { Label("성경 펴기", systemImage: "book") }
            .buttonStyle(TodayActionStyle(prominent: true))
    }

    @ViewBuilder
    private func continueButton(_ last: BibleSpot?) -> some View {
        if let last {
            Button { bibleOpening = BibleOpening(spot: last) } label: {
                Label("이어 읽기 · \(last.title)", systemImage: "bookmark")
            }
            .buttonStyle(TodayActionStyle())
        }
    }

    /// 오늘의 시편, as 오늘 has it: the same chapter, the same reading.
    private var psalmButton: some View {
        Button { showReading = true } label: {
            Label(daily.title(for: daily.translation),
                  systemImage: daily.isCurrentRead ? "checkmark.circle.fill" : "text.book.closed")
        }
        .buttonStyle(TodayActionStyle())
        .accessibilityLabel("오늘의 시편, \(daily.title(for: daily.translation))\(daily.isCurrentRead ? ", 읽음" : "")")
    }

    // MARK: - 말씀 채널

    /// The channels themselves, and the playlists put in 말씀: what the
    /// week above is read from, each a press away. They were the screen.
    private var shelf: some View {
        let playlists = pinnedPlaylists
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                TodaySectionLabel(title: "말씀 채널")
                Spacer(minLength: 8)
                Button { showAddChannel = true } label: {
                    Image(systemName: "plus")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 34, height: 30)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("말씀 채널 추가")
            }
            .padding(.horizontal, 16)

            if channels.isEmpty {
                Text("교회와 QT 채널을 여기에 둡니다 — 매일성경, 주일예배, 새벽기도.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else if sizeClass == .regular {
                // All of them in sight where there is the width.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 14, alignment: .top)],
                          alignment: .leading, spacing: 14) {
                    ForEach(channels) { channel in tile(channel) }
                }
                .padding(.horizontal, 16)
            } else {
                // One row to slide along: the shelf stays one line high
                // under the week however many it holds.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(channels) { channel in tile(channel).frame(width: 148) }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if !playlists.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(playlists) { playlist in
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
            if let playlistError {
                Text(playlistError).font(.caption).foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }
        }
    }

    private func tile(_ channel: Channel) -> some View {
        let newest = videos(ofChannel: channel.youtubeChannelId).first
        return Button { pushed = .channel(channel.youtubeChannelId) } label: {
            WordChannelTile(title: channel.shortTitle,
                            subtitle: newest.map(Self.line),
                            thumbnailURL: newest?.thumbnailURL)
        }
        .buttonStyle(.plain)
    }

    /// 「어제 · [모닝워십] …」: the day the newest video is for, and what
    /// it is — the day in its title where it says one (EpisodeDate).
    private static func line(_ video: CachedVideo) -> String {
        guard let day = EpisodeDate.inTitle(video.title) ?? video.publishedAt else { return video.title }
        return "\(HomeView.relativeDay(day)) · \(video.title)"
    }

    // MARK: - Reading the week

    /// Works the week out from the 말씀 channels' videos: the Sunday from
    /// the church's, the days from the 매일성경 channel's.
    private func readWeek(recordings: [ServiceRecording]? = nil) {
        let qt = qtChannelId
        let psalm = WordChannels.psalm
        let now = Date()
        let qtVideos = qt.map { videos(ofChannel: $0).map { WordVideo($0, now: now) } } ?? []
        // Every 말씀 channel but the 매일성경 one, which the others are
        // read against, and the psalm readings', a thousand titles of
        // chapters read aloud.
        // The church's streams, by the moment each went up: on the day
        // itself a service's title has no day in it, and the clock is
        // what says it is the Sunday's (WordWeek).
        let streams = Dictionary((recordings ?? ServiceRecordingStore.shared.recordings).map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        var churchVideos = channels
            .filter { $0.youtubeChannelId != qt && $0.youtubeChannelId != psalm }
            .flatMap { videos(ofChannel: $0.youtubeChannelId) }
            .map { WordVideo($0, stream: streams[$0.videoId], now: now) }
        let held = Set(churchVideos.map(\.id))
        churchVideos += streams.values.filter { !held.contains($0.id) }
            .sorted { $0.startedAt > $1.startedAt }
            .map { WordVideo($0) }
        let marks = allPlaylists.filter { $0.purposeRaw == Purpose.word.rawValue }.compactMap(\.titleFilter)
        #if DEBUG
        // -uiTestWordNoSermon: the week as it is before the preaching is
        // cut out and put up.
        if DebugHarness.args.contains("-uiTestWordNoSermon") {
            churchVideos.removeAll { video in marks.contains { !$0.isEmpty && video.title.contains($0) } }
        }
        #endif
        let read = Week(
            sunday: WordWeek.latestSunday(among: churchVideos, title: \.title, duration: \.duration,
                                          isWaiting: \.isWaiting, published: \.publishedAt,
                                          isStream: \.isStream, sermonMarks: marks, now: now),
            readings: WordWeek.readings(among: qtVideos, title: \.title, now: now),
            church: churchVideos,
            books: ChurchDaily.readings(of: qtVideos, title: \.title, now: now))
        if read != week { week = read }
        findChurch()
        #if DEBUG
        runHarness()
        #endif
    }

    private func findChurch() {
        let day = shownDay
        let found = ChurchDaily.find(day: day, isToday: day == today, readings: week.books, among: week.church,
                                     title: \.title, channel: \.channelId,
                                     isLive: \.isLive, isWaiting: \.isWaiting)
        // Set only when it is another answer: this runs at every save.
        if !Self.same(found, church) { church = found }
    }

    private static func same(_ a: ChurchDaily.Answer<WordVideo>, _ b: ChurchDaily.Answer<WordVideo>) -> Bool {
        switch (a, b) {
        case (.none, .none): return true
        case let (.awaited(x), .awaited(y)): return x == y
        case let (.episode(v, s, l), .episode(w, t, m)): return v == w && s == t && l == m
        default: return false
        }
    }

    #if DEBUG
    /// -uiTestWord note | daily | journal | channel, -uiTestWordDay N:
    /// once, when the week is first in hand.
    private func runHarness() {
        guard !harnessRan else { return }
        harnessRan = true
        if let weeks = DebugHarness.wordWeek { weekOffset = weeks }
        if let at = DebugHarness.wordDay {
            let days = WordWeek.days(from: shownSunday)
            if days.indices.contains(at) { selected = days[at] }
        }
        // A moment later: a sheet put up while the tabs are still being
        // set (the sample team adds one) is taken down with them.
        Task {
            try? await Task.sleep(for: .seconds(2))
            openForHarness()
        }
    }

    private func openForHarness() {
        switch DebugHarness.word {
        case "note":
            if let sunday = week.sunday {
                writing = NoteTarget(kind: .sunday, day: sunday.day,
                                     passage: Self.together(sunday.passages), heading: sunday.headline)
            }
        case "daily":
            let day = shownDay
            writing = NoteTarget(kind: .daily, day: day, passage: week.readings[day]?.passage.display,
                                 heading: week.readings[day]?.headline)
        case "journal":
            pushed = .journal
        case "channel":
            if let first = channels.first { pushed = .channel(first.youtubeChannelId) }
        case "passage":
            if let sunday = week.sunday { reading = PassageSet(passages: sunday.passages) }
        default:
            break
        }
        if let sunday = week.sunday {
            print("[Word] sunday \(MeditationNotes.dayKey(sunday.day)) 「\(sunday.headline)」 \(sunday.passages.map(\.display)) by \(sunday.preacher ?? "-") sermon=\(sunday.sermon?.id ?? "-") service=\(sunday.service?.id ?? "-")")
        } else {
            print("[Word] no sunday among \(week.church.count) church videos")
        }
        print("[Word] readings \(week.readings.count) days; church \(church)")
    }
    #endif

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

    /// Playlists put in 말씀 — by link, or pinned from a channel's own
    /// list — under the channels on the shelf.
    private var pinnedPlaylists: [CachedPlaylist] {
        allPlaylists
            .filter { $0.purposeRaw == Purpose.word.rawValue }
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
        playlistError = nil
        host.play(queue: queue, startIndex: 0, purpose: .word)
    }

    // MARK: - Actions

    /// Fetches the 말씀 channels if they are due (FeedRefreshPolicy): the
    /// feeds are plain RSS, so it costs no quota and needs no account.
    private func arrive() async {
        #if DEBUG
        print("[SolaPraise] WordFeed channels=\(channels.count) allChannels=\(allChannels.count)")
        // A sample or seeded screen is looked at as it is.
        if DebugHarness.word != nil || DebugHarness.wordSeed || DebugHarness.wordRecording != nil { return }
        #endif
        guard !channels.isEmpty else { return }
        if HomeVideos.none(in: modelContext)
            || FeedRefreshPolicy.isDue(last: FeedStore.lastFetched(.word), newestAddition: channels.map(\.addedAt).max()) {
            await refresh(pulled: false)
        } else {
            await readRecordings(force: false)
        }
    }

    private func refresh(pulled: Bool = true) async {
        let client = auth.canReadYouTube ? AppServices.client(auth: auth, quota: quota) : nil
        await feed.refresh(purpose: .word, context: modelContext, client: client)
        await readRecordings(force: pulled)
    }

    /// The church's streams and the hour each went up: what says where
    /// the Sunday service begins in its recording (ServiceRecordingStore —
    /// one unit, an hour apart at the most). The playlists are 찬양's
    /// own; with none put there, what is kept is left as it is.
    ///
    /// Read again within the hour on a pull, and while a stream was last
    /// seen on air: a service still 「실황 중」 an hour after its end is
    /// the one thing here that goes stale by the minute.
    private func readRecordings(force: Bool) async {
        let lists = ServiceRecordingStore.livePlaylists(among: allPlaylists).map(\.playlistId)
        guard auth.canReadYouTube, !lists.isEmpty else { return }
        let store = ServiceRecordingStore.shared
        await store.refresh(playlists: lists, client: AppServices.client(auth: auth, quota: quota),
                            force: force || store.recordings.contains(where: \.isLive))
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

