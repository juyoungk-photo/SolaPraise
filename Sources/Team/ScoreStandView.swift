//
//  ScoreStandView.swift
//  SolaPraise
//
//  연주모드 for attached 악보: the team's own charts on a dark stand, in the
//  team's key.
//
//  Opening a chart reads its chords and moves them to the key the 순서 says
//  the song is played in — the transposition is the DEFAULT, not a tool you
//  go looking for, because the chart someone uploaded is usually in the
//  publisher's key and the team is usually not. The reader can still step
//  it up or down from there, see the original, and take the result away as
//  a PDF of the same page.
//
//  Shown as a preview over the page image, drawn with the same geometry the
//  export uses, so what was checked on screen is what goes into the file.
//

import SwiftUI
import Combine
import CryptoKit
import Photos
import UIKit
import PDFKit

struct ScoreStandItem: Identifiable, Hashable {
    let attachment: Attachment
    let song: String
    /// The key in the 순서, as the leader typed it. Nil when unset.
    let teamKey: String?
    /// Some pages of the file only — one song's pages of a 콘티 file. Nil
    /// for the whole file.
    var pages: [Int]? = nil
    /// How this version is named in the stand's version menu.
    var versionLabel: String? = nil
    /// From an earlier service — the chart the song was last played from,
    /// offered when this service has none. Shown as such, and never taken
    /// off from here: it belongs to that service.
    var earlierDay: Date? = nil
    /// The song's video, when the chart was opened from it playing — the
    /// recording the stand's player row plays. Else the 순서's.
    var videoId: String? = nil

    /// A song of the 순서 with no chart yet: on the stand as a page with
    /// its title, so the set reads in order and nobody wonders where it went.
    static func blank(song: String, key: String?, videoId: String?, date: Date) -> ScoreStandItem {
        ScoreStandItem(attachment: Attachment(date: date, song: song, name: song, fileId: "blank:" + song,
                                              url: URL(string: "about:blank")!, addedBy: ""),
                       song: song, teamKey: key, videoId: videoId)
    }

    var isBlank: Bool { attachment.fileId.hasPrefix("blank:") }

    /// The file and the pages: one 콘티 file is several songs on the stand,
    /// each read, transposed and corrected on its own.
    var id: String {
        pages.map { "\(attachment.id)#\($0.map(String.init).joined(separator: ","))" } ?? attachment.id
    }
}

struct ScoreStandView: View {
    /// The set as it stands: each song's chosen version.
    @State private var items: [ScoreStandItem]
    /// Every version of each song, newest first — chosen from in the header.
    /// State: a version taken off here leaves the chips at once.
    @State private var versions: [String: [ScoreStandItem]]
    /// The service whose 콘티 the versions are chosen for (ContiChoice).
    /// Nil where there is no 콘티 to put a version in.
    var contiScope: String?
    /// Takes a version off the song — its attachment — returning an error
    /// message, or nil. Nil where versions cannot be taken off here.
    var removeVersion: ((ScoreStandItem) async -> String?)?
    /// Shares a version chosen for the 콘티 with the team (the sheet's 콘티
    /// column); nil where there is no sheet to share it on.
    var shareChoice: ((ScoreStandItem) async -> String?)?
    /// Puts a new 콘티 made here up for the team (TeamStore.uploadConti),
    /// returning what happened in words; nil where it cannot be put up.
    var uploadSet: ((Data, String) async -> String)?
    /// Redrawn when a version is chosen for the 콘티 (kept in defaults).
    @State private var choiceTick = 0
    @State private var removing: ScoreStandItem?
    /// A spot on the page being read for a chord, and whether it found one.
    @State private var probing = false
    @State private var probeFound = false
    /// The file name for the whole set made into one PDF: the next 콘티
    /// version's, 「20261018 주일예배 찬양 v3」.
    /// The next 콘티's name, worked out when it is made — not when the
    /// stand opened: made twice on one stand, the second came out under
    /// the first one's name, 「v2」 twice.
    var nextSetName: (() -> String)?
    private var setFileName: String? { nextSetName?() }
    /// Make that file as soon as the stand opens — from 「새 콘티 버전 만들기」.
    var exportOnOpen = false
    /// A 예배's set: every chart read while it is open, from the song in
    /// front on, so its 연주 모드 never waits for one (readAhead).
    var readsAhead = false
    /// A 콘티 put up: its charts as put up, kept from the opening — what
    /// its PDF is made of, whatever is picked on the stand since.
    private var fixedItems: [ScoreStandItem]?
    /// Each song's corner line on the whole-set PDF, by song as written:
    /// 「2026/10/18 주일2부 - 1. 곡」 (ContiCaption).
    var setCaptions: [String: String] = [:]
    /// What a song's chart carries besides — the 헌금송's prayer and call,
    /// the 진행 — by song as written: shown above its page, and printed
    /// with it.
    var givenNotices: [String: String] = [:]
    /// The notices as shown and printed here: without the 진행 when this
    /// device has it turned off (「진행 끄기」).
    var notices: [String: String] {
        showsForm ? givenNotices : givenNotices.compactMapValues(SongForm.withoutForm)
    }
    /// 곡 정보 for a song, from the stand: its 진행 written where it is
    /// read. Given the song and how to close it; nil where it cannot be.
    var songInfo: ((String, @escaping () -> Void) -> AnyView?)?
    // `@Kept`, not `@AppStorage`, for every stored choice of the stand:
    // that draws the stand again at every write to the defaults, whatever
    // the key — while someone plays from it (KeptDefault).
    @Kept(SongForm.showsKey) private var showsForm = true
    @State private var infoSong: StandSong?
    /// Names the whole-set PDF: 「10월 12일 주일예배」.
    var setTitle: String?

    /// Which 콘티 the stand shows — the one put up, or the one being
    /// prepared — and the way to the other.
    struct SetMode {
        let label: String
        let other: String
        let switchTo: () -> Void
    }
    var setMode: SetMode?
    /// The versions as the team has them now: a chart a teammate proposes
    /// while the stand is open comes into its song's versions, read with
    /// the sheet — never polled.
    var refreshVersions: (() -> [String: [ScoreStandItem]])?
    /// A teammate's proposal: compared, not taken for the 콘티 by itself.
    var isProposal: ((ScoreStandItem) -> Bool)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var index: Int
    @StateObject private var model = ScoreStandModel()
    @EnvironmentObject private var team: TeamStore
    @Environment(\.openURL) private var openFile
    /// Edit mode: drag a chord, tap it to correct or remove it, press and
    /// hold on the page to add one recognition missed.
    @State private var editing = false
    /// 그리기: the drawer's own layer open to Pencil or finger.
    @State private var drawing = false
    /// Turning with the room's leader, while someone leads. Off once this
    /// member turns to another song themselves, until they ask again.
    @State private var following = true
    /// The song was turned to follow the leader, not by hand.
    @State private var followTurned = false
    /// The page at the top of each song's scroll, by stand item.
    @State private var pagePositions: [String: Int] = [:]
    /// The page alone: header, buttons and ✕ out of the way. A one-page
    /// chart on iPad lost its last staff and lyrics under the buttons. A tap
    /// on the page toggles it; editing brings everything back, since a tap
    /// there belongs to the chords.
    @State private var fullPage = false
    /// The song the pager was swiped to — as opposed to one turned to by
    /// the arrows or the leader, which the pager is brought to.
    @State private var swipedTo: Int?
    /// Whether the pager, made anew — after 편집, 그리기 — has been brought
    /// back to the song on the stand. Until then where it rests says
    /// nothing: it starts on the first song, and 완료 on the third turned
    /// the stand back to the first.
    @State private var pagerPlaced = false
    /// 연주 모드: how far the page has been drawn sideways by the finger —
    /// it follows the swipe, then goes, and the next comes in. Read only on
    /// letting go, it sat still under the finger and then jumped.
    @State private var swipeShift: CGFloat = 0
    @State private var pagerWidth: CGFloat = 0
    /// A song turned to by a swipe's slide: the pager is put there at once,
    /// under the slide, not scrolled there after it.
    @State private var pagerJumps = false
    /// 확대: how large the pages are laid out, 1 being the screen's width
    /// (a phone) or the screen (an iPad), up to `maxZoom`. Two fingers
    /// pinch it, as in Preview on a Mac; zoomed, the page pans both ways.
    /// The pages are laid out again at the new size, not scaled as a
    /// picture, so the words and chords stay sharp.
    @State private var zoom: CGFloat = 1
    static let maxZoom: CGFloat = 4
    /// 두 손가락을 모으면 닫기: a pinch in at 1× past this closes the stand.
    /// Zoomed, the same pinch only brings the page back to 1×; editing
    /// or drawing, it never closes — two fingers there scroll the page.
    static let closePinch: CGFloat = 0.75
    private var closesByPinch: Bool { zoom <= 1 && !editing && !drawing }
    /// The pinch in progress: the pages scaled on screen as a picture
    /// until it ends, then laid out at the new zoom.
    @State private var pagePinch: (scale: CGFloat, anchor: UnitPoint)?
    /// The scroll view under the pages, to keep what is under the fingers
    /// where it is when the pages are laid out at a new zoom.
    @State private var pagesScroll = ScrollHandle()
    /// When two fingers last pinched: a pinch's fingers drift, and that
    /// drift is not a swipe.
    @State private var lastPinch = Date.distantPast
    /// The key, large mid-page, from the moment a swipe goes up or down —
    /// as it is. Only a swipe carried on past `keyReach` steps it, and the
    /// card says so before the finger lifts; let go short, nothing changes.
    /// A semitone taken by a brushed swipe mid-song is heard before it is
    /// seen. After a step the card stays a moment: mid-song there is little
    /// else to say it took.
    @State private var keyCard: KeyCard?
    static let keyReach: CGFloat = 110
    /// Which way the swipe under the finger went, decided once as it
    /// starts: a sideways swipe never shows the key, an upward one never
    /// draws the page.
    @State private var swipeAxis: Axis?
    /// Down while a swipe is under the finger. A swipe the system takes
    /// back (a second gesture, an edge) never ends: when this goes up with
    /// the swipe still open, the page is put back whole.
    @GestureState private var swipeHeld = false
    /// 연주 모드 at the page's own size: swipes are read here, not scrolled —
    /// sideways a page on or back (and on into the next song), up or down
    /// the key a semitone. Buttons are hard to press while playing. Zoomed
    /// in, a swipe pans the page instead. The 코드표 is read down, longer
    /// than any screen, so one finger up or down scrolls it there: the key
    /// is KeyNudge's, or a song read through changed key on the way.
    private var swipeTurns: Bool { fullPage && !editing && !drawing && zoom <= 1 }
    private var showsChrome: Bool { !fullPage || editing }
    /// A phone's header and bottom bars, as last measured while shown: the
    /// room the page keeps clear of them in every mode, so it does not move
    /// when they go.
    @State private var phoneBars = PhoneBars()
    /// The iPad's bars, which a 악보 page lies under. The 코드표 keeps their
    /// room as its scroll's margins: its first line was under the header
    /// with no way to scroll it out.
    @State private var padBars = PhoneBars()
    struct PhoneBars { var top: CGFloat = 0; var bottom: CGFloat = 0 }
    /// How far apart the 코드표's lyrics sit, apart from their size.
    @Kept("score.chartSpacing") private var chartSpacing: Double = 1.35
    static let spacings: [(title: String, value: Double)] = [
        ("촘촘", 0.85), ("기본", 1.0), ("넓게", 1.35), ("아주 넓게", 1.7)
    ]
    /// The pinch in progress on the 코드표, as a factor of its size.
    @GestureState private var pinch: CGFloat = 1
    /// 코드표: the page read as bars of chords and lyrics, instead of the
    /// page itself. Remembered on this device.
    @Kept("score.showsChart") private var chartChosen = false
    /// 코드표 is a beta, off unless turned on in 설정 (user, 2026-10-31:
    /// "베타로만" — the reading is good, the line breaking not yet sure).
    /// Off, the 악보·코드표 switch and the ChordPro export are hidden, and a
    /// 코드표 chosen before opens as 악보. Both devices alike. A debug build
    /// also shows it with -uiTestChart, for the simulators.
    static let betaKey = "score.chartBeta"
    @Kept(ScoreStandView.betaKey) private var chartBeta = false
    static var chartEnabled: Bool {
        #if DEBUG
        if DebugHarness.showChart { return true }
        #endif
        return UserDefaults.standard.bool(forKey: betaKey)
    }
    private var chartOn: Bool {
        #if DEBUG
        if DebugHarness.showChart { return true }
        #endif
        return chartBeta
    }
    #if DEBUG
    private var showsChart: Bool { DebugHarness.showChart || (chartBeta && chartChosen) }
    #else
    private var showsChart: Bool { chartBeta && chartChosen }
    #endif
    /// 어둡게 보기 with 가사 외 흐리게: the page's printed chords go grey
    /// with the rest, so the chords are read and drawn clean over them.
    @Kept(DarkPages.key) private var darkPages = false
    @Kept(DarkPages.staffOnKey) private var darkShading = true
    @State private var entry: ChordEntry?
    /// A 코드표 line being corrected.
    @State private var editingLyrics: LyricLine?
    struct LyricLine: Identifiable {
        let item: ScoreStandItem
        let index: Int
        let chord: (UUID) -> String?
        let id = UUID()
    }
    @State private var choosingPage = false
    /// 가사 확인 open, for the song on the stand.
    @State private var checkingLyrics: ScoreStandItem?
    @State private var confirmingReread = false
    /// 가사 고치기: the chart whose lyrics are shown over its page, in 편집.
    /// Off on leaving 편집 or the song — read only for the chart asked.
    @State private var lyricsFor: String?
    /// A line of the page's lyrics being corrected.
    @State private var lyricEntry: LyricEntry?
    struct LyricEntry: Identifiable {
        let page: Int
        let line: Int
        let word: Int
        let id = UUID()
    }
    /// Where an added chord starts: near the top left of the page, clear of
    /// the title, ready to be dragged.
    static let addPoint = CGPoint(x: 0.2, y: 0.08)

    /// Typing a chord: correcting one (chord set) or adding one at a point.
    struct ChordEntry: Identifiable {
        let page: Int
        let chord: UUID?
        let point: CGPoint
        var text: String
        /// The page as printed round the chord, to check the reading by eye.
        var original: UIImage? = nil
        let id = UUID()
    }

    init(items: [ScoreStandItem], startAt: Int = 0, setTitle: String? = nil,
         versions: [String: [ScoreStandItem]] = [:], nextSetName: (() -> String)? = nil, exportOnOpen: Bool = false,
         fixedSet: Bool = false,
         setCaptions: [String: String] = [:],
         notices: [String: String] = [:],
         songInfo: ((String, @escaping () -> Void) -> AnyView?)? = nil,
         contiScope: String? = nil,
         removeVersion: ((ScoreStandItem) async -> String?)? = nil,
         shareChoice: ((ScoreStandItem) async -> String?)? = nil,
         uploadSet: ((Data, String) async -> String)? = nil,
         setMode: SetMode? = nil,
         refreshVersions: (() -> [String: [ScoreStandItem]])? = nil,
         isProposal: ((ScoreStandItem) -> Bool)? = nil,
         readsAhead: Bool = false,
         startsPerforming: Bool = false) {
        self.setMode = setMode
        self.readsAhead = readsAhead
        // 연주 모드 from the start: the page alone, as one tap would give it.
        _fullPage = State(initialValue: startsPerforming)
        self.refreshVersions = refreshVersions
        self.isProposal = isProposal
        _items = State(initialValue: items)
        _versions = State(initialValue: versions)
        self.contiScope = contiScope
        self.removeVersion = removeVersion
        self.shareChoice = shareChoice
        self.uploadSet = uploadSet
        self.nextSetName = nextSetName
        self.exportOnOpen = exportOnOpen
        self.fixedItems = fixedSet ? items.filter { !$0.isBlank } : nil
        self.setCaptions = setCaptions
        self.givenNotices = notices
        self.songInfo = songInfo
        self.setTitle = setTitle
        _index = State(initialValue: max(0, min(startAt, items.count - 1)))
    }

    private var item: ScoreStandItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    // In two: the whole chain as one expression was more than the type
    // checker would take.
    var body: some View {
        editPresentations(followingLeader(stand))
            .onReceive(team.$attachments.dropFirst()) { _ in takeNewVersions() }
            .onChange(of: editing) { _, on in if !on { lyricsFor = nil; lyricEntry = nil } }
            .onChange(of: index) { _, _ in lyricsFor = nil; lyricEntry = nil }
    }

    /// Charts put up since the stand opened, among their songs' versions —
    /// after the one in front, so nothing on screen moves.
    private func takeNewVersions() {
        guard let fresh = refreshVersions?() else { return }
        for (song, list) in fresh {
            let have = versions[song] ?? []
            let added = list.filter { new in !have.contains { $0.id == new.id } }
            guard !added.isEmpty else { continue }
            versions[song] = have.isEmpty ? added : [have[0]] + added + have.dropFirst()
        }
    }

    /// 세션 리더 따라가기: turning to where the leader is, and — leading — saying
    /// where this stand is as it turns.
    private func followingLeader<Content: View>(_ content: Content) -> some View {
        content
        .onChange(of: fullPage, initial: true) { _, on in model.performing = on }
        .onChange(of: model.lead) { _, lead in
            if let lead { if following { follow(lead) } } else { following = true }
        }
        .onChange(of: index) { _, now in
            #if DEBUG
            HitchLog.mark("index → \(now)")
            #endif
            // Turned by hand while someone leads: this member is looking
            // ahead or back, and is left there until they follow again.
            if followTurned { followTurned = false } else if model.lead != nil { following = false }
            if model.leading, items.indices.contains(now) {
                model.leaderMoved(items[now], page: pagePositions[items[now].id] ?? 0)
            }
        }
        .onChange(of: pagePositions) { _, _ in
            if model.leading, let item { model.leaderMoved(item, page: pagePositions[item.id] ?? 0) }
        }
        .onChange(of: item.flatMap { model.states[$0.id]?.targetRoot }) { _, _ in
            if let item { model.leaderChangedKey(item) }
        }
    }

    /// The songs. A tap goes into 연주 모드 and out again — the page alone,
    /// whole — and a swipe turns: sideways to the next song, down a song's
    /// pages one at a time.
    private var pagerArea: some View {
        songPager
            .offset(x: swipeShift)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pagerWidth = $0 }
            .onChange(of: swipeTurns) { _, on in if !on { swipeShift = 0 } }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !editing, !drawing else { return }
                withAnimation(.easeInOut(duration: 0.2)) { fullPage.toggle() }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 24)
                                    .updating($swipeHeld) { _, held, _ in held = true }
                                    .onChanged(swiping).onEnded(swiped),
                                 including: swipeTurns ? .all : .subviews)
            .onChange(of: swipeHeld) { _, held in
                // Taken back without ending: nothing turned, nothing stepped.
                guard !held, swipeAxis != nil else { return }
                swipeAxis = nil
                settleSwipe()
                if keyCard?.done == false { withAnimation(.easeIn(duration: 0.2)) { keyCard = nil } }
            }
            .overlay {
                if let keyCard {
                    KeyCardView(card: keyCard)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .accessibilityAction(named: fullPage ? "메뉴 보이기" : "연주 모드") {
                withAnimation(.easeInOut(duration: 0.2)) { fullPage.toggle() }
            }
            .accessibilityAction(named: "다음") { turn(1) }
            .accessibilityAction(named: "이전") { turn(-1) }
    }

    /// The chart's own song: played, scrubbed, marked (StandPlayerBar).
    @ViewBuilder
    private var practiceRow: some View {
        if showsChrome, let item {
            StandPlayerBar(item: item)
                .frame(maxWidth: .infinity)
                .background(sizeClass == .regular ? Color.black.opacity(0.88) : .clear)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// A swipe in 연주 모드, let go: sideways turns — or the page goes back
    /// whole — and up or down steps the key, if carried past `keyReach`.
    private func swiped(_ value: DragGesture.Value) {
        let axis = swipeAxis
        swipeAxis = nil
        // Two fingers scrolling a tall page are not a swipe (below).
        guard swipeTurns, Date().timeIntervalSince(lastPinch) > 0.4, let item,
              !(pagesScroll.scrollView.map { $0.isDragging || $0.isDecelerating } ?? false) else {
            settleSwipe()
            dropKeyCard()
            return
        }
        let dx = value.translation.width, dy = value.translation.height
        switch axis {
        case .horizontal?:
            // A page on only when drawn a good way across, or flicked:
            // anything less goes back, the page whole again. A nudge
            // turned the page mid-song.
            let step = dx < 0 ? 1 : -1
            let width = max(pagerWidth, 320), speed = value.velocity.width
            let turns = abs(dx) > width * 0.3 || (abs(speed) > 500 && (speed < 0) == (dx < 0))
            if turns, canTurn(step) { slide(step) } else { settleSwipe() }
        case .vertical?:
            guard !showsChartFor(item) else { return }
            let step = keyStep(dy)
            guard step != 0 else { dropKeyCard(); return }
            Task {
                await model.stepAsking(item, step)
                let card = KeyCard(name: keyCardName(item, stepped: 0), step: step, done: true)
                withAnimation(.easeOut(duration: 0.12)) { keyCard = card }
                try? await Task.sleep(for: .milliseconds(900))
                if keyCard == card { withAnimation(.easeIn(duration: 0.25)) { keyCard = nil } }
            }
        case nil:
            settleSwipe()
        }
    }

    /// A swipe in 연주 모드 as it goes. Its way is taken from where it
    /// first went. Sideways, the page follows the finger — held back where
    /// there is no page to turn to. Up or down, the key card: the key as
    /// it is, then the key it would step to once past `keyReach`.
    private func swiping(_ value: DragGesture.Value) {
        guard swipeTurns, Date().timeIntervalSince(lastPinch) > 0.4,
              !(pagesScroll.scrollView.map { $0.isDragging || $0.isDecelerating } ?? false) else {
            settleSwipe()
            dropKeyCard()
            return
        }
        let dx = value.translation.width, dy = value.translation.height
        if swipeAxis == nil { swipeAxis = abs(dx) >= abs(dy) ? .horizontal : .vertical }
        switch swipeAxis {
        case .horizontal?:
            swipeShift = canTurn(dx < 0 ? 1 : -1) ? dx : dx * 0.25
        case .vertical?:
            guard let item, !showsChartFor(item) else { return }
            let step = keyStep(dy)
            let card = KeyCard(name: keyCardName(item, stepped: step), step: step)
            if keyCard != card { withAnimation(.easeOut(duration: 0.12)) { keyCard = card } }
        case nil:
            break
        }
    }

    /// Up a semitone, down one, or none: only past `keyReach`.
    private func keyStep(_ dy: CGFloat) -> Int {
        dy <= -Self.keyReach ? 1 : dy >= Self.keyReach ? -1 : 0
    }

    /// The key the song is in — or would be, stepped — as the card shows
    /// it: its name where the chart's key is known, else how far from the
    /// print.
    private func keyCardName(_ item: ScoreStandItem, stepped delta: Int) -> String {
        guard var state = model.states[item.id] else { return "원키" }
        if delta != 0 {
            // As the press will land (stepAsking): a chart not yet read goes
            // to the team's key first, and no further; otherwise a step from
            // the key on screen — the print, on 원본.
            if !state.isRead, let team = state.defaultShift, team != 0 {
                state.shift = team
            } else {
                state.shift = ScoreStandModel.stepped(state.showsOriginal ? 0 : state.shift, delta)
            }
            state.showsOriginal = false
        }
        return ScoreStandModel.keyName(state) ?? shiftLabel(state)
    }

    /// The card gone, unless it is saying a step was taken.
    private func dropKeyCard() {
        guard keyCard != nil, keyCard?.done == false else { return }
        withAnimation(.easeIn(duration: 0.2)) { keyCard = nil }
    }

    private func settleSwipe() {
        guard swipeShift != 0 else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) { swipeShift = 0 }
    }

    /// The page slid off the way it was swiped, the next one in behind it.
    private func slide(_ step: Int) {
        let width = max(pagerWidth, 320)
        withAnimation(.easeIn(duration: 0.12)) { swipeShift = step > 0 ? -width : width }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                turn(step, animated: false)
                swipeShift = step > 0 ? width * 0.4 : -width * 0.4
            }
            withAnimation(.easeOut(duration: 0.18)) { swipeShift = 0 }
        }
    }

    /// Whether there is a page — or a song — that way.
    private func canTurn(_ step: Int) -> Bool {
        guard let item else { return false }
        // The 코드표 is one scroll, not pages: sideways is the next song.
        if showsChartFor(item) { return items.indices.contains(index + step) }
        let count = model.states[item.id]?.pages.count ?? 1
        return (0..<count).contains((pagePositions[item.id] ?? 0) + step) || items.indices.contains(index + step)
    }

    /// A page on, or back — and past a song's last page, the next song.
    private func turn(_ step: Int, animated: Bool = true) {
        guard let item else { return }
        // On the 코드표 a swipe turned a PDF page nobody could see — and,
        // leading, sent it to the room. The next song, straight away.
        if showsChartFor(item) { go(step, animated: animated); return }
        let count = model.states[item.id]?.pages.count ?? 1
        let page = (pagePositions[item.id] ?? 0) + step
        if (0..<count).contains(page) {
            if animated {
                withAnimation(.easeOut(duration: 0.25)) { pagePositions[item.id] = page }
            } else {
                pagePositions[item.id] = page
            }
        } else {
            go(step, animated: animated)
        }
    }

    /// To the leader's song and page — not while editing or drawing, which
    /// the member is in the middle of.
    private func follow(_ lead: ScoreStandModel.Lead) {
        guard !editing, !drawing, let target = items.firstIndex(where: lead.matches) else { return }
        if target != index {
            followTurned = true
            withAnimation(.easeOut(duration: 0.2)) { index = target }
        }
        withAnimation(.easeOut(duration: 0.25)) { pagePositions[items[target].id] = lead.page }
        if let root = lead.root { model.show(items[target], in: root) }
    }

    /// Written only when the page really changed. A song's scroll says
    /// where it is as it comes on screen — mid-swipe, as the pager slides
    /// to it — and writing that every time redrew the stand under the
    /// pager's own animation, which then stopped between two songs.
    /// The pages laid out at `target` zoom, the spot that was under the
    /// fingers — `point`, in the pages' own coordinates before the change
    /// — kept where it is on screen: the scroll's offset moves with it.
    /// Set once the layout has caught up, a frame later.
    private func setZoom(_ target: CGFloat, keeping point: CGPoint) {
        let ratio = target / zoom
        let offset = pagesScroll.scrollView?.contentOffset ?? .zero
        pagePinch = nil
        zoom = target
        guard ratio != 1 else { return }
        DispatchQueue.main.async {
            guard let scroll = pagesScroll.scrollView else { return }
            let wanted = CGPoint(x: offset.x + point.x * (ratio - 1), y: offset.y + point.y * (ratio - 1))
            let maxX = max(0, scroll.contentSize.width - scroll.bounds.width + scroll.adjustedContentInset.right)
            let maxY = max(0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(CGPoint(x: min(max(wanted.x, -scroll.adjustedContentInset.left), maxX),
                                            y: min(max(wanted.y, -scroll.adjustedContentInset.top), maxY)), animated: false)
        }
    }

    private func pagePosition(_ item: ScoreStandItem) -> Binding<Int?> {
        Binding(get: { pagePositions[item.id] }, set: { page in
            guard let page, page != (pagePositions[item.id] ?? 0) else { return }
            pagePositions[item.id] = page
        })
    }

    private func leadControl(inRow: Bool) -> some View {
        LeadControl(model: model, inRow: inRow, following: following,
                    available: model.lead.map { lead in items.contains(where: lead.matches) } ?? true,
                    onLead: { if let item { model.startLeading(item, page: pagePositions[item.id] ?? 0) } },
                    onFollow: { following = $0; if $0, let lead = model.lead { follow(lead) } })
    }

    /// What editing presents over the stand: taking a version off, a 코드표
    /// line's lyrics, a chord typed or turned to.
    private func editPresentations<Content: View>(_ content: Content) -> some View {
        content
        // Alerts, not confirmation dialogs, for a yes or no: on an iPad a
        // dialog is a popover pointing at what it hangs from — here the
        // whole stand — and it came up clipped, its button hard to find.
        .alert("이 악보를 지울까요?", isPresented: Binding(get: { removing != nil },
                                                        set: { if !$0 { removing = nil } }),
               presenting: removing) { version in
            Button("지우기", role: .destructive) { Task { await remove(version) } }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("팀 시트의 첨부에서 빠지고, 이 계정이 올린 파일이면 드라이브에서도 지워집니다. 되돌릴 수 없습니다.")
        }
        .sheet(item: $editingLyrics) { line in
            if let systems = model.charts[line.item.id], systems.indices.contains(line.index) {
                LyricEditSheet(line: systems[line.index], chord: line.chord,
                               onSave: { edited in
                                   model.fixLyrics(line.item, line: line.index, edited: edited)
                                   editingLyrics = nil
                               },
                               onCancel: { editingLyrics = nil })
            }
        }
        .sheet(item: $checkingLyrics) { item in
            LyricCheckSheet(systems: model.charts[item.id] ?? [], song: item.song)
        }
        .sheet(item: $infoSong) { song in
            songInfo?(song.id) { infoSong = nil }
        }
        .alert("악보", isPresented: .constant(model.note != nil)) {
            Button("확인") {
                model.note = nil
                if let pending = model.pendingExport {
                    model.pendingExport = nil
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        model.export = pending
                    }
                }
            }
        } message: {
            Text(model.note ?? "")
        }
        // Presented by UIKit from the top, not as a `.sheet`: from a stand
        // opened in 작업실 the sheet never appeared. See SharePresenter.
        .onChange(of: model.export?.id) { _, id in
            guard id != nil, let file = model.export else { return }
            SharePresenter.present(file.url) { model.export = nil }
        }
        .alert("코드를 다시 읽을까요?", isPresented: $confirmingReread) {
            Button("다시 읽기", role: .destructive) {
                if let item { Task { await model.resetEdits(item) } }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("손으로 고친 코드는 지워집니다.")
        }
        .confirmationDialog("어느 쪽에 넣을까요?", isPresented: $choosingPage, titleVisibility: .visible) {
            ForEach(0..<(item.flatMap { model.states[$0.id]?.pages.count } ?? 0), id: \.self) { page in
                Button("\(page + 1)쪽") {
                    entry = ChordEntry(page: page, chord: nil, point: Self.addPoint, text: "")
                }
            }
            Button("취소", role: .cancel) {}
        }
        // A sheet, not an alert: the chord typed, or turned to on wheels.
        // On iPad a popover at the chord instead (ScorePageView), narrow,
        // the page still in view beside it.
        .sheet(isPresented: Binding(get: { entry != nil && sizeClass != .regular },
                                    set: { if !$0 { entry = nil } })) {
            if let current = entry { chordEntryView(current) }
        }
        // 가사 고치기: a sheet on both — on iPad a popover at the syllable
        // was pushed up by the keyboard until its 저장 was off screen. The
        // sheet shows the print round the syllable itself.
        .sheet(item: $lyricEntry) { current in lyricEditor(current) }
    }

    /// 가사 고치기 for the line of a syllable tapped on the page.
    @ViewBuilder
    private func lyricEditor(_ current: LyricEntry) -> some View {
        if let item, let read = model.readLyrics(item, page: current.page), read.indices.contains(current.line),
           let shown = model.shownLyrics(item, page: current.page) {
            PageLyricEditor(read: read[current.line].words.map(\.text),
                            shown: shown[current.line].words.map(\.text),
                            focus: current.word,
                            original: { word in model.lyricPatch(item, page: current.page, line: current.line, word: word) },
                            onSave: { edited in
                                model.fixPageLyrics(item, page: current.page, line: current.line, edited: edited)
                                lyricEntry = nil
                            },
                            onCancel: { lyricEntry = nil })
        }
    }

    /// The name of the 편집 on, at the head of its hint.
    private static func editMode(_ symbol: String, _ name: String) -> Text {
        Text("\(Image(systemName: symbol)) \(name)").bold().foregroundStyle(.white) + Text("  ")
    }

    /// 가사 고치기, in the bar beside the size buttons — which size the
    /// lyrics while it is on: the lyrics read — now, if this chart's never
    /// were — and drawn over the page to be checked and corrected. Pressed
    /// again, put away. At the top of the page, beside 코드 다시 읽기, it
    /// was out of the way of the hand and went unseen.
    ///
    /// Its room is kept outside 편집 too, empty: the bar is laid out the
    /// same in both modes, so 편집 and 완료 stay one button in one place.
    private func lyricsPill(_ item: ScoreStandItem) -> some View {
        let on = lyricsFor == item.id
        let shown = editing && !showsChart
        return Button {
            if on { lyricsFor = nil; lyricEntry = nil } else {
                lyricsFor = item.id
                Task { await model.readLyrics(item) }
            }
        } label: {
            pill(Text("가사").font(.system(size: 16, weight: .semibold)), active: on)
        }
        .disabled(model.states[item.id]?.showsOriginal == true)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .accessibilityLabel(on ? "가사 고치기 끝내기" : "가사 고치기 — 읽은 가사를 악보 위에 보고 고치기")
    }

    /// A chord tapped in 편집: 코드 고치기 at once, 지우기 inside it — one
    /// tap fewer than a menu of the two first.
    private func correct(page: Int, chord: UUID) {
        guard let item else { return }
        let shown = model.displayed(chord, page: page, in: item) ?? ""
        let place = model.states[item.id]?.pages[page].chords.first { $0.id == chord }
            .map { CGPoint(x: $0.placed.midX, y: $0.placed.midY) } ?? .zero
        entry = ChordEntry(page: page, chord: chord, point: place, text: shown,
                           original: model.originalPatch(item, page: page, chord: chord))
    }

    /// 코드 추가 / 코드 고치기 for an entry — as a sheet on a phone, a
    /// popover on iPad.
    private func chordEntryView(_ current: ChordEntry) -> some View {
        ChordEntrySheet(
            title: current.chord == nil ? "코드 추가" : "코드 고치기",
            original: current.original,
            message: current.chord != nil
                ? "지금 화면에 보이는 키로 고르거나 적으세요. 코드가 아닌 글자를 잘못 읽었다면 지우세요."
                : current.point != Self.addPoint
                    ? (probeFound ? "그 자리에서 읽은 코드입니다. 맞으면 저장하고, 아니면 고치세요."
                                  : "그 자리에서 코드를 읽지 못했습니다. 고르거나 적으면 그 자리에 놓입니다.")
                    : "지금 화면에 보이는 키로 고르거나 적으세요. 페이지 위쪽에 놓이니, 끌어서 제자리로 옮기세요.",
            initial: current.text,
            startRoot: item.flatMap(shownKey),
            compact: sizeClass == .regular,
            // Correcting: 지우기 is here, for a word read as a chord. Its
            // place stays a dotted box while editing; a tap brings it back.
            onDelete: current.chord.map { chord in
                {
                    if let item { model.remove(item, page: current.page, chord: chord) }
                    entry = nil
                }
            },
            onSave: { text in
                if let item, let failure = model.write(text, item, page: current.page,
                                                       chord: current.chord, at: current.point) {
                    model.note = failure
                }
                entry = nil
            },
            onCancel: { entry = nil })
    }

    private var stand: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            if let item {
                Group {
                    // On an iPad the page is the whole screen and the bars lie
                    // over it — a little of the page under them, which 연주
                    // 모드 takes away — so the page never moves: not for 연주
                    // 모드, not for 편집 or 그리기, where a chord is checked
                    // against the page where it was.
                    if sizeClass == .regular {
                        ZStack {
                            pagerArea
                            if showsChrome {
                                VStack(spacing: 0) {
                                    Built { header(item) }
                                        .background(Color.black.opacity(0.88))
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { padBars.top = $0 }
                                    Spacer(minLength: 0)
                                    VStack(spacing: 0) {
                                        practiceRow
                                        Built { controls(item) }
                                            .background(Color.black.opacity(0.88))
                                    }
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { padBars.bottom = $0 }
                                }
                                .transition(.opacity)
                            }
                        }
                    } else {
                        // A phone's bars lie over the page too, and the page
                        // keeps their room as its scroll's margins in every
                        // mode (phoneBars). Stacked beside it, the page rose
                        // by the header's height on entering 연주 모드 — a
                        // player lost their place. Now 연주 모드 leaves it
                        // where it was, and the room is the page's once it
                        // is scrolled.
                        ZStack {
                            pagerArea
                            VStack(spacing: 0) {
                                if showsChrome {
                                    Built { header(item) }
                                        .background(Color.black)
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { phoneBars.top = $0 }
                                        .transition(.move(edge: .top).combined(with: .opacity))
                                }
                                Spacer(minLength: 0)
                                if showsChrome {
                                    VStack(spacing: 0) {
                                        practiceRow
                                        Built { controls(item) }
                                    }
                                    .background(Color.black)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { phoneBars.bottom = $0 }
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                                }
                            }
                        }
                    }
                }
                .foregroundStyle(.white)
                .task(id: item.id) { await model.load(item) }
                .task {
                    // 「새 콘티 버전 만들기」: the set as chosen, made into one file.
                    if exportOnOpen { await model.exportSet(contiItems, title: setTitle, fileName: setFileName, captions: setCaptions, notices: notices, upload: uploadSet) }
                }
                #if DEBUG
                .task {
                    if DebugHarness.exportScoreSet { await model.exportSet(contiItems, title: setTitle, fileName: setFileName, captions: setCaptions, notices: notices, upload: uploadSet) }
                }
                #endif
            }

            // 연주 모드: the key up or down mid-song — a song that steps up
            // for its last chorus — without bringing the bars back.
            if fullPage, !editing, !drawing, let item, model.states[item.id]?.isRead == true {
                KeyNudge(model: model, item: item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 10)
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }

            // Nothing to show — said, rather than a black screen.
            if item == nil {
                Text("열 수 있는 악보가 없습니다.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if showsChrome {
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(14)
                }
                .accessibilityLabel("닫기")
            }
        }
        // Nothing on the stand itself takes typing; an editor over it
        // brings the keyboard, and the page shrank under it on iPad.
        .ignoresSafeArea(.keyboard)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        // Same rule as the chord stand: a set runs forty minutes and
        // nobody touches the screen. It must not sleep mid-song.
        .onAppear {
            #if DEBUG
            HitchLog.begin()
            HitchLog.mark("stand appears")
            #endif
            UIApplication.shared.isIdleTimerDisabled = true
            model.team = team
            model.nearbyName = team.lastActingEmail.flatMap { team.rosterName(for: $0) } ?? UIDevice.current.name
            model.joinRoom(items: items, team: TeamSheetSource.current)
        }
        // A 예배's charts read now, the one in front first — after it is up,
        // so its own opening is not kept waiting.
        .task {
            guard readsAhead else { return }
            try? await Task.sleep(for: .seconds(1))
            await model.readAhead(items, from: index)
        }
        #if DEBUG
        // -uiTestLyricSteps: 일반, then 편집, then 가사 고치기, ten seconds
        // apart, then a line's editor — to screenshot each from outside,
        // and see the page stay where it was, on a simulator nobody taps.
        .task {
            guard DebugHarness.args.contains("-uiTestLyricSteps"), let item else { return }
            try? await Task.sleep(for: .seconds(10))
            await model.ensureRead(item)
            editing = true
            print("[LyricSteps] 편집")
            try? await Task.sleep(for: .seconds(10))
            lyricsFor = item.id
            await model.readLyrics(item)
            print("[LyricSteps] 가사 고치기")
            // Then the editor on the first syllable corrected, else the first read.
            try? await Task.sleep(for: .seconds(6))
            guard let lines = model.shownLyrics(item, page: 0), !lines.isEmpty else { return }
            let spot = model.correctedLyrics(item, page: 0).first ?? LyricSpot(line: 0, word: 0)
            lyricEntry = LyricEntry(page: 0, line: spot.line, word: spot.word)
        }
        // -uiTestAutoTurn: on through the songs and back, four seconds a
        // song, with -uiTestHitches timing it — a turn measured on a
        // simulator nobody swipes. By the arrows' way: the pager's own
        // swipe is the hand's, and needs one.
        .task {
            guard DebugHarness.args.contains("-uiTestAutoTurn"), items.count > 1 else { return }
            try? await Task.sleep(for: .seconds(8))
            for step in Array(repeating: 1, count: items.count - 1) + Array(repeating: -1, count: items.count - 1) {
                go(step)
                try? await Task.sleep(for: .seconds(4))
            }
            print("[AutoTurn] done")
        }
        // -uiTestKeyStep: a semitone up, twelve seconds in — to screenshot
        // the bar off the team's key and see it keep its one line.
        .task {
            guard DebugHarness.args.contains("-uiTestKeyStep"), let item else { return }
            try? await Task.sleep(for: .seconds(12))
            await model.stepAsking(item, 1)
            print("[KeyStep] +1")
        }
        // -uiTestRehearsalEdit: take the first chord off, as a hand would,
        // once the room has had time to connect — to watch it leave the
        // other simulator's stand.
        .task {
            guard DebugHarness.args.contains("-uiTestRehearsalEdit"), let item else { return }
            try? await Task.sleep(for: .seconds(15))
            await model.ensureRead(item)
            if let first = model.states[item.id]?.pages.first?.chords.first {
                print("[Rehearsal] removing \(first.original) — peers: \(RehearsalLink.shared.peers)")
                model.remove(item, page: 0, chord: first.id)
            }
        }
        #endif
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.leaveRoom()
        }
        .focusable()
        .onKeyPress(.rightArrow) { go(1); return .handled }
        .onKeyPress(.leftArrow) { go(-1); return .handled }
        #if DEBUG
        .onChange(of: item.flatMap { model.charts[$0.id]?.isEmpty == false } ?? false) { _, ready in
            if ready, DebugHarness.lyricCheckVideo != nil, checkingLyrics == nil { checkingLyrics = item }
        }
        #endif
    }

    /// A spot pressed while editing: read for a chord, and offered to add
    /// there — as read, or empty to type when nothing could be made out.
    private func probe(_ item: ScoreStandItem, page: Int, at point: CGPoint) {
        guard !probing else { return }
        probing = true
        Task {
            let found = await model.readChord(item, page: page, at: point)
            probing = false
            probeFound = found != nil
            entry = ChordEntry(page: page, chord: nil, point: found?.center ?? point, text: found?.text ?? "",
                               original: model.originalPatch(item, page: page, around: found?.center ?? point))
        }
    }

    /// A notice for the song — its first line the heading — on the stand
    /// as it is on the printed chart.
    /// Read out from a stand mid-service: large — the call in body text and
    /// the name in a headline were too small to read at a music stand's
    /// distance. Who prays stands out on a line of its own.
    private func noticeCard(_ notice: String, song: String? = nil) -> some View {
        // The 진행, last when there is one, is drawn as its parts: a band
        // reads 「V1 C V2 C B C」 at a glance, not a sentence.
        var lines = notice.components(separatedBy: "\n")
        let form = lines.last.flatMap { last in
            last.hasPrefix(SongForm.label + ":") ? SongForm.read(notes: last).form : nil
        }
        if form != nil { lines.removeLast() }
        let first = lines.first ?? ""
        let isOffering = first.hasPrefix("헌금")
        // 「헌금 찬양 · 헌금기도: 홍길동 형제님」 → the heading and the name.
        let parts = first.components(separatedBy: "헌금기도:")
        let heading = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
        let prayer = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
        let wide = sizeClass == .regular
        return VStack(alignment: .leading, spacing: wide ? 12 : 8) {
            if !heading.isEmpty {
                Label(heading, systemImage: isOffering ? "gift" : "note.text")
                    .font(.system(size: wide ? 24 : 20, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            if let prayer, !prayer.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("헌금기도")
                        .font(.system(size: wide ? 22 : 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(prayer)
                        .font(.system(size: wide ? 30 : 24, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            // Before the call: the band reads the road map, the leader the
            // words — and a long call pushed it under the player bar.
            if let form { formRow(form, wide: wide, song: song) }
            if lines.count > 1 {
                Text(lines.dropFirst().joined(separator: "\n"))
                    .font(.system(size: wide ? 24 : 20))
                    .lineSpacing(wide ? 6 : 4)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(wide ? 22 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.1)))
    }

    /// 「진행」 and the parts in order, each a tile large enough to read
    /// from the stand, its note under it; 「|」 where the song goes round
    /// again. Outside 연주 모드 a tap offers 곡 정보, to change it, and to
    /// turn the 진행 off on this device — on the stand and in its PDFs.
    /// In 연주 모드 a tap is the page's.
    private func formRow(_ form: SongForm, wide: Bool, song: String?) -> some View {
        let row = HStack(alignment: .center, spacing: 10) {
            Text(SongForm.label)
                .font(.system(size: wide ? 20 : 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            ChipFlow(spacing: wide ? 8 : 6, lineSpacing: 6) {
                ForEach(Array(form.parts.enumerated()), id: \.offset) { index, part in
                    if part.newRound, index > 0 {
                        Text("|")
                            .font(.system(size: wide ? 28 : 23, weight: .light))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    VStack(spacing: 1) {
                        Text(part.name + (part.times > 1 ? "×\(part.times)" : ""))
                            .font(.system(size: wide ? 26 : 21, weight: .bold, design: .monospaced))
                        if let note = part.note {
                            Text(note)
                                .font(.system(size: wide ? 15 : 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, wide ? 10 : 8).padding(.vertical, wide ? 4 : 3)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.35)))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("진행 " + form.parts.map(\.spoken).joined(separator: ", "))
        // The same menu in every mode, only deaf in 연주 모드: swapped for
        // the bare row as the mode changed under it, the menu took 곡 정보
        // down with it as it opened.
        return Menu {
            if let song, songInfo?(song, {}) != nil {
                Button("진행 고치기 — 곡 정보", systemImage: "pencil") {
                    // Once the menu has gone: asked for as it closes, the
                    // sheet does not come up.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { infoSong = StandSong(id: song) }
                }
            }
            Button("이 기기에서 진행 끄기", systemImage: "eye.slash") { showsForm = false }
        } label: { row }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .allowsHitTesting(!fullPage)
    }

    /// The key the page is showing: the printed one under 원본, else the
    /// one it has been moved to.
    private func shownKey(_ item: ScoreStandItem) -> String? {
        guard let state = model.states[item.id],
              let root = state.showsOriginal ? state.scoreRoot : state.targetRoot else { return nil }
        return ScoreStandModel.name(root, flats: state.useFlats)
    }

    // MARK: - Header

    /// The song's versions — each 콘티's pages, each chart attached — side
    /// by side, newest first, one tap to turn to. They were behind a menu,
    /// and a song with two charts read as a song with one. The choice is
    /// the set's: it goes into the next 콘티 made from here.
    @ViewBuilder
    private func versionChips(_ item: ScoreStandItem) -> some View {
        if let options = versions[item.song], options.count > 1 {
            let _ = choiceTick
            let names = VersionChips.names(options.map { option in
                VersionChips.Version(label: option.versionLabel ?? option.attachment.name,
                                     key: model.chartKeyName(option),
                                     by: option.attachment.addedBy.isEmpty ? nil
                                        : team.rosterName(for: option.attachment.addedBy),
                                     note: option.earlierDay.map { "지난 " + $0.formatted(.dateTime.month(.defaultDigits).day()) })
            }, songs: [item.song, PlanSongTitle.split(item.song).title])
            let inConti = contiScope.flatMap { ContiChoice.pick(options, scope: $0, song: item.song, isProposal: isProposal)?.id }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { offset, option in
                        let selected = option.id == item.id
                        Button {
                            guard !selected, let at = items.firstIndex(where: { $0.id == item.id }) else { return }
                            items[at] = option
                            Task { await model.load(option) }
                        } label: {
                            HStack(spacing: 4) {
                                // The one the 콘티 takes, marked on its chip:
                                // looking at another changes nothing.
                                if option.id == inConti {
                                    Image(systemName: "checkmark.circle.fill").font(.system(size: 12))
                                }
                                Text(names[offset])
                                if offset == 0 {
                                    Text("최신").font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(Capsule().fill(Color.white.opacity(selected ? 0.25 : 0.15)))
                                }
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Capsule().fill(selected ? Color.accentColor : Color.white.opacity(0.12)))
                            .foregroundStyle(selected ? Color.black : Color.white)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel((option.versionLabel ?? option.attachment.name)
                                            + (offset == 0 ? ", 최신" : "") + (option.id == inConti ? ", 콘티에 들어감" : ""))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }

                    // For the version on screen: put it in the 콘티, or take
                    // it off the song — compare, keep one, and that is it.
                    if let contiScope {
                        if item.id == inConti {
                            Label("콘티에 들어감", systemImage: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.leading, 6)
                        } else {
                            Button {
                                ContiChoice.choose(item.id, scope: contiScope, song: item.song)
                                // Marked for the team, so every member's 콘티 —
                                // and the sheet — takes the same one.
                                // Marked here at once; the sheet says when it
                                // has it (Toast.sheet).
                                markChosen(item)
                                if let shareChoice {
                                    Task {
                                        let failure = await shareChoice(item)
                                        if let failure {
                                            model.note = failure
                                            // Not the team's: this device's own, and it holds here.
                                            ContiChoice.choose(item.id, scope: contiScope, song: item.song, overridesTeam: true)
                                        }
                                        Toast.shared.sheet(failure,
                                                           saved: "「\(PlanSongTitle.split(item.song).title)」 콘티 버전 — 시트에 저장됨")
                                    }
                                } else {
                                    ContiChoice.choose(item.id, scope: contiScope, song: item.song, overridesTeam: true)
                                }
                                choiceTick += 1
                            } label: {
                                Label("콘티에 넣기", systemImage: "checkmark.circle")
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .overlay(Capsule().stroke(Color.accentColor, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                            .padding(.leading, 6)
                        }
                    }
                    // A song's own chart only: a 콘티's pages are the 콘티
                    // file's, taken off from its own menu.
                    if removeVersion != nil, item.pages == nil, !item.attachment.belongsToService, item.earlierDay == nil {
                        Button { removing = item } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 30, height: 28)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.75))
                        .accessibilityLabel("이 버전 지우기")
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    /// The stand's own copies of the song's versions marked as the sheet now
    /// has them: the chosen one ✓, the others not.
    private func markChosen(_ item: ScoreStandItem) {
        guard var list = versions[item.song] else { return }
        let chosen = item.pages == nil && item.earlierDay == nil ? item.attachment.fileId : nil
        for index in list.indices where list[index].pages == nil && list[index].earlierDay == nil {
            var attachment = list[index].attachment
            attachment.chosenForConti = attachment.fileId == chosen
            list[index] = ScoreStandItem(attachment: attachment, song: list[index].song, teamKey: list[index].teamKey,
                                         pages: list[index].pages, versionLabel: list[index].versionLabel)
        }
        versions[item.song] = list
        if let at = items.firstIndex(where: { $0.song == item.song }),
           let updated = list.first(where: { $0.id == items[at].id }) { items[at] = updated }
        choiceTick += 1
    }

    /// The version on screen taken off its song; the stand moves to the
    /// version the 콘티 now takes.
    private func remove(_ version: ScoreStandItem) async {
        guard let removeVersion else { return }
        if let failure = await removeVersion(version) {
            model.note = failure
            return
        }
        var rest = versions[version.song] ?? []
        rest.removeAll { $0.id == version.id }
        versions[version.song] = rest
        if let contiScope, ContiChoice.chosen(scope: contiScope, song: version.song) == version.id {
            ContiChoice.choose(nil, scope: contiScope, song: version.song)
        }
        choiceTick += 1
        guard let at = items.firstIndex(where: { $0.id == version.id }) else { return }
        let next = contiScope.flatMap { ContiChoice.pick(rest, scope: $0, song: version.song, isProposal: isProposal) } ?? rest.first
        if let next {
            items[at] = next
            await model.load(next)
        } else {
            items.remove(at: at)
            if items.isEmpty { dismiss(); return }
            index = min(index, items.count - 1)
        }
    }

    /// The set as the 콘티 takes it: the 순서's songs only — those with a
    /// corner line — each in its chosen version, not whichever was last
    /// looked at. Charts of songs taken out of the 순서, and an old 콘티's
    /// leftover pages, went into new 콘티s too.
    private var contiItems: [ScoreStandItem] {
        if let fixedItems { return fixedItems }
        let charts = items.filter { !$0.isBlank }
        let songs = setCaptions.isEmpty ? charts : charts.filter { setCaptions[$0.song] != nil }
        guard let contiScope else { return songs }
        return songs.map { item in
            versions[item.song].flatMap { ContiChoice.pick($0, scope: contiScope, song: item.song, isProposal: isProposal) } ?? item
        }
    }

    /// 「올린 v2 · 준비 중 보기」: which 콘티 this is, and the other one.
    private func setModeChip(_ mode: SetMode) -> some View {
        Button(action: mode.switchTo) {
            HStack(spacing: 4) {
                Text(mode.label).fontWeight(.semibold)
                Text("· \(mode.other) 보기").foregroundStyle(.white.opacity(0.65))
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .fixedSize()
    }

    private func header(_ item: ScoreStandItem) -> some View {
        let state = model.states[item.id]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                // The song, not the video's title it was entered under.
                Text(item.song.isEmpty ? item.attachment.name : PlanSongTitle.split(item.song).title)
                    .font(.system(size: 24, weight: .bold))
                    .lineLimit(1)
                    .layoutPriority(1)
                if items.count > 1 {
                    Text("\(index + 1)/\(items.count)")
                        .font(.system(size: 17, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        // Never broken over lines: 「1/」 above 「3」 read as nothing.
                        .fixedSize()
                }
                Spacer(minLength: 0)
                NearbyBadge(inRow: true)
                leadControl(inRow: true)
                // On an iPad in the title row; a phone's is full, so it
                // goes on the line under it.
                if sizeClass == .regular { DarkPagesButton() }
                // The file itself, in Drive: to check what was uploaded.
                // A title page has none.
                if !item.attachment.fileId.hasPrefix("local-") && !item.isBlank {
                    Button { openFile(item.attachment.url) } label: {
                        Image(systemName: "link")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 34, height: 30)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .accessibilityLabel("원본 파일 열기")
                }
                // Not while editing: 편집 works on 악보 only. Hidden, not
                // removed, so the line keeps its height and the page its place.
                if chartOn {
                Picker("보기", selection: $chartChosen) {
                    Text("악보").tag(false)
                    Text("코드표").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                // The stand is dark on every device; a segmented control
                // takes its look from the environment, and on iPad it
                // came out light with 「악보」 unreadable.
                .environment(\.colorScheme, .dark)
                .opacity(editing || drawing ? 0 : 1)
                .allowsHitTesting(!editing && !drawing)
                }
            }
            // Both states laid over each other, in the same space: entering
            // 편집 must not move the page — a chord is checked against the
            // page as it was, at the same place. The taller sets the height.
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let setMode { setModeChip(setMode) }
                        NearbyBadge(inRow: false)
                        leadControl(inRow: false)
                        if sizeClass != .regular {
                            Spacer(minLength: 0)
                            DarkPagesButton()
                        }
                    }
                    // Shown from the start, before the page has loaded: which
                    // version to look at is the first choice, not the last.
                    versionChips(item)
                    // Borrowed from an earlier service: said, so nobody takes it
                    // for a chart put up this week.
                    if let day = item.earlierDay {
                        Label("지난 \(day.formatted(.dateTime.month(.defaultDigits).day())) 예배에서 쓴 악보 — 이번 예배에는 아직 올린 악보가 없습니다",
                              systemImage: "clock.arrow.circlepath")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(2)
                    }
                    if let state, state.isReady {
                        // What was read off the page, against what is sung.
                        if showsChart, let systems = model.charts[item.id], !systems.isEmpty {
                            Button { checkingLyrics = item } label: {
                                Label("가사 확인", systemImage: "text.badge.checkmark")
                                    .font(.footnote.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                        // The line of chord count and key was taken down
                        // (user, 2026-10-31: not needed). Its two lines stay,
                        // empty, on a phone: there the header pushes the page,
                        // and 편집's and 그리기's hints take this height — without
                        // it, opening 편집 moved the page down. An iPad's bars
                        // float over the page and need no stand-in.
                        if sizeClass != .regular {
                            Text(" ")
                                .font(.footnote)
                                .lineLimit(2, reservesSpace: true)
                                .hidden()
                                .accessibilityHidden(true)
                        }
                    }
                }
                .opacity(editing || drawing ? 0 : 1)
                .allowsHitTesting(!editing && !drawing)
                .accessibilityHidden(editing || drawing)

                // Up here, not in the bar below: the pen tools cover the
                // bar while drawing — on a phone all of it.
                if drawing {
                    // Two lines, as 편집's: entering 그리기 must not move the
                    // page. Beside the hint on an iPad, whose header is a line
                    // shorter; under it on a phone.
                    let hint = Text("펜이나 손가락으로 그리세요. 근처 팀원에게 그린 그대로 보입니다. 페이지는 두 손가락으로 넘깁니다.")
                        .font(.footnote)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(2, reservesSpace: true)
                    let done = Button { drawing = false } label: {
                        Label("그리기 끝내기", systemImage: "checkmark")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .overlay(Capsule().stroke(Color.accentColor, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 12) { done; hint }
                    } else {
                        VStack(alignment: .leading, spacing: 4) { hint; done }
                    }
                }

                if editing {
                    VStack(alignment: .leading, spacing: 4) {
                        // Both lines laid over each other, two lines kept:
                        // 원본 on and off must not move the page either.
                        let printed = state?.showsOriginal == true
                        let lyrics = lyricsFor == item.id
                        // Which of the two 편집 is on, first and in white: a
                        // tap means a chord in one and a syllable in the
                        // other, and the page alone did not say which.
                        ZStack(alignment: .topLeading) {
                            (Self.editMode("music.note", "코드 편집")
                             + Text("코드를 끌어서 옮기고, 눌러서 고치거나 지우세요. 빠진 코드는 그 자리를 누르면 읽어 봅니다 — 「+ 코드」로 넣어도 됩니다. 가사는 「가사」로 고칩니다. 지운 코드는 점선 상자를 누르면 되살아납니다. 「원본」으로 인쇄된 악보와 비교하세요. 페이지는 두 손가락으로 넘깁니다."))
                                .foregroundStyle(Color.accentColor)
                                .opacity(printed || lyrics ? 0 : 1)
                            (Self.editMode("character.cursor.ibeam", "가사 편집")
                             + Text("틀린 음절을 누르면 고쳐서 팀원에게 보냅니다. 색 칸이 읽은 가사, 하늘색은 고친 곳 — 「A」로 크기를 바꾸고, 「가사」를 다시 누르면 코드 편집으로 돌아갑니다."))
                                .foregroundStyle(Color.accentColor)
                                .opacity(lyrics && !printed ? 1 : 0)
                            Text("원본을 보는 중 — 편집은 멈춥니다. 「원본」을 다시 누르면 이어서 편집합니다.")
                                .foregroundStyle(.orange)
                                .opacity(printed ? 1 : 0)
                        }
                        .font(.footnote)
                        .lineLimit(2, reservesSpace: true)
                        HStack(spacing: 8) {
                            rereadButton(item)
                        }
                        .opacity(printed ? 0.3 : 1)
                        .disabled(printed)
                    }
                }
            }
            if let status = model.shareStatus[item.id] {
                Label(status, systemImage: status.contains("이 기기에만") || status.contains("못했")
                      ? "exclamationmark.icloud" : "person.2")
                    .font(.caption)
                    .foregroundStyle(status.contains("이 기기에만") || status.contains("못했")
                                     ? Color.orange : Color.accentColor)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 60)     // clear of the close button
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Pages

    /// A page's drawing: everyone else's, and this member's own.
    private func inkFor(_ item: ScoreStandItem, page: Int) -> PageInk {
        ScoreStandModel.pageInk(model.inkLayers(item), page: page)
    }

    @ViewBuilder
    private func pages(_ item: ScoreStandItem) -> some View {
        let state = model.states[item.id]
        // The song in front: the pager keeps its neighbours laid out while
        // editing too, and an edit, a stroke or a popover is the front's.
        let front = item.id == self.item?.id
        let editing = self.editing && front
        let drawing = self.drawing && front
        if let state, state.isReady {
            // On an iPad each page is the screen: the whole page in view,
            // centred, the scroll stopping page by page — a page taller than
            // the screen had its last staff below the fold mid-song. A phone
            // keeps pages the width of the screen, to read them large.
            let fits = sizeClass == .regular
            GeometryReader { container in
            let screen = container.size
            ScrollView(zoom > 1 ? [.vertical, .horizontal] : .vertical) {
                VStack(spacing: fits ? 0 : 12) {
                    // The 헌금송's prayer and call, read before the song. On
                    // a phone, above its first page. On an iPad, on the first
                    // screen with that page, the page fitted under it — a
                    // screen of its own hid the chart a swipe away, and atop
                    // the page it sat under the bars that float there.
                    let notice = editing ? nil : notices[item.song]
                    if let notice, !fits {
                        noticeCard(notice, song: item.song)
                    }
                    ForEach(Array(state.pages.enumerated()), id: \.offset) { pageIndex, page in
                        VStack(spacing: 10) {
                        if fits, pageIndex == 0, let notice {
                            noticeCard(notice, song: item.song)
                                // Clear of the header bar, in every mode alike:
                                // the page does not move when the bars go.
                                .padding(.top, 84)
                                .padding(.horizontal, 8)
                        }
                        Built { ScorePageView(
                            page: page,
                            shift: state.showsOriginal ? 0 : state.shift,
                            useFlats: state.useFlats,
                            scale: model.chordScale(item),
                            // 원본 while editing is a check: the page as
                            // printed, nothing drawn or editable on it.
                            original: state.showsOriginal,
                            editing: editing && !drawing,
                            removed: editing ? model.removedChords(item, page: pageIndex) : [],
                            onMove: { id, offset in model.move(item, page: pageIndex, chord: id, to: offset) },
                            onTapChord: { id in correct(page: pageIndex, chord: id) },
                            onRestore: { id in model.restore(item, page: pageIndex, chord: id) },
                            onTapPage: { point in probe(item, page: pageIndex, at: point) },
                            bare: fullPage && !editing,
                            popoverAt: sizeClass == .regular && front && entry?.page == pageIndex ? entry?.point : nil,
                            popover: { entry.map { AnyView(chordEntryView($0)) } ?? AnyView(EmptyView()) },
                            onPopoverDismiss: { entry = nil },
                            ink: inkFor(item, page: pageIndex),
                            drawing: drawing,
                            onInk: { data in model.setMyInk(item, page: pageIndex, drawing: data) },
                            // Empty, not nil, while they are read: a tap then is
                            // meant for a syllable, not to look for a chord.
                            lyrics: editing && !drawing && lyricsFor == item.id ? model.shownLyrics(item, page: pageIndex) ?? [] : nil,
                            correctedLyrics: lyricsFor == item.id ? model.correctedLyrics(item, page: pageIndex) : [],
                            lyricFixes: model.pageLyricFixes(item, page: pageIndex),
                            lyricScale: model.lyricScale,
                            onTapLyric: { spot in
                                entry = nil
                                lyricEntry = LyricEntry(page: pageIndex, line: spot.line, word: spot.word)
                            }) }
                        }
                        .modifier(ScreenPage(on: fits, zoom: zoom, screen: screen))
                        // A phone's page is the screen's width, times the zoom.
                        .frame(width: fits ? nil : max(0, screen.width - 24) * zoom)
                        .id(pageIndex)
                    }
                }
                // Which page is at the top: what a leader says, and where a
                // follower is turned to.
                .scrollTargetLayout()
                .padding(.horizontal, fits ? 0 : 12)
                .padding(.bottom, fits ? 0 : 12)
                // While editing, one finger moves a chord and two scroll
                // the page. Scrolling used to be off altogether, and a
                // chart taller than the screen could not be edited below
                // the fold; with one-finger scrolling, a drag that missed a
                // chord by a little moved the page instead.
                // In 연주 모드 too: one finger swipes (swiped), two scroll —
                // a phone held sideways has pages taller than the screen.
                .background(ScrollTouches(minimum: editing || drawing || swipeTurns ? 2 : 1, handle: pagesScroll))
                // The pinch, live: the pages scaled as a picture about the
                // fingers until it ends.
                .scaleEffect(pagePinch?.scale ?? 1, anchor: pagePinch?.anchor ?? .center)
                .simultaneousGesture(
                    MagnifyGesture(minimumScaleDelta: 0.02)
                        .onChanged { value in
                            lastPinch = Date()
                            // At 1×, a pinch inward shrinks the page with the
                            // fingers — the stand closing, as a photo does.
                            if closesByPinch {
                                pagePinch = (max(value.magnification, 0.5), value.startAnchor)
                                return
                            }
                            let target = min(max(zoom * value.magnification, 1), Self.maxZoom)
                            pagePinch = (target / zoom, value.startAnchor)
                        }
                        .onEnded { value in
                            if closesByPinch, value.magnification < Self.closePinch {
                                pagePinch = nil
                                dismiss()
                                return
                            }
                            let target = min(max(zoom * value.magnification, 1), Self.maxZoom)
                            withAnimation(.easeOut(duration: 0.15)) { pagePinch = nil }
                            setZoom(target, keeping: value.startLocation)
                        }
                )
            }
            // A phone's bars lie over the page; their room is kept in every
            // mode, so the page stays put when they go.
            .contentMargins(.top, fits ? 0 : phoneBars.top)
            .contentMargins(.bottom, fits ? 0 : phoneBars.bottom)
            .scrollPosition(id: pagePosition(item), anchor: .top)
            // Page by page on an iPad, where a page is the screen; zoomed,
            // a page is bigger than the screen and the scroll runs free.
            .scrollTargetBehavior(PageTargets(aligned: fits ? .always : .never, free: zoom > 1))
            }
            // Reading the chords takes seconds a page: said over the page,
            // where the eye is, not in a line at the top.
            .overlay {
                let lyricProgress = model.lyricProgress[item.id]
                if state.isReading || probing || lyricProgress != nil {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        if let lyricProgress, !state.isReading, !probing {
                            Text(lyricProgress.of > 1 ? "가사를 읽는 중… \(lyricProgress.done + 1)/\(lyricProgress.of)쪽" : "가사를 읽는 중…")
                                .font(.callout.weight(.semibold))
                        } else {
                            Text("코드를 읽는 중…").font(.callout.weight(.semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: state.isReading || probing || model.lyricProgress[item.id] != nil)
            // 가사 외 흐리게 shades everything printed but the words: the
            // chords are read, so they are drawn clean over the page — not
            // in 연주 모드, where nothing is read unasked.
            .task(id: "\(item.id)-\(darkPages && darkShading && !fullPage)") {
                guard darkPages, darkShading, !fullPage else { return }
                await model.readForDarkPage(item)
            }
        } else if let failure = state?.failure {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                Text(failure)
                    .multilineTextAlignment(.center)
                    .font(.callout)
            }
            .foregroundStyle(.white.opacity(0.8))
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                Text("악보를 여는 중…")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Songs side by side

    /// Swipe left or right for the next or previous song.
    ///
    /// A real pager, not a drag gesture on the page: the drag sat inside
    /// the page's own vertical scroll, which took the touch first, so the
    /// swipe worked only now and then. Each song is a page of its own; the
    /// next is read while the current one is on the stand, so turning to it
    /// is immediate. While editing or drawing the pager holds still — a
    /// sideways drag there moves a chord — but stays the pager: swapped for
    /// the song alone, the page was a new scroll view, back at the top of
    /// its page and its zoomed spot lost, every time 편집 or 그리기 came
    /// or went (audit, 2026-11-15; the 악보 never moves on a mode change).
    @ViewBuilder
    private var songPager: some View {
        if items.count < 2, let item {
            songContent(item)
        } else {
            // One song a swipe, however fast the flick. A paged TabView let a
            // flick carry on past the next song — two songs on, or stopped
            // between two on an iPad. Each song is exactly the pager's size,
            // measured, and the scroll snaps a page at a time.
            //
            // Which song is up is read from where the scroll has come to
            // rest — exactly on a song — not bound to it: written while the
            // snap was still moving, it pulled the snap short, and a phone's
            // swipe stopped with part of the song before still showing.
            ScrollViewReader { proxy in
                GeometryReader { pager in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.offset) { position, song in
                                songContent(song)
                                    // The pager's own scroll is off in 연주 모드;
                                    // scrollDisabled reaches every scroll view
                                    // inside it too — the page's two-finger
                                    // scroll and the 코드표's — so they are
                                    // put back, as on a stand of one song.
                                    .scrollDisabled(false)
                                    .frame(width: pager.size.width, height: pager.size.height)
                                    .task { await model.load(song) }
                                    .id(position)
                            }
                        }
                        .scrollTargetLayout()
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("pager")).minX } action: { x in
                            let width = pager.size.width
                            guard width > 0 else { return }
                            let page = (-x / width).rounded()
                            // At rest on a song, not passing through.
                            guard abs(-x - page * width) < 1 else { return }
                            let song = Int(page)
                            guard pagerPlaced else {
                                if song == index { pagerPlaced = true }
                                return
                            }
                            guard song != index, items.indices.contains(song) else { return }
                            swipedTo = song
                            index = song
                        }
                    }
                    .coordinateSpace(name: "pager")
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.paging)
                    .scrollDisabled(swipeTurns || editing || drawing)
                }
                // Turned by the arrows, a key, or the session leader: the
                // scroll is brought there.
                .onChange(of: index) { _, song in
                    guard song != swipedTo else { swipedTo = nil; return }
                    swipedTo = nil
                    if pagerJumps {
                        pagerJumps = false
                        proxy.scrollTo(song, anchor: .leading)
                    } else {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(song, anchor: .leading) }
                    }
                }
                // Gone in 편집 and 그리기: when it is made again, its first
                // word on where it rests comes before it is put back.
                .onDisappear { pagerPlaced = false }
                .onAppear {
                    pagerPlaced = false
                    proxy.scrollTo(index, anchor: .leading)
                    // Should the scroll not report coming to rest there, a
                    // swipe still turns once it has had time to.
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        pagerPlaced = true
                    }
                }
            }
            .task(id: "\(index)|\(showsChart)") {
                // The next song read ahead, so the swipe lands on it ready —
                // its 코드표 too, when that is what is showing. Once the swipe
                // has settled: loading it changes the stand, and a change
                // while the pager was still sliding left it stopped between
                // two songs.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, items.indices.contains(index + 1) else { return }
                // Taken once: a swipe on to the last song while it was being
                // made ready left `index + 1` past the end, and the stand
                // crashed.
                let next = items[index + 1]
                #if DEBUG
                HitchLog.mark("read ahead \(next.song)")
                #endif
                await model.prefetch(next)
                guard !Task.isCancelled else { return }
                if showsChartFor(next) { await model.loadChart(next) }
            }
        }
    }

    /// In 연주 모드 a chart nobody has read yet shows as printed: the 코드표
    /// would mean reading it there and then, seconds mid-song.
    private func showsChartFor(_ song: ScoreStandItem) -> Bool {
        showsChart && !editing && !(fullPage && model.states[song.id]?.isRead != true)
    }

    @ViewBuilder
    private func songContent(_ song: ScoreStandItem) -> some View {
        if song.isBlank {
            blankPage(song)
        } else if showsChartFor(song) {
            chart(song)
                .padding(.top, sizeClass == .regular ? 0 : phoneBars.top)
                .padding(.bottom, sizeClass == .regular ? 0 : phoneBars.bottom)
                .task(id: chartKey(song)) {
                    guard showsChart else { return }
                    await model.ensureRead(song)
                    await model.loadChart(song)
                }
        } else {
            pages(song)
        }
    }

    /// A song with no chart yet: its title, and its key, on an empty page —
    /// and its notice (the 헌금송's prayer, the 진행), which the band needs
    /// whether there is a chart or not.
    private func blankPage(_ song: ScoreStandItem) -> some View {
        VStack(spacing: 14) {
            Text(PlanSongTitle.split(song.song).title)
                .font(.system(size: 34, weight: .bold))
                .multilineTextAlignment(.center)
            if let key = song.teamKey, !key.isEmpty {
                Text(key)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            Text("아직 악보가 없습니다")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.5))
            if let notice = notices[song.song] {
                noticeCard(notice, song: song.song)
                    .frame(maxWidth: 560)
                    .padding(.top, 12)
            }
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: - 코드표

    /// Reloads when the song changes, when 코드표 is chosen, and after a hand
    /// edit has thrown the old reading away.
    private func chartKey(_ item: ScoreStandItem) -> String {
        "\(item.id)|\(showsChart)|\(model.states[item.id]?.isReady == true)|\(model.charts[item.id] == nil)"
    }

    @ViewBuilder
    private func chart(_ item: ScoreStandItem) -> some View {
        if let systems = model.charts[item.id], let state = model.states[item.id] {
            if systems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.note.list").font(.largeTitle)
                    Text("오선을 찾지 못해 코드표를 만들 수 없습니다. 오선 없이 코드와 가사만 있는 악보는 「악보」로 보세요.")
                        .multilineTextAlignment(.center)
                        .font(.callout)
                }
                .foregroundStyle(.white.opacity(0.8))
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let originals = Dictionary(state.pages.flatMap(\.chords).map { ($0.id, $0.original) },
                                           uniquingKeysWith: { first, _ in first })
                let shift = state.showsOriginal ? 0 : state.shift
                let name: (UUID) -> String? = { id in
                    originals[id].map { ScoreTransposer.symbol($0, by: shift, useFlats: state.useFlats) ?? $0 }
                }
                ScoreChartView(song: model.chordPro(item, systems: systems, state: state),
                               scale: min(ScoreStandModel.chartScaleRange.upperBound,
                                          max(ScoreStandModel.chartScaleRange.lowerBound, model.chartScale(item) * pinch)),
                               spacing: chartSpacing,
                               coveredTop: sizeClass == .regular ? padBars.top : 0,
                               coveredBottom: sizeClass == .regular ? padBars.bottom : 0,
                               onEditLine: { index in
                                   editingLyrics = LyricLine(item: item, index: index, chord: name)
                               })
                // Two fingers size the 코드표 as they move, and the size is
                // kept when they lift — the A buttons step it, a pinch lands
                // anywhere between.
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($pinch) { value, pinch, _ in pinch = value.magnification }
                        .onEnded { value in model.setChartScale(item, model.chartScale(item) * value.magnification) }
                )
            }
        } else if let failure = model.states[item.id]?.failure {
            Text(failure)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                Text("마디와 가사를 읽는 중…")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Controls

    /// 원본 and the key on the left; the tools on the right, ending in one
    /// slot that holds 공유 and the song arrows, or — in 편집 — + 코드 and
    /// 되돌리기. The slot keeps its width either way, so 편집 and 완료 are one
    /// button in one place, and the pencil beside it. One line on an iPad
    /// in both modes; two on a phone.
    ///
    /// The first layout was one scrolling row: on a phone it ran off the
    /// edge, and the key itself was never shown — only "+1" and a lone ♭
    /// or ♯, which read as a broken key name. The key the chart is in now
    /// is the biggest thing in the row.
    private func controls(_ item: ScoreStandItem) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                originalButton(item).hiddenOnTitlePage(item)
                keyGroup(item).hiddenOnTitlePage(item)
                Spacer(minLength: 12)
                lyricsPill(item).hiddenOnTitlePage(item)
                Built { toolGroup(item) }.hiddenOnTitlePage(item)
                Built { endSlot(item) }
            }
            .padding(.horizontal, 16)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    originalButton(item).hiddenOnTitlePage(item)
                    keyGroup(item).hiddenOnTitlePage(item)
                    Spacer(minLength: 0)
                    // A phone's row of tools is full in 편집: here, at the
                    // end of the row above them.
                    lyricsPill(item).hiddenOnTitlePage(item)
                }
                .padding(.horizontal, 16)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Built { toolGroup(item) }.hiddenOnTitlePage(item)
                        Built { endSlot(item) }
                    }
                    .padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Built { toolGroup(item) }.hiddenOnTitlePage(item)
                            Built { endSlot(item) }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06))
    }

    /// The end of the bar: 공유 and the song arrows; in 편집, + 코드 and
    /// 되돌리기 in their place. Both laid out, one shown, so the slot is the
    /// same width in both modes and nothing before it moves.
    private func endSlot(_ item: ScoreStandItem) -> some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 8) {
                shareButton(item)
                songNav()
            }
            .opacity(editing ? 0 : 1)
            .allowsHitTesting(!editing)
            .accessibilityHidden(editing)
            HStack(spacing: 8) {
                editGroup(item)
                    // Paused while the page is shown as printed.
                    .disabled(model.states[item.id]?.showsOriginal == true)
            }
            .opacity(editing ? 1 : 0)
            .allowsHitTesting(editing)
            .accessibilityHidden(!editing)
        }
    }

    @ViewBuilder
    private func keyGroup(_ item: ScoreStandItem) -> some View {
        let state = model.states[item.id]
        // Unread counts as ready: the first press reads the chords.
        let ready = state?.isReady == true && state?.isReading != true
            && (state?.isRead == false || (state?.chordCount ?? 0) > 0)
        Button { Task { await model.stepAsking(item, -1) } } label: { pill(Text("−")) }
            .disabled(!ready)
            .accessibilityLabel("반음 내리기")

        // The key, large, with the step from the printed key under it. Off
        // the team's key it is also the way back: tapped, the chart returns
        // to the key the 순서 gives it. Not a button of its own — 「팀 키」
        // appeared beside ♯/♭ only once the key was stepped, and the row,
        // one button wider, fell to two lines over the page.
        let offTeamKey = state?.defaultShift != nil && state?.shift != state?.defaultShift
        Button { model.resetToTeamKey(item) } label: {
            VStack(spacing: 0) {
                Text(state.flatMap(ScoreStandModel.keyName) ?? "–")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                HStack(spacing: 3) {
                    Text(shiftLabel(state))
                    if offTeamKey { Image(systemName: "arrow.uturn.backward") }
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(offTeamKey ? Color.accentColor : .white.opacity(0.6))
            }
            .frame(minWidth: 58, minHeight: 40)
            .background(offTeamKey ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        // Not .disabled: on the team's key the key is shown, not greyed.
        .allowsHitTesting(offTeamKey)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("지금 키 \(state.flatMap(ScoreStandModel.keyName) ?? "모름"), \(shiftLabel(state))")
        .accessibilityHint(offTeamKey ? "누르면 팀 키로 돌아갑니다" : "")

        Button { Task { await model.stepAsking(item, 1) } } label: { pill(Text("+")) }
            .disabled(!ready)
            .accessibilityLabel("반음 올리기")

        Button { Task { await model.ensureRead(item); model.toggleFlats(item) } } label: {
            pill(Text("♯/♭").font(.system(size: 15, weight: .semibold)),
                 active: state?.flatsOverride != nil, wide: true)
        }
        .disabled(!ready)
        .accessibilityLabel(state?.useFlats == true ? "샵으로 표기" : "플랫으로 표기")
    }

    private func originalButton(_ item: ScoreStandItem) -> some View {
        let state = model.states[item.id]
        // Nothing is drawn over an unread page: it IS the original.
        let ready = state?.isReady == true && state?.isRead == true && (state?.chordCount ?? 0) > 0
        return Button { model.toggleOriginal(item) } label: {
            pill(Text("원본"), active: state?.showsOriginal == true, wide: true)
        }
        .disabled(!ready)
    }

    /// What editing adds, at the end of the bar after 완료 and the pencil,
    /// in the place 공유 and the arrows leave.
    @ViewBuilder
    private func editGroup(_ item: ScoreStandItem) -> some View {
        let state = model.states[item.id]
        // Added near the top of the page, then dragged into place.
        Button {
            if (state?.pages.count ?? 0) > 1 { choosingPage = true }
            else { entry = ChordEntry(page: 0, chord: nil, point: Self.addPoint, text: "") }
        } label: {
            pill(Text("+ 코드").font(.system(size: 14, weight: .semibold)), wide: true)
        }
        .accessibilityLabel("빠진 코드 넣기")
        Button { model.undo(item) } label: {
            pill(Image(systemName: "arrow.uturn.backward").font(.system(size: 16, weight: .semibold)))
        }
        .disabled(!model.canUndo(item))
        .accessibilityLabel("되돌리기")
    }

    /// 다시 읽기, beside the editing hint: always offered while editing,
    /// not only after a hand edit — the reader improves, and a chart read by
    /// an older one can be read again — but rarely, so not in the row of
    /// buttons, which it pushed onto a second line on iPad, over the
    /// bottom staff. A chart corrected by hand asks first.
    private func rereadButton(_ item: ScoreStandItem) -> some View {
        Button {
            if model.states[item.id]?.isEdited == true { confirmingReread = true }
            else { Task { await model.resetEdits(item) } }
        } label: {
            // A button that looks like one: as a grey line of text it went
            // unseen, and 「how do I read it again?」 had no visible answer.
            Label("코드 다시 읽기", systemImage: "arrow.clockwise")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .overlay(Capsule().stroke(Color.accentColor, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .accessibilityLabel("코드를 처음부터 다시 인식")
    }

    @ViewBuilder
    private func toolGroup(_ item: ScoreStandItem) -> some View {
        let state = model.states[item.id]
        let ready = state?.isReady == true && (state?.chordCount ?? 0) > 0
        // Size, for what is on screen: the chords on this chart — each chart
        // its own, as each is printed at its own size; applies to the export
        // too — or the 코드표, each song its own too. Remembered on this device.
        // 가사 고치기 on: the lyrics drawn over the page, to read them by.
        let lyrics = editing && !showsChart && lyricsFor == item.id
        let range = ScoreStandModel.lyricScaleRange
        let smaller = lyrics ? model.lyricScale <= range.lowerBound + 0.01
            : showsChart ? model.chartScale(item) <= 0.61 : model.chordScale(item) <= 0.71
        let larger = lyrics ? model.lyricScale >= range.upperBound - 0.01
            : showsChart ? model.chartScale(item) >= 2.39 : model.chordScale(item) >= 2.49
        let what = lyrics ? "가사" : showsChart ? "코드표" : "코드"
        Button {
            if lyrics { model.resizeLyrics(by: -0.1) }
            else if showsChart { model.resizeChart(item, by: -0.05) } else { model.resize(item, by: -0.05) }
        } label: { pill(Text("A").font(.system(size: 13, weight: .bold))) }
            .disabled(!ready || smaller)
            .accessibilityLabel("\(what) 글자 작게")
        Button {
            if lyrics { model.resizeLyrics(by: 0.1) }
            else if showsChart { model.resizeChart(item, by: 0.05) } else { model.resize(item, by: 0.05) }
        } label: { pill(Text("A").font(.system(size: 21, weight: .bold))) }
            .disabled(!ready || larger)
            .accessibilityLabel("\(what) 글자 크게")

        // On the 코드표, where 편집 does nothing, its place is the spacing:
        // the lyrics' room, apart from their size.
        if showsChart {
            Menu {
                Picker("간격", selection: $chartSpacing) {
                    ForEach(Self.spacings, id: \.value) { option in
                        Text(option.title).tag(option.value)
                    }
                }
            } label: {
                pill(Text("간격").font(.system(size: 15, weight: .semibold)), wide: true)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("가사 간격")
        } else {
            Button {
                if editing { editing = false } else { drawing = false; Task { await model.ensureRead(item); editing = true } }
            } label: {
                pill(Text(editing ? "완료" : "편집"), active: editing, wide: true)
            }
            .disabled(!(state?.isReady ?? false))
            .accessibilityLabel(editing ? "편집 끝내기" : "코드 위치·글자 편집")
            // 그리기: Pencil or finger on the page — this member's own marks,
            // seen by the team. From 편집 it goes straight to 그리기: it was
            // greyed out there, and read as broken.
            Button {
                if drawing { drawing = false } else { editing = false; drawing = true }
            } label: {
                pill(drawing ? AnyView(Text("완료")) : AnyView(Image(systemName: "pencil.tip.crop.circle")),
                     active: drawing)
            }
            .disabled(!(state?.isReady ?? false))
            .accessibilityLabel(drawing ? "그리기 끝내기" : "그리기")
        }
    }

    /// 저장·공유.
    ///
    /// A view of its own, not built here: the stand's body, its bar and
    /// this menu were built as one value nested many calls deep, and on a
    /// Debug build opened from 작업실 that ran the main thread out of stack.
    /// Its own body is built apart, at the top of the stack.
    private func shareButton(_ item: ScoreStandItem) -> some View {
        let state = model.states[item.id]
        return StandShareMenu(model: model, item: item, isReady: state?.isReady == true,
                              notice: notices[item.song],
                              showsForm: givenNotices.values.contains(where: SongForm.hasForm) ? $showsForm : nil,
                              setLabel: items.count > 1
                                  ? (setFileName.map { "새 콘티 \($0) — 지금 악보·키로" } ?? "콘티 전체 \(items.count)곡 — 한 파일로")
                                  : nil,
                              exportSet: {
                                  await model.exportSet(contiItems, title: setTitle, fileName: setFileName,
                                                        captions: setCaptions, notices: notices, upload: uploadSet)
                              },
                              // 진행 정하기, for a song of the service — the
                              // way in before it has a 진행 band to tap.
                              setForm: songInfo?(item.song, {}) != nil
                                  ? { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { infoSong = StandSong(id: item.song) } }
                                  : nil,
                              hasForm: givenNotices[item.song].map(SongForm.hasForm) ?? false)
    }

    /// Previous and next song, side by side at the right edge.
    @ViewBuilder
    private func songNav() -> some View {
        if items.count > 1 {
            HStack(spacing: 6) {
                Button { go(-1) } label: { pill(Image(systemName: "chevron.left")) }
                    .disabled(index == 0)
                    .accessibilityLabel("이전 곡")
                Button { go(1) } label: { pill(Image(systemName: "chevron.right")) }
                    .disabled(index >= items.count - 1)
                    .accessibilityLabel("다음 곡")
            }
        }
    }

    private func shiftLabel(_ state: ScoreStandModel.State?) -> String {
        guard let shift = state?.shift, shift != 0 else { return "원키" }
        return shift > 0 ? "+\(shift)" : "\(shift)"
    }

    private func pill<V: View>(_ content: V, active: Bool = false, wide: Bool = false) -> some View {
        standPill(content, active: active, wide: wide)
    }

    private func go(_ delta: Int, animated: Bool = true) {
        let target = index + delta
        guard items.indices.contains(target) else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.18)) { index = target }
        } else {
            pagerJumps = true
            index = target
        }
    }
}

// MARK: - Two-finger scrolling

/// How many fingers the enclosing scroll view's pan needs. SwiftUI's
/// ScrollView has no such setting; its UIScrollView does.
private struct ScrollTouches: UIViewRepresentable {
    let minimum: Int
    /// Where the scroll view found is kept, for whoever needs to move it.
    var handle: ScrollHandle?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        // Found after layout: in makeUIView the view is not in the
        // hierarchy yet.
        DispatchQueue.main.async {
            var ancestor = view.superview
            while let current = ancestor, !(current is UIScrollView) { ancestor = current.superview }
            let scroll = ancestor as? UIScrollView
            scroll?.panGestureRecognizer.minimumNumberOfTouches = minimum
            handle?.scrollView = scroll
        }
    }
}

/// The UIKit scroll view behind a SwiftUI ScrollView, once found: SwiftUI
/// has no way to set a scroll's offset in points, and the zoom needs one.
final class ScrollHandle {
    weak var scrollView: UIScrollView?
}

/// Pages aligned to the screen as an iPad shows them, or the scroll left
/// to run free: a page zoomed past the screen cannot be read if every
/// scroll snaps back to its top.
private struct PageTargets: ScrollTargetBehavior {
    let aligned: ViewAlignedScrollTargetBehavior.LimitBehavior
    let free: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard !free else { return }
        ViewAlignedScrollTargetBehavior(limitBehavior: aligned).updateTarget(&target, context: context)
    }
}

// MARK: - One page

/// A page image with each chord covered and rewritten, laid out by
/// ScoreLayout — the same call the PDF export makes — so the preview is
/// the file.
private struct ScorePageView: View {
    let page: ScoreTransposer.Page
    let shift: Int
    let useFlats: Bool?
    let scale: CGFloat
    /// The page as printed: no chord drawn over it — not a transposed one,
    /// and not one corrected, moved or added by hand. 원본 used to mean
    /// "not transposed", and a chord added by hand still showed there.
    let original: Bool
    let editing: Bool
    /// Chords taken off by hand, shown faint while editing to put back.
    var removed: [ScoreChord] = []
    let onMove: (UUID, CGSize) -> Void
    let onTapChord: (UUID) -> Void
    var onRestore: (UUID) -> Void = { _ in }
    /// A tap on the page, off any chord, while editing — normalised.
    var onTapPage: (CGPoint) -> Void = { _ in }
    /// 연주 모드: the page alone, to play from — the chords without their
    /// outline, which is there to check a reading, not to play from.
    var bare = false
    /// On iPad, 코드 추가 / 고치기 as a popover pointing at this spot.
    var popoverAt: CGPoint? = nil
    var popover: () -> AnyView = { AnyView(EmptyView()) }
    var onPopoverDismiss: () -> Void = {}
    /// The page's drawing (ScoreInk), and whether this member is drawing.
    var ink = PageInk()
    var drawing = false
    var onInk: (RichPage) -> Void = { _ in }
    /// 가사 고치기: the lyrics as read — corrections over them — each
    /// syllable drawn over its print, in colour; what was not read stays
    /// black. Nil when not asked for, which is nearly always.
    var lyrics: [ScoreLyrics.Line]? = nil
    /// Syllables corrected by hand, in another colour.
    var correctedLyrics: Set<LyricSpot> = []
    /// The page's corrections, drawn over their print when the lyrics are
    /// not shown — in every mode, 연주 too: what the team plays from is
    /// the corrected page. Nothing to read: each fix has its box.
    var lyricFixes: [LyricFix] = []
    /// How large 가사 고치기 draws the reading, 1 being its print.
    var lyricScale: CGFloat = 1
    /// A syllable tapped, or the one nearest the finger.
    var onTapLyric: (LyricSpot) -> Void = { _ in }

    /// The chord being dragged and how far, in view points.
    @State private var dragging: (id: UUID, by: CGSize)?

    @Kept(DarkPages.key) private var darkPages = false
    @Kept(DarkPages.chordTintKey) private var chordTint = DarkTint.white.rawValue

    private var dark: Bool { darkPages && !original }

    var body: some View {
        // 악보 어둡게 보기 (베타): the page made dark once (DarkPages), and
        // what is laid on it drawn dark too.
        DarkPageImage(image: page.image, dark: dark)
            .overlay {
                if !original {
                GeometryReader { geo in
                    let size = geo.size
                    let labels = ScoreLayout.labels(
                        chords: page.chords, chordHeight: page.chordHeight, shift: shift,
                        useFlats: useFlats, scale: scale, alwaysDraw: editing, in: size)
                    ZStack(alignment: .topLeading) {
                        // The popover's anchor: the chord's spot on the page.
                        Color.clear
                            .frame(width: 1, height: 1)
                            .popover(isPresented: Binding(get: { popoverAt != nil },
                                                          set: { if !$0 { onPopoverDismiss() } }),
                                     attachmentAnchor: .rect(.rect(CGRect(
                                        x: (popoverAt?.x ?? 0) * size.width - 14, y: (popoverAt?.y ?? 0) * size.height - 10,
                                        width: 28, height: 20))),
                                     // Below a chord in the top half of the
                                     // page, above one lower down: up there,
                                     // a popover above it ran off the screen.
                                     arrowEdge: (popoverAt?.y ?? 1) < 0.5 ? .top : .bottom) {
                                popover()
                                    // Its own colours: the stand's white
                                    // reached it, white words on a light
                                    // popover, and a grey 지우기 not red.
                                    .foregroundStyle(Color.primary)
                                    .frame(width: 340, height: 600)
                                    .presentationCompactAdaptation(.popover)
                            }
                        // Under everything: the page itself, pressed where a
                        // chord was missed.
                        // With the lyrics shown, the syllable nearest the
                        // finger: verses printed close are a few points
                        // apart on a phone, too close for a target each.
                        if editing {
                            Color.clear
                                .contentShape(Rectangle())
                                .frame(width: size.width, height: size.height)
                                .onTapGesture(coordinateSpace: .local) { location in
                                    let point = CGPoint(x: location.x / size.width, y: location.y / size.height)
                                    if let lyrics {
                                        if let spot = Self.syllable(near: point, in: lyrics, aspect: size.height / size.width) {
                                            onTapLyric(spot)
                                        }
                                    } else {
                                        onTapPage(point)
                                    }
                                }
                        }
                        ForEach(ghosts(in: size)) { chord in
                            ghostView(chord, size: size)
                        }
                        ForEach(labels.compactMap(\.cover).indices, id: \.self) { i in
                            let cover = labels.compactMap(\.cover)[i]
                            Rectangle().fill(dark ? Color.black : Color.white)
                                .frame(width: cover.width, height: cover.height)
                                .position(x: cover.midX, y: cover.midY)
                        }
                        ForEach(labels) { label in
                            chordView(label, size: size)
                        }
                        if lyrics == nil {
                            // A syllable cleared by hand — a mark read as
                            // one — is left as printed.
                            ForEach(Array(lyricFixes.filter { !$0.to.isEmpty }.enumerated()), id: \.offset) { _, fix in
                                if let box = fix.ink ?? fix.box {
                                    syllableView(ScoreChart.Word(text: fix.to, box: box), corrected: true,
                                                 plain: bare, size: size)
                                }
                            }
                        }
                        if let lyrics {
                            ForEach(Array(lyrics.enumerated()), id: \.offset) { index, line in
                                ForEach(Array(line.words.enumerated()), id: \.offset) { w, word in
                                    syllableView(ScoreChart.Word(text: word.text, box: line.ink(w), held: word.held),
                                                 corrected: correctedLyrics.contains(LyricSpot(line: index, word: w)),
                                                 scale: lyricScale, size: size)
                                }
                                lyricLabel(line, index: index, size: size)
                            }
                        }
                    }
                }
                }
            }
            // The marks drawn by hand, over everything: the team's, then this
            // member's own — on their canvas, to draw on while 그리기 is on.
            .overlay {
                if !original {
                    ZStack {
                        ForEach(Array(ink.othersRich.enumerated()), id: \.offset) { _, rich in
                            InkRichView(page: rich, dark: dark)
                        }
                        if drawing || ink.mineDrawing != nil {
                            InkCanvas(drawing: ink.mineDrawing,
                                      active: drawing, dark: dark, onChange: onInk)
                        }
                    }
                }
            }
            .background(dark ? Color.black : Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    /// A syllable as read, over its print: the print covered, the
    /// reading in its place at its height, on a box of colour — a misread
    /// shows as the wrong syllable among the right ones, and one not read
    /// as print with no box. A box, not a colour of text: on the dark page
    /// the lyrics may already be coloured (색 강조), in any colour there
    /// is. A syllable cleared by hand shows as a dot, to be filled again.
    /// `plain`, in 연주 모드: the correction as if printed, no box.
    /// `scale`: larger or smaller than the print, about its middle.
    private func syllableView(_ word: ScoreChart.Word, corrected: Bool, plain: Bool = false, scale: CGFloat = 1,
                              size: CGSize) -> some View {
        let rect = CGRect(x: word.box.minX * size.width, y: word.box.minY * size.height,
                          width: word.box.width * size.width, height: word.box.height * size.height)
        return Text(word.text.isEmpty ? "·" : word.text)
            // The box is the syllable's ink, a little short of its type.
            .font(.system(size: max(6, rect.height * 1.15 * scale), weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(dark ? Color.white : Color.black)
            .frame(width: max(rect.width, rect.height) * scale + 4, height: rect.height * scale + 4)
            .background {
                ZStack {
                    dark ? Color.black : Color.white
                    if !plain {
                        RoundedRectangle(cornerRadius: 3).fill((corrected ? Color.cyan : Color.accentColor).opacity(dark ? 0.45 : 0.4))
                    }
                }
            }
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The syllable a tap on the page meant: on the line whose print is
    /// nearest it up and down — within a line's height — the syllable
    /// nearest it across.
    static func syllable(near point: CGPoint, in lines: [ScoreLyrics.Line], aspect: CGFloat) -> LyricSpot? {
        let reach = lines.enumerated().compactMap { index, line -> (Int, CGFloat)? in
            let box = line.box
            guard !box.isNull, point.x > box.minX - box.height * aspect, point.x < box.maxX + box.height * aspect else { return nil }
            let off = point.y < box.minY ? box.minY - point.y : point.y > box.maxY ? point.y - box.maxY : 0
            return off < box.height ? (index, off + abs(point.y - box.midY) * 0.01) : nil
        }
        guard let line = reach.min(by: { $0.1 < $1.1 })?.0,
              let word = lines[line].words.indices.min(by: {
                  abs(lines[line].words[$0].box.midX - point.x) < abs(lines[line].words[$1].box.midX - point.x)
              }) else { return nil }
        return LyricSpot(line: line, word: word)
    }

    /// A line for VoiceOver: what was read, and to correct it.
    private func lyricLabel(_ line: ScoreLyrics.Line, index: Int, size: CGSize) -> some View {
        let ink = line.box
        return Color.clear
            .frame(width: ink.width * size.width, height: ink.height * size.height)
            .position(x: ink.midX * size.width, y: ink.midY * size.height)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("가사 \(line.words.map(\.text).joined()) 고치기")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTapLyric(LyricSpot(line: index, word: 0)) }
    }

    /// The chords taken off, less any a chord now on the page covers — one
    /// put back by 「+ 코드」 there needs no ghost beside it.
    private func ghosts(in size: CGSize) -> [ScoreChord] {
        removed.filter { gone in
            !page.chords.contains { chord in
                let overlap = chord.placed.intersection(gone.placed)
                return !overlap.isNull && overlap.width * overlap.height > gone.placed.width * gone.placed.height * 0.4
            }
        }
    }

    /// A chord taken off: a dashed box round where it was, with the
    /// printed chord showing through it — no text of its own, which would
    /// sit over the printed one, in another key once transposed. A tap
    /// puts it back.
    private func ghostView(_ chord: ScoreChord, size: CGSize) -> some View {
        let rect = CGRect(x: chord.placed.minX * size.width, y: chord.placed.minY * size.height,
                          width: chord.placed.width * size.width, height: chord.placed.height * size.height)
            .insetBy(dx: -2, dy: -2)
        return RoundedRectangle(cornerRadius: 3)
            .stroke(Color.gray, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.08)))
            .overlay(alignment: .topTrailing) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: max(9, min(14, rect.height * 0.7))))
                    .foregroundStyle(.white, .gray)
                    .offset(x: 6, y: -6)
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle().inset(by: -max(0, (36 - rect.height) / 2)))
            .position(x: rect.midX, y: rect.midY)
            .onTapGesture { onRestore(chord.id) }
            .accessibilityLabel("지운 코드 \(ScoreTransposer.symbol(chord.original, by: shift, useFlats: useFlats) ?? chord.original) 되살리기")
    }

    private func chordView(_ label: ScoreLayout.Label, size: CGSize) -> some View {
        let moving = dragging?.id == label.id ? dragging!.by : .zero
        return ChordDisplay.text(label.text, size: label.fontSize, weight: .bold)
            // On the dark page, in the colour chosen for chords (색 강조).
            .foregroundStyle(dark ? (DarkTint(rawValue: chordTint) ?? .white).color : Color.black)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, label.textOrigin.x - label.patch.minX)
            .frame(width: label.patch.width, height: label.patch.height, alignment: .leading)
            .background(dark ? Color.black : Color.white)
            // Outlined lightly, so a reader can see which symbols were
            // changed — and which were not, the thing to check on a chart
            // that was read badly. Stronger while editing.
            .overlay(Rectangle().stroke(Color.accentColor.opacity(editing ? 0.9 : bare ? 0 : 0.35),
                                        lineWidth: editing ? 1.5 : 1))
            // A finger-sized target. On a phone a chord on a dense chart is
            // eight points tall — too small to press, let alone drag — so
            // the touch area reaches past it. Taller than wide: neighbours
            // on a line are close, the lines above and below are not.
            .contentShape(Rectangle().inset(by: -max(0, (36 - label.patch.height) / 2)))
            .position(x: label.patch.midX + moving.width, y: label.patch.midY + moving.height)
            .gesture(editing ? DragGesture(minimumDistance: 4)
                .onChanged { value in dragging = (label.id, value.translation) }
                .onEnded { value in
                    dragging = nil
                    onMove(label.id, CGSize(width: value.translation.width / size.width,
                                            height: value.translation.height / size.height))
                } : nil)
            .onTapGesture { if editing { onTapChord(label.id) } }
            .allowsHitTesting(editing)
            .accessibilityLabel("코드 \(label.text)")
    }
}

// MARK: - Model

@MainActor
final class ScoreStandModel: ObservableObject {

    struct State {
        var pages: [ScoreTransposer.Page] = []
        var source: ScoreTransposer.Source = .pdf
        var isReady = false
        var failure: String?
        var scoreRoot: Int?
        /// The key in the file's name, as written — 「G」, 「F#m」 — when it
        /// has one. Then scoreRoot comes from it rather than the chords.
        var writtenKey: String?
        /// What the chords alone suggest, kept to cross-check a written key.
        var estimatedRoot: Int?
        /// From the 순서's key, when both it and the chart's key are known.
        var defaultShift: Int?
        var shift = 0
        var showsOriginal = false
        /// Nil spells by the key the chart lands in; the ♭ button flips it.
        var flatsOverride: Bool?
        /// Chords moved, corrected, removed or added by hand on this device.
        var isEdited = false
        /// The chords have been read (or a reading was kept). Until then the
        /// page is shown as it is — reading is seconds a page, and asked for
        /// only when something needs it: a key change, 코드표, 편집.
        var isRead = false
        /// A reading under way, for the stand to say so.
        var isReading = false

        var chordCount: Int { pages.reduce(0) { $0 + $1.chords.count } }

        /// The key the chart is shown in now.
        var targetRoot: Int? {
            scoreRoot.map { ($0 + (showsOriginal ? 0 : shift) + 120) % 12 }
        }

        /// Spelled the way a player in that key expects: B♭ and E♭ in B♭,
        /// not A# and D#. Keys with flats in their signature — F, B♭, E♭,
        /// A♭, D♭, G♭ — take flats. Without a known key, sharps.
        var useFlats: Bool {
            if let flatsOverride { return flatsOverride }
            guard let root = targetRoot else { return false }
            return [5, 10, 3, 8, 1, 6].contains(root)
        }
    }

    struct ExportFile: Identifiable { let url: URL; var id: URL { url } }

    @Published var states: [String: State] = [:]
    @Published var note: String?
    @Published var export: ExportFile?
    /// A set file waiting for its "some songs were left out" alert to close.
    var pendingExport: ExportFile?
    @Published var isExporting = false
    /// The chords' size on a chart, 1 = as printed — each chart its own:
    /// one is printed small and wants them large, the next is printed large.
    /// Remembered on this device, by chart (and by song, for a 콘티 file).
    /// A chart not yet sized starts at the size this device used before
    /// sizes were kept per chart.
    @Published private(set) var chordScales: [String: CGFloat] =
        ((UserDefaults.standard.dictionary(forKey: "score.chordScales") as? [String: Double]) ?? [:])
            .mapValues { CGFloat($0) }
    private static let startingChordScale: CGFloat =
        (UserDefaults.standard.object(forKey: "score.chordScale") as? Double).map { CGFloat($0) } ?? 1

    func chordScale(_ item: ScoreStandItem) -> CGFloat {
        chordScales[item.id] ?? Self.startingChordScale
    }

    func resize(_ item: ScoreStandItem, by step: CGFloat) {
        // Steps of 0.05: 0.1 jumped past the size wanted.
        chordScales[item.id] = min(2.5, max(0.7, ((chordScale(item) + step) * 20).rounded() / 20))
        UserDefaults.standard.set(chordScales.mapValues { Double($0) }, forKey: "score.chordScales")
    }

    /// The 코드표's own size, apart from the chords on the page: they
    /// were one setting, and a chart printed with small chords — sized up
    /// on the page — turned the 코드표 into lyrics too large to sing from.
    /// Each song its own, as the chords on the page are: a song with long
    /// lines wants it smaller to keep them whole, a short one can be read
    /// from further off (user, 2026-11-08). By chart, on this device; a
    /// chart not yet sized starts at the one size this device used before.
    @Published private(set) var chartScales: [String: CGFloat] =
        ((UserDefaults.standard.dictionary(forKey: "score.chartScales") as? [String: Double]) ?? [:])
            .mapValues { CGFloat($0) }
    private static let startingChartScale: CGFloat =
        (UserDefaults.standard.object(forKey: "score.chartScale") as? Double).map { CGFloat($0) } ?? 1

    func chartScale(_ item: ScoreStandItem) -> CGFloat {
        chartScales[item.id] ?? Self.startingChartScale
    }

    /// 가사 고치기's own size: the reading drawn over the page, larger
    /// than its print to be read by, or smaller to see the print round
    /// it. One for every chart, remembered on this device.
    @Published private(set) var lyricScale: CGFloat =
        (UserDefaults.standard.object(forKey: "score.lyricScale") as? Double).map { CGFloat($0) } ?? 1

    static let lyricScaleRange: ClosedRange<CGFloat> = 0.7...2.0

    func resizeLyrics(by step: CGFloat) {
        let range = Self.lyricScaleRange
        lyricScale = min(range.upperBound, max(range.lowerBound, ((lyricScale + step) * 10).rounded() / 10))
        UserDefaults.standard.set(Double(lyricScale), forKey: "score.lyricScale")
    }

    func resizeChart(_ item: ScoreStandItem, by step: CGFloat) {
        setChartScale(item, ((chartScale(item) + step) * 20).rounded() / 20)
    }

    static let chartScaleRange: ClosedRange<CGFloat> = 0.6...2.4

    /// Any size in range — a pinch lands between the buttons' steps.
    func setChartScale(_ item: ScoreStandItem, _ value: CGFloat) {
        chartScales[item.id] = min(Self.chartScaleRange.upperBound, max(Self.chartScaleRange.lowerBound, value))
        UserDefaults.standard.set(chartScales.mapValues { Double($0) }, forKey: "score.chartScales")
    }

    /// Read once per attachment per launch: recognition is seconds a page,
    /// and paging back to a song should not run it again.
    private static var cache: [String: State] = [:]

    func load(_ item: ScoreStandItem) async {
        #if DEBUG
        HitchLog.mark("load \(item.song) cached=\(states[item.id] != nil || Self.cache[item.id] != nil)")
        defer { HitchLog.mark("load end \(item.song)") }
        #endif
        let known = knownItems[item.id] != nil
        knownItems[item.id] = item
        onScreen = item
        // A title page: nothing to download or read.
        if item.isBlank { return }
        if !known { followRemote() }
        // The lyrics corrected on the page, shown over their print from
        // the start: a few boxes and words off the disk, no reading.
        if lyricFixes[item.id] == nil { lyricFixes[item.id] = ScoreLyricFixStore.load(item.id) }
        defer { readIfInRoom() }
        if states[item.id] != nil { return }
        if let cached = Self.cache[item.id] {
            // Made ready ahead (prefetch), or opened before in this stand.
            if removed[item.id] == nil { removed[item.id] = ScoreRemovedStore.load(item.id) }
            states[item.id] = cached
            if cached.isRead { recordKey(item) }
            return
        }
        states[item.id] = State()
        removed[item.id] = ScoreRemovedStore.load(item.id)

        switch await prepared(item) {
        case .failed(let message):
            states[item.id]?.failure = message
        case .ready(let state, let data, let markCorrections):
            states[item.id] = state
            Self.cache[item.id] = state
            if state.isRead { recordKey(item) }
            // After 다시 읽기, read again now: that is what was asked.
            if rereading.contains(item.id) { await ensureRead(item) }
            // Corrections kept before they were marked: found by reading the
            // page again, in the background — the page is already showing.
            if markCorrections { Task { await self.markCorrections(item, data: data) } }
        }
    }

    private enum Prepared {
        case ready(State, data: Data, markCorrections: Bool)
        case failed(String)
    }

    /// A chart made ready to show — its file, its pages, its kept reading
    /// and key — without changing the stand: `load` shows it, `prefetch`
    /// keeps it for the swipe to it.
    private func prepared(_ item: ScoreStandItem) async -> Prepared {
        // OPENED BEFORE, OPENS AT ONCE. The file is kept on this device
        // after the first download, and the chords after the first
        // reading — so a chart seen once opens with neither the download
        // nor the seconds of recognition. A new upload is a new file id,
        // so a replaced chart is never served stale.
        let data: Data
        if let kept = ScoreFileCache.load(item.attachment.fileId) {
            data = kept
        } else {
            do {
                let (bytes, _) = try await URLSession.shared.data(from: item.attachment.url.directDownload)
                data = bytes
            } catch {
                return .failed("악보를 내려받지 못했습니다. 연결을 확인하세요.")
            }
        }
        // A reading by an older recogniser is dropped unless someone fixed
        // it by hand — then their corrections win over any new reading.
        var saved = ScoreEditStore.load(item.id)
        if let old = saved, !old.edited, old.imported != true, old.version != ScoreRecognition.version { saved = nil }
        // The pages only: what is shown at once. Chords come from a kept
        // reading, or are read when a key change, 코드표 or 편집 asks.
        #if DEBUG
        HitchLog.mark("pages \(item.song) from \(data.count / 1024) KB")
        #endif
        guard var read = await ScoreTransposer.read(data: data, recognise: false, only: item.pages),
              !read.pages.isEmpty else {
            // Drive answers a file that is not shared by link with a
            // sign-in page, which is neither a PDF nor an image.
            return .failed("이 파일은 악보로 열 수 없습니다. PDF나 이미지인지, 링크 공유가 켜져 있는지 확인하세요.")
        }

        // Only a real chart is kept: a sign-in page Drive sent in its place
        // has been rejected above and never reaches here.
        ScoreFileCache.save(data, for: item.attachment.fileId)

        var state = State()
        if let saved, saved.pages.count == read.pages.count {
            for index in read.pages.indices { read.pages[index].chords = saved.pages[index] }
            state.isEdited = saved.edited
            state.isRead = true
        } else if saved != nil {
            // The file changed shape since; it is read again when asked.
            ScoreEditStore.remove(item.id)
        }
        state.pages = read.pages
        state.source = read.source
        applyKeys(&state, item)
        state.isReady = true
        return .ready(state, data: data,
                      markCorrections: saved.map { $0.edited && $0.marksCorrections != true && state.isRead } ?? false)
    }

    /// The next song made ready while this one is on the stand — its
    /// file, its pages and, on the dark stand, its dark pages — so the
    /// swipe to it finds it whole.
    ///
    /// WHY NOT `load`: that made the next song the one on screen — told
    /// the room so, asked it for that chart's chords — and changed the
    /// stand four times while it worked, each a redraw of all of it: a
    /// swipe made just after a chart opened stuttered through them, and
    /// through the next song's dark page made only once it came into view.
    /// Here the work is done aside and the stand changes once, at the end.
    func prefetch(_ item: ScoreStandItem) async {
        guard !item.isBlank else { return }
        #if DEBUG
        HitchLog.mark("prefetch \(item.song)")
        defer { HitchLog.mark("prefetch end \(item.song)") }
        #endif
        var state = states[item.id] ?? Self.cache[item.id]
        if state == nil, case .ready(let made, _, _) = await prepared(item) {
            Self.cache[item.id] = made
            state = made
        }
        guard let state, state.isReady else { return }
        if UserDefaults.standard.bool(forKey: DarkPages.key) {
            let watermark = UserDefaults.standard.bool(forKey: DarkPages.watermarkKey)
            // And the words' layer the page draws over it — 가사 외 흐리게,
            // a word colour — which otherwise came half a second after the
            // swipe, another large layer in the middle of it.
            let shading = UserDefaults.standard.object(forKey: DarkPages.staffOnKey) as? Bool ?? true
            let tinted = (UserDefaults.standard.string(forKey: DarkPages.lyricTintKey) ?? DarkTint.white.rawValue) != DarkTint.white.rawValue
            for page in state.pages {
                _ = await DarkPageRenderer.shared.render(page.image, watermark: watermark)
                if shading || tinted { _ = await DarkPageRenderer.shared.detail(for: page.image) }
            }
        }
        // Known, so stands elsewhere are listened to for it (followRemote)
        // — not made the one on screen.
        if knownItems[item.id] == nil {
            knownItems[item.id] = item
            followRemote()
        }
        if states[item.id] == nil { states[item.id] = state }
        if lyricFixes[item.id] == nil { lyricFixes[item.id] = ScoreLyricFixStore.load(item.id) }
        if removed[item.id] == nil { removed[item.id] = ScoreRemovedStore.load(item.id) }
    }

    // MARK: Read ahead

    /// The charts of a 예배, read before they are played from: its file
    /// downloaded and its chords recognised now, so its 연주 모드 opens in
    /// the 콘티's key with nothing to wait for (user, 2026-11-20). One
    /// chart at a time, one batch after another; a chart with a reading of
    /// this recogniser, or corrected by hand, is left alone.
    static func readAhead(_ items: [ScoreStandItem]) async {
        let previous = aheadTask
        let task = Task { @MainActor in
            await previous?.value
            for item in items where !item.isBlank {
                if Task.isCancelled { return }
                await readOneAhead(item)
            }
        }
        aheadTask = task
        await task.value
    }

    private static var aheadTask: Task<Void, Never>?

    static func hasReading(_ item: ScoreStandItem) -> Bool {
        guard let saved = ScoreEditStore.load(item.id) else { return false }
        return saved.edited || saved.imported == true || saved.version == ScoreRecognition.version
    }

    /// Whether this device shows 코드표 rather than the page: then its bars
    /// and words are laid out ahead too — seconds a page otherwise.
    private static var showsChartAhead: Bool {
        UserDefaults.standard.bool(forKey: ScoreStandView.betaKey)
            && UserDefaults.standard.bool(forKey: "score.showsChart")
    }

    private static func readOneAhead(_ item: ScoreStandItem) async {
        let needsRead = !hasReading(item)
        let fixes = ScoreLyricFixStore.load(item.id)
        func signature(_ pages: [[ScoreChord]]) -> String {
            ScoreChartStore.signature(pages.map { $0.map { ScoreChart.ChordMark(id: $0.id, box: $0.placed) } })
                + "|" + digest([], lyrics: fixes.filter(\.isOnPage))
        }
        let needsChart = showsChartAhead && {
            guard let saved = ScoreEditStore.load(item.id), !needsRead else { return true }
            return ScoreChartStore.load(item.id, signature: signature(saved.pages)) == nil
        }()
        guard needsRead || needsChart else { return }
        let fileId = item.attachment.fileId
        var data = ScoreFileCache.load(fileId)
        if data == nil {
            data = try? await URLSession.shared.data(from: item.attachment.url.directDownload).0
        }
        guard let data else { return }
        var pages: [ScoreTransposer.Page]
        if needsRead {
            guard let read = await ScoreTransposer.read(data: data, only: item.pages),
                  !read.pages.isEmpty, !hasReading(item) else { return }
            ScoreFileCache.save(data, for: fileId)
            ScoreEditStore.save(read.pages.map(\.chords), edited: false, for: item.id)
            // A state kept from earlier in this launch was made unread.
            if cache[item.id]?.isRead == false { cache[item.id] = nil }
            pages = read.pages
        } else {
            guard let saved = ScoreEditStore.load(item.id),
                  let read = await ScoreTransposer.read(data: data, recognise: false, only: item.pages),
                  read.pages.count == saved.pages.count else { return }
            pages = read.pages
            for index in pages.indices { pages[index].chords = saved.pages[index] }
        }
        guard needsChart else { return }
        // As the stand lays it out (loadChart), kept where it looks first.
        let marks = pages.map { page in
            (page.image.cgImage, page.chords.map { ScoreChart.ChordMark(id: $0.id, box: $0.placed) })
        }
        let key = signature(pages.map(\.chords))
        let systems = await Task.detached(priority: .utility) { () -> [ScoreChart.System] in
            marks.enumerated().flatMap { index, page -> [ScoreChart.System] in
                guard let image = page.0 else { return [] }
                let lines = LyricFixes.apply(fixes, toPage: index,
                                             lines: PageLyricStore.lines(for: image, chords: page.1.map(\.box)))
                return ScoreChart.read(image, chords: page.1, words: lines.flatMap(\.words).filter { !$0.text.isEmpty })
            }
        }.value
        ScoreChartStore.save(systems, for: item.id, signature: key)
    }

    /// The set read ahead while the stand is open, from the song it opened
    /// at: each one read aside (readAhead), then a chart already on the
    /// stand takes the reading at once (ensureRead's kept reading).
    func readAhead(_ items: [ScoreStandItem], from start: Int) async {
        let order = Array(items[min(max(start, 0), items.count)...]) + Array(items[..<min(max(start, 0), items.count)])
        for item in order where !item.isBlank {
            if Task.isCancelled { return }
            await Self.readAhead([item])
            if let state = states[item.id], state.isReady, !state.isRead { await ensureRead(item) }
        }
    }

    /// Marks the chords corrected by hand in edits kept before corrections
    /// were marked. Untransposed, the page draws only chords that differ
    /// from the print, and a correction without its mark stayed hidden
    /// under the printed — wrong — symbol. A kept chord is a correction
    /// when the page, read again, has another chord at its place.
    private func markCorrections(_ item: ScoreStandItem, data: Data) async {
        guard let fresh = await ScoreTransposer.read(data: data, only: item.pages),
              let state = states[item.id], fresh.pages.count == state.pages.count else { return }
        var corrected = Set<UUID>()
        for (page, kept) in state.pages.enumerated() {
            let found = fresh.pages[page].chords
            for chord in kept.chords where !chord.userAdded && chord.corrected != true {
                guard let match = found.max(by: { Self.overlap($0.box, chord.box) < Self.overlap($1.box, chord.box) }),
                      Self.overlap(match.box, chord.box) > 0.3 else { continue }
                if Self.spelling(match.original) != Self.spelling(chord.original) { corrected.insert(chord.id) }
            }
        }
        update(item) { state in
            for page in state.pages.indices {
                for index in state.pages[page].chords.indices where corrected.contains(state.pages[page].chords[index].id) {
                    state.pages[page].chords[index].corrected = true
                }
            }
        }
        // Kept marked, as it was otherwise: no newer than it was.
        guard let now = states[item.id], let before = ScoreEditStore.load(item.id) else { return }
        ScoreEditStore.save(now.pages.map(\.chords), edited: true, for: item.id, correctedAt: before.correctedAt)
    }

    /// How much of the smaller box the two share.
    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        guard !shared.isNull, shared.width > 0, shared.height > 0 else { return 0 }
        return shared.width * shared.height / max(1e-9, min(a.width * a.height, b.width * b.height))
    }

    private static func spelling(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
    }

    /// The chart's key: what its name says, if it says one — that is what
    /// was printed — and otherwise what its chords suggest; and the shift to
    /// the 순서's key.
    private func applyKeys(_ state: inout State, _ item: ScoreStandItem) {
        let symbols = state.pages.flatMap { $0.chords.map(\.original) }
        let hint = ScoreChordText.keyHint(in: item.attachment.name) ?? ScoreChordText.keyHint(in: item.song)
        state.estimatedRoot = ScoreChordText.likelyRoot(of: symbols)
        state.writtenKey = hint?.written
        state.scoreRoot = hint?.root ?? state.estimatedRoot
        state.defaultShift = state.scoreRoot.flatMap { ScoreRecognition.shift(fromRoot: $0, toKey: item.teamKey) }
        // A shift the reader chose on this device wins over the default —
        // and nothing is shifted before there are chords to shift.
        state.shift = state.isRead ? (Self.savedShift(for: item.id) ?? state.defaultShift ?? 0) : 0
        state.showsOriginal = state.isRead && Self.savedOriginal(for: item.id)
    }

    private var readingTasks: [String: Task<Void, Never>] = [:]

    /// The chords, read now if they have not been: the first key change,
    /// 코드표 or 편집 on a chart asks for this, and waits for it — once,
    /// however many ask.
    func ensureRead(_ item: ScoreStandItem) async {
        guard let state = states[item.id], state.isReady, !state.isRead else { return }
        if let running = readingTasks[item.id] { await running.value; return }
        // The room's chart, kept while this one stayed as printed in 연주
        // 모드 (adopt), or a reading made ahead (readAhead): taken as the
        // reading, not read over.
        if let kept = ScoreEditStore.load(item.id),
           kept.edited || kept.imported == true || kept.version == ScoreRecognition.version,
           kept.pages.count == state.pages.count {
            var state = state
            for index in state.pages.indices { state.pages[index].chords = kept.pages[index] }
            state.isRead = true
            state.isEdited = kept.edited
            applyKeys(&state, item)
            states[item.id] = state
            Self.cache[item.id] = state
            charts[item.id] = nil
            recordKey(item)
            return
        }
        let task = Task { @MainActor in
            update(item) { $0.isReading = true }
            var data = ScoreFileCache.load(item.attachment.fileId)
            if data == nil {
                data = try? await URLSession.shared.data(from: item.attachment.url.directDownload).0
            }
            guard let data, let read = await ScoreTransposer.read(data: data, only: item.pages),
                  var state = states[item.id], read.pages.count == state.pages.count else {
                update(item) { $0.isReading = false }
                note = "코드를 읽지 못했습니다."
                return
            }
            // The room's chords came while this read: theirs stand — a raw
            // reading written over them, and saved as unedited, lost them.
            if state.isRead {
                update(item) { $0.isReading = false }
                return
            }
            for index in state.pages.indices { state.pages[index].chords = read.pages[index].chords }
            // Read as well as it can be, a page this small still gives a
            // fifth to two fifths of its chords wrong or not at all: said,
            // so a leader checks them, or finds a larger copy.
            if let spacing = read.pages.compactMap(\.staffSpacing).min(),
               spacing < ScoreRecognition.smallestReadableSpacing {
                note = "악보 이미지가 작아서(오선 간격 \(String(format: "%.1f", spacing))픽셀) 코드를 일부 잘못 읽었거나 놓쳤을 수 있습니다. 코드를 확인하거나, 더 크게 찍거나 스캔한 악보를 올려 주세요."
            }
            state.isRead = true
            state.isReading = false
            applyKeys(&state, item)
            states[item.id] = state
            Self.cache[item.id] = state
            ScoreEditStore.save(state.pages.map(\.chords), edited: false, for: item.id)
            rereading.remove(item.id)
            recordKey(item)
        }
        readingTasks[item.id] = task
        await task.value
        readingTasks[item.id] = nil
    }

    /// The key a chart is printed in, when this device has read it — from
    /// the stand's reading, else the reading kept from an earlier visit.
    /// For the version chips; nil until read, never a guess.
    func chartKeyName(_ item: ScoreStandItem) -> String? {
        if let state = states[item.id], state.isRead, let root = state.writtenKey == nil ? state.estimatedRoot : state.scoreRoot {
            return Self.name(root, flats: [5, 10, 3, 8, 1, 6].contains(root))
        }
        if let known = keptKeys[item.id] { return known }
        let symbols = ScoreEditStore.load(item.id)?.pages.joined().map(\.original) ?? []
        let name = ScoreChordText.likelyRoot(of: symbols).map { Self.name($0, flats: [5, 10, 3, 8, 1, 6].contains($0)) }
        keptKeys[item.id] = .some(name)
        return name
    }
    /// Read once from disk per chart; nil inside means "looked, none".
    private var keptKeys: [String: String?] = [:]

    /// The key the chart is now in, for the 예배표 to show beside the song.
    /// By the stand's item — one song's pages of a 콘티 file are a chart of
    /// their own, not the file every song of the 콘티 shares.
    private func recordKey(_ item: ScoreStandItem) {
        guard let state = states[item.id], state.scoreRoot != nil else { return }
        // 원본 is the key it is played in: chosen, it is the printed key.
        ScoreKeyStore.set(Self.keyName(state), for: item.id)
    }

    /// A key change asked of a chart: its chords read first if they have
    /// not been. That first time, the 순서's key — when there is one — is
    /// the answer, and the press goes no further.
    func stepAsking(_ item: ScoreStandItem, _ delta: Int) async {
        let wasRead = states[item.id]?.isRead == true
        await ensureRead(item)
        if !wasRead, (states[item.id]?.shift ?? 0) != 0 { return }
        step(item, delta)
    }

    /// A shift a semitone or more on, kept within -5…+6: the key nearest
    /// the print either way.
    static func stepped(_ shift: Int, _ delta: Int) -> Int {
        var next = shift + delta
        if next > 6 { next -= 12 }
        if next < -5 { next += 12 }
        return next
    }

    func step(_ item: ScoreStandItem, _ delta: Int) {
        update(item) { state in
            // From the key on screen: on 원본 that is the print, not the
            // team's key hidden under it (audit, 2026-11-14).
            state.shift = Self.stepped(state.showsOriginal ? 0 : state.shift, delta)
            state.showsOriginal = false
        }
        // In 연주 모드 a step is for now — the last chorus up a semitone —
        // not the song's key: kept, it opened a step up next time and went
        // into the next 콘티. The key is set in 일반.
        guard !performing else { return }
        Self.saveOriginal(false, for: item.id)
        if let shift = states[item.id]?.shift { Self.saveShift(shift, for: item.id) }
        recordKey(item)
    }

    func resetToTeamKey(_ item: ScoreStandItem) {
        update(item) { state in
            state.shift = state.defaultShift ?? 0
            state.showsOriginal = false
        }
        Self.saveOriginal(false, for: item.id)
        Self.saveShift(nil, for: item.id)
        recordKey(item)
    }

    func toggleFlats(_ item: ScoreStandItem) {
        // First press: the other spelling. Second: back to the key's own.
        update(item) { state in
            state.flatsOverride = state.flatsOverride == nil ? !state.useFlats : nil
        }
        recordKey(item)
    }

    /// 원본 is kept, as a key is: left on, it says the song is played
    /// from the print — so the 콘티 PDF and the 콘티 put up take the page as
    /// printed, in its own key (user, 2026-11-14).
    func toggleOriginal(_ item: ScoreStandItem) {
        update(item) { $0.showsOriginal.toggle() }
        Self.saveOriginal(states[item.id]?.showsOriginal == true, for: item.id)
        recordKey(item)
    }

    // MARK: Editing by hand

    /// Each hand edit's chords as they were before it, newest last, so a
    /// chord taken off by mistake — when it was meant to be corrected —
    /// comes back as it was. Per chart, for as long as the stand is open.
    @Published private(set) var history: [String: [Snapshot]] = [:]
    private static let historyLimit = 50

    struct Snapshot {
        let chords: [[ScoreChord]]
        let removed: [[ScoreChord]]
    }

    func canUndo(_ item: ScoreStandItem) -> Bool { history[item.id]?.isEmpty == false }

    /// The chords as they are, kept before an edit changes them.
    private func remember(_ item: ScoreStandItem) {
        guard let state = states[item.id] else { return }
        var past = history[item.id] ?? []
        past.append(Snapshot(chords: state.pages.map(\.chords), removed: removed[item.id] ?? []))
        if past.count > Self.historyLimit { past.removeFirst(past.count - Self.historyLimit) }
        history[item.id] = past
    }

    /// The last hand edit, taken back.
    func undo(_ item: ScoreStandItem) {
        guard var past = history[item.id], let previous = past.popLast() else { return }
        history[item.id] = past
        update(item) { state in
            for page in state.pages.indices where previous.chords.indices.contains(page) {
                state.pages[page].chords = previous.chords[page]
            }
        }
        setRemoved(previous.removed, for: item)
        saveEdits(item)
    }

    /// Chords taken off by hand, per page: shown while editing as faint
    /// boxes, and put back by a tap — after the stand was closed and opened
    /// again, which ↩ cannot reach. Kept on this device only; the team's
    /// shared corrections carry the chords, not what was taken off them.
    @Published private(set) var removed: [String: [[ScoreChord]]] = [:]

    func removedChords(_ item: ScoreStandItem, page: Int) -> [ScoreChord] {
        let pages = removed[item.id] ?? []
        return pages.indices.contains(page) ? pages[page] : []
    }

    private func setRemoved(_ pages: [[ScoreChord]], for item: ScoreStandItem) {
        removed[item.id] = pages
        ScoreRemovedStore.save(pages, for: item.id)
    }

    /// A chord taken off, back where it was.
    func restore(_ item: ScoreStandItem, page: Int, chord: UUID) {
        var pages = removed[item.id] ?? []
        guard pages.indices.contains(page),
              let index = pages[page].firstIndex(where: { $0.id == chord }) else { return }
        remember(item)
        let back = pages[page].remove(at: index)
        update(item) { state in
            guard state.pages.indices.contains(page) else { return }
            state.pages[page].chords.append(back)
            state.isEdited = true
        }
        setRemoved(pages, for: item)
        saveEdits(item)
    }

    func move(_ item: ScoreStandItem, page: Int, chord: UUID, to offset: CGSize) {
        edit(item, page: page, chord: chord) { $0.offset.width += offset.width; $0.offset.height += offset.height }
    }

    func remove(_ item: ScoreStandItem, page: Int, chord: UUID) {
        remember(item)
        var taken: ScoreChord?
        update(item) { state in
            guard state.pages.indices.contains(page) else { return }
            taken = state.pages[page].chords.first { $0.id == chord }
            state.pages[page].chords.removeAll { $0.id == chord }
            state.isEdited = true
        }
        if let taken {
            var pages = removed[item.id] ?? []
            while pages.count <= page { pages.append([]) }
            pages[page].append(taken)
            setRemoved(pages, for: item)
        }
        saveEdits(item)
    }

    /// The chord printed where a finger pressed, if the reader can make one
    /// out there: a strip around the spot, enlarged, read as a page is — and,
    /// failing that, as a lone capital (ScoreRecognition.readRepeated). In
    /// the key on screen, centred where it was found.
    ///
    /// WHY: the page reading misses a chord here and there — a lone letter,
    /// one crowded by a slur. Typing it was the only way to put it back; a
    /// tap on it now reads that spot alone, which is what finds most of them.
    func readChord(_ item: ScoreStandItem, page: Int, at point: CGPoint) async -> (text: String, center: CGPoint)? {
        guard let state = states[item.id], state.pages.indices.contains(page),
              let image = state.pages[page].image.cgImage else { return nil }
        let height = state.pages[page].chordHeight
        let shift = state.showsOriginal ? 0 : state.shift
        let flats: Bool? = state.useFlats
        return await Task.detached(priority: .userInitiated) { () -> (text: String, center: CGPoint)? in
            let width = CGFloat(image.width), tall = CGFloat(image.height)
            let spanY = max(height * 3, 0.035)
            let area = CGRect(x: point.x - 0.13, y: point.y - spanY / 2, width: 0.26, height: spanY)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !area.isNull,
                  let crop = image.cropping(to: CGRect(x: area.minX * width, y: area.minY * tall,
                                                       width: area.width * width, height: area.height * tall).integral)
            else { return nil }
            let read = ScoreRecognition.chords(in: ScoreRecognition.enlarged(crop, by: 3) ?? crop)
            let nearest = read.map { found -> (String, CGPoint) in
                (found.original, CGPoint(x: area.minX + found.box.midX * area.width,
                                         y: area.minY + found.box.midY * area.height))
            }
            .min { hypot($0.1.x - point.x, $0.1.y - point.y) < hypot($1.1.x - point.x, $1.1.y - point.y) }
            // A lone capital, read from a tighter piece round the finger.
            let lone: (String, CGPoint)? = nearest == nil ? {
                let piece = CGRect(x: point.x - height * 1.2, y: point.y - height * 0.8,
                                   width: height * 2.4, height: height * 1.6)
                    .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                guard !piece.isNull,
                      let cut = image.cropping(to: CGRect(x: piece.minX * width, y: piece.minY * tall,
                                                          width: piece.width * width, height: piece.height * tall).integral),
                      let found = ScoreRecognition.readRepeated(cut) else { return nil }
                return (found.original, point)
            }() : nil
            guard let (original, center) = nearest ?? lone else { return nil }
            return (ScoreTransposer.symbol(original, by: shift, useFlats: flats) ?? original, center)
        }.value
    }

    /// The page as printed round a chord: its line and a little of the staff
    /// under it, the chord's place outlined — shown over 코드 고치기 and
    /// over a chord read from a tap, so the reading is checked by eye
    /// against what is printed, not trusted.
    func originalPatch(_ item: ScoreStandItem, page: Int, chord: UUID) -> UIImage? {
        guard let state = states[item.id], state.pages.indices.contains(page),
              let found = state.pages[page].chords.first(where: { $0.id == chord }) else { return nil }
        return Self.patch(state.pages[page], box: found.box)
    }

    func originalPatch(_ item: ScoreStandItem, page: Int, around point: CGPoint) -> UIImage? {
        guard let state = states[item.id], state.pages.indices.contains(page) else { return nil }
        let h = state.pages[page].chordHeight
        return Self.patch(state.pages[page], box: CGRect(x: point.x - h, y: point.y - h / 2, width: h * 2, height: h))
    }

    private static func patch(_ page: ScoreTransposer.Page, box: CGRect) -> UIImage? {
        let h = max(page.chordHeight, box.height)
        // The chord and its neighbours, the top of the staff under it: big
        // enough to read the printed symbol at a glance.
        let area = CGRect(x: box.midX - 0.12, y: box.minY - h * 0.9, width: 0.24, height: h * 3.6)
        return cut(page, area: area, mark: box)
    }

    /// A piece of the page as printed, `box` outlined on it.
    private static func cut(_ page: ScoreTransposer.Page, area wanted: CGRect, mark box: CGRect) -> UIImage? {
        guard let image = page.image.cgImage else { return nil }
        let area = wanted.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let width = CGFloat(image.width), tall = CGFloat(image.height)
        let pixels = CGRect(x: area.minX * width, y: area.minY * tall,
                            width: area.width * width, height: area.height * tall).integral
        guard !area.isNull, let crop = image.cropping(to: pixels) else { return nil }
        let size = CGSize(width: crop.width, height: crop.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: crop).draw(in: CGRect(origin: .zero, size: size))
            // The chord's place, outlined.
            let mark = CGRect(x: (box.minX - area.minX) / area.width * size.width,
                              y: (box.minY - area.minY) / area.height * size.height,
                              width: box.width / area.width * size.width,
                              height: box.height / area.height * size.height)
                .insetBy(dx: -size.height * 0.03, dy: -size.height * 0.03)
            UIColor.systemOrange.setStroke()
            let path = UIBezierPath(roundedRect: mark, cornerRadius: 3)
            path.lineWidth = max(2, size.height * 0.015)
            path.stroke()
        }
    }

    /// The chord as the reader sees it now — the key on screen.
    func displayed(_ chord: UUID, page: Int, in item: ScoreStandItem) -> String? {
        guard let state = states[item.id], state.pages.indices.contains(page),
              let found = state.pages[page].chords.first(where: { $0.id == chord }) else { return nil }
        let shift = state.showsOriginal ? 0 : state.shift
        return ScoreTransposer.symbol(found.original, by: shift, useFlats: state.useFlats) ?? found.original
    }

    /// Corrects a chord, or adds one at a point. The text is in the key on
    /// screen and is stored in the score's own key, so changing the
    /// transposition later moves it with the rest. Returns a message when
    /// the text is not a chord.
    func write(_ text: String, _ item: ScoreStandItem, page: Int,
               chord: UUID?, at point: CGPoint) -> String? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard let state = states[item.id],
              ScoreChordText.parse(typed) != nil || ScoreChordText.bassOnly(typed) != nil else {
            return "「\(typed)」은 코드로 읽을 수 없습니다. 예: G, D/F#, Em7, Bbsus4, /B, (E7)"
        }
        let shift = state.showsOriginal ? 0 : state.shift
        let original = ScoreChordText.transpose(text: typed, by: -shift)
            ?? ScoreChordText.transposeBassOnly(typed, by: -shift) ?? typed
        if let chord {
            // Marked, so it is drawn over the printed symbol in the printed
            // key too — it showed only once the chart was transposed.
            edit(item, page: page, chord: chord) { $0.original = original; $0.corrected = true }
        } else {
            remember(item)
            update(item) { state in
                guard state.pages.indices.contains(page) else { return }
                let h = state.pages[page].chordHeight
                // Centred where the finger was, a typical chord wide.
                let box = CGRect(x: point.x - h, y: point.y - h / 2, width: h * 2, height: h)
                state.pages[page].chords.append(ScoreChord(original: original, box: box, userAdded: true))
                state.isEdited = true
            }
            saveEdits(item)
        }
        return nil
    }

    // MARK: 코드표

    /// Each song's bars, chords and lyrics, read the first time 코드표 is
    /// asked for — a second or two a page — and again after a hand edit.
    /// Held in memory only: the lyrics are the team's chart, read to lay it
    /// out, and are not kept.
    @Published var charts: [String: [ScoreChart.System]] = [:]
    private var chartsReading: Set<String> = []

    func loadChart(_ item: ScoreStandItem) async {
        guard charts[item.id] == nil, !chartsReading.contains(item.id),
              states[item.id]?.isReady == true else { return }
        chartsReading.insert(item.id)
        defer { chartsReading.remove(item.id) }
        // The chords first, whoever asks: the read-ahead asked before they
        // were read, and the next song's 코드표 came with no chords at all,
        // and stayed so until the app was opened again — while its words,
        // read with no chord rows to leave out, were kept for the page.
        await ensureRead(item)
        guard charts[item.id] == nil, let state = states[item.id] else { return }
        let pages = state.pages.map { page in
            (page.image.cgImage, page.chords.map { ScoreChart.ChordMark(id: $0.id, box: $0.placed) })
        }
        // Read once, kept on the device: the lyrics and bars take seconds
        // to read, and a song turned to on Sunday should not take them
        // again. Kept against the chords it was read with — a chord moved
        // or added by hand reads the 코드표 again.
        // Lyrics corrected by hand, laid over every reading: kept apart from
        // it, which a moved chord throws away. Those made on the page go
        // into the reading the 코드표 is made from, so they are part of
        // what it is kept against.
        let fixes = ScoreLyricFixStore.load(item.id)
        let signature = ScoreChartStore.signature(pages.map(\.1)) + "|" + Self.digest([], lyrics: fixes.filter(\.isOnPage))
        if let kept = ScoreChartStore.load(item.id, signature: signature) {
            charts[item.id] = LyricFixes.apply(fixes, to: kept)
            return
        }
        // The words from the page's own reading (PageLyricStore) — read
        // once, kept by the page, the same 가사 고치기 shows.
        let systems = await Task.detached(priority: .userInitiated) { () -> [ScoreChart.System] in
            pages.enumerated().flatMap { index, page -> [ScoreChart.System] in
                guard let image = page.0 else { return [] }
                let lines = LyricFixes.apply(fixes, toPage: index,
                                             lines: PageLyricStore.lines(for: image, chords: page.1.map(\.box)))
                return ScoreChart.read(image, chords: page.1, words: lines.flatMap(\.words).filter { !$0.text.isEmpty })
            }
        }.value
        charts[item.id] = LyricFixes.apply(fixes, to: systems)
        ScoreChartStore.save(systems, for: item.id, signature: signature)
    }

    /// A 코드표 line's lyrics, corrected by hand — and sent to the room.
    func fixLyrics(_ item: ScoreStandItem, line index: Int, edited: ScoreChart.System) {
        guard var systems = charts[item.id], systems.indices.contains(index) else { return }
        let fixes = LyricFixes.merge(ScoreLyricFixStore.load(item.id), system: index,
                                     shown: systems[index], edited: edited)
        systems[index] = edited
        charts[item.id] = systems
        shareLyricFixes(item, fixes)
    }

    /// Lyric fixes made here: kept, and sent to the room, which reads the
    /// same words at once.
    private func shareLyricFixes(_ item: ScoreStandItem, _ fixes: [LyricFix]) {
        ScoreLyricFixStore.save(fixes, for: item.id)
        ScoreLyricFixStore.setBase(fixes, for: item.id)
        lyricFixes[item.id] = fixes
        if var saved = ScoreEditStore.load(item.id) {
            saved.correctedAt = Date()
            saved.imported = nil        // corrected here: no longer only what came in
            ScoreEditStore.write(saved, for: item.id)
        }
        send(.lyrics, item, xfdf: XFDF.encode(CorrectionsBody.document([], lyrics: fixes), pdfPages: [], sizes: []),
             corrected: ScoreEditStore.load(item.id)?.correctedAt)
    }

    /// Lyric fixes from the room, merged with this device's own — and on
    /// the page at once where its lyrics are shown. A fix made here that
    /// the sender did not have goes back to the room, so every stand ends
    /// with both.
    private func takeLyricFixes(_ item: ScoreStandItem, _ fixes: [LyricFix]) {
        let mine = ScoreLyricFixStore.load(item.id)
        let merged = LyricFixes.merged(mine: mine, theirs: fixes, base: ScoreLyricFixStore.base(item.id))
        if merged != fixes {
            shareLyricFixes(item, merged)
        } else {
            ScoreLyricFixStore.save(merged, for: item.id)
            ScoreLyricFixStore.setBase(merged, for: item.id)
            lyricFixes[item.id] = merged
        }
        guard merged != mine else { return }
        refreshChart(item)
    }

    // MARK: 가사 고치기

    /// Each chart's lyrics as read, page by page — nil for a page not read
    /// yet. Read only when 가사 고치기 asks, never on opening a chart and
    /// never in 연주 모드, and kept by the page (PageLyricStore): a page is
    /// read once, and a chart opened again is not read again.
    @Published private(set) var lyricPages: [String: [[ScoreLyrics.Line]?]] = [:]
    /// The lyric fixes of each chart opened: drawn over the print always,
    /// laid over the reading in 가사 고치기.
    @Published private(set) var lyricFixes: [String: [LyricFix]] = [:]
    /// A reading under way: how many pages are done, of how many.
    @Published private(set) var lyricProgress: [String: LyricProgress] = [:]
    struct LyricProgress: Equatable { var done: Int; var of: Int }

    /// The chart's lyrics, every page not yet read read now, one after
    /// another — each shown as it comes.
    func readLyrics(_ item: ScoreStandItem) async {
        guard let state = states[item.id], state.isReady, lyricProgress[item.id] == nil else { return }
        lyricFixes[item.id] = ScoreLyricFixStore.load(item.id)
        var pages = lyricPages[item.id] ?? []
        if pages.count != state.pages.count { pages = Array(repeating: nil, count: state.pages.count) }
        let todo = pages.indices.filter { pages[$0] == nil }
        for (done, index) in todo.enumerated() {
            lyricProgress[item.id] = LyricProgress(done: done, of: todo.count)
            let image = state.pages[index].image.cgImage
            let chords = state.pages[index].chords.map(\.placed)
            pages[index] = await Task.detached(priority: .userInitiated) {
                image.map { PageLyricStore.lines(for: $0, chords: chords) } ?? []
            }.value
            lyricPages[item.id] = pages
            #if DEBUG
            if DebugHarness.args.contains("-uiTestLyricBoxes"), let lines = pages[index],
               let size = state.pages[index].image.cgImage.map({ CGSize(width: $0.width, height: $0.height) }) {
                for line in lines.prefix(4) {
                    for (w, word) in line.words.enumerated() {
                        let b = word.box, k = line.ink(w)
                        print(String(format: "[LyricBox] %@ box x%.0f-%.0f y%.0f-%.0f ink x%.0f-%.0f y%.0f-%.0f", word.text,
                                     b.minX * size.width, b.maxX * size.width, b.minY * size.height, b.maxY * size.height,
                                     k.minX * size.width, k.maxX * size.width, k.minY * size.height, k.maxY * size.height))
                    }
                }
            }
            #endif
        }
        lyricProgress[item.id] = nil
    }

    /// The corrections made on a page (가사 고치기), each with its box:
    /// drawn over the print whether or not the lyrics are shown.
    func pageLyricFixes(_ item: ScoreStandItem, page: Int) -> [LyricFix] {
        (lyricFixes[item.id] ?? []).filter { $0.page == page && $0.box != nil }
    }

    /// A page's lyrics as read, before any correction.
    func readLyrics(_ item: ScoreStandItem, page: Int) -> [ScoreLyrics.Line]? {
        guard let pages = lyricPages[item.id], pages.indices.contains(page) else { return nil }
        return pages[page]
    }

    /// A page's lyrics as shown: the reading, corrections over it.
    func shownLyrics(_ item: ScoreStandItem, page: Int) -> [ScoreLyrics.Line]? {
        readLyrics(item, page: page).map { LyricFixes.apply(lyricFixes[item.id] ?? [], toPage: page, lines: $0) }
    }

    /// The syllables of a page shown otherwise than they were read.
    func correctedLyrics(_ item: ScoreStandItem, page: Int) -> Set<LyricSpot> {
        guard let read = readLyrics(item, page: page), let shown = shownLyrics(item, page: page) else { return [] }
        var out: Set<LyricSpot> = []
        for (l, line) in shown.enumerated() {
            for (w, word) in line.words.enumerated() where word.text != read[l].words[w].text {
                out.insert(LyricSpot(line: l, word: w))
            }
        }
        return out
    }

    /// A line of the page corrected by hand, one text per syllable — kept
    /// by where each is printed, and sent to the room.
    func fixPageLyrics(_ item: ScoreStandItem, page: Int, line: Int, edited: [String]) {
        guard let read = readLyrics(item, page: page), let shown = shownLyrics(item, page: page),
              read.indices.contains(line) else { return }
        let fixes = LyricFixes.merge(ScoreLyricFixStore.load(item.id), page: page, read: read[line],
                                     shown: shown[line], edited: edited)
        lyricFixes[item.id] = fixes
        charts[item.id] = nil
        shareLyricFixes(item, fixes)
    }

    /// The page as printed round a syllable: its line and a little above
    /// and below, the syllable outlined — to check the reading by eye.
    func lyricPatch(_ item: ScoreStandItem, page: Int, line: Int, word: Int) -> UIImage? {
        guard let state = states[item.id], state.pages.indices.contains(page),
              let lines = readLyrics(item, page: page), lines.indices.contains(line),
              lines[line].words.indices.contains(word) else { return nil }
        let mark = lines[line].ink(word)
        let ink = lines[line].box
        let area = CGRect(x: mark.midX - 0.22, y: ink.minY - ink.height * 0.8, width: 0.44, height: ink.height * 2.6)
        return Self.cut(state.pages[page], area: area, mark: mark)
    }

    /// Forgets every hand edit and reads the chart again.
    func resetEdits(_ item: ScoreStandItem) async {
        // A fresh reading: the edits being undone, and the chords taken
        // off, no longer exist.
        history[item.id] = nil
        removed[item.id] = nil
        ScoreRemovedStore.remove(item.id)
        charts[item.id] = nil
        rereading.insert(item.id)
        ScoreEditStore.remove(item.id)
        Self.cache[item.id] = nil
        states[item.id] = nil
        await load(item)
    }

    private func edit(_ item: ScoreStandItem, page: Int, chord: UUID, _ change: (inout ScoreChord) -> Void) {
        remember(item)
        update(item) { state in
            guard state.pages.indices.contains(page),
                  let index = state.pages[page].chords.firstIndex(where: { $0.id == chord }) else { return }
            change(&state.pages[page].chords[index])
            state.isEdited = true
        }
        saveEdits(item)
    }

    private func saveEdits(_ item: ScoreStandItem) {
        charts[item.id] = nil
        guard let state = states[item.id] else { return }
        let before = ScoreEditStore.load(item.id)
        let now = state.pages.map(\.chords)
        let at = Date()
        // Only what changed, to the stands nearby at once — before the disk.
        defer { ScoreEditStore.save(now, edited: true, for: item.id, correctedAt: at) }
        if let old = before?.pages, let delta = ChartDelta.between(old, now), !delta.isEmpty {
            let (pdfPages, sizes) = placement(item, count: now.count)
            func marks(_ pick: (ChartDelta<ScoreChord>.Page) -> [ScoreChord]) -> [XFDF.Mark] {
                delta.pages.flatMap { page in pick(page).map { CorrectionsBody.mark($0, part: page.index) } }
            }
            send(.delta, item, xfdf: XFDF.command(add: marks(\.added), modify: marks(\.changed),
                                                  delete: marks(\.removed), pdfPages: pdfPages, sizes: sizes),
                 corrected: at)
        }
    }

    // MARK: 그리기

    /// Every layer of each chart on this device (ScoreInkStore).
    @Published var inks: [String: ScoreInkStore.Layers] = [:]
    /// As read from the device, before anything changed: kept apart from
    /// `inks`, so reading a song's drawings as it comes on screen does not
    /// redraw the stand — mid-swipe, that stopped the pager between songs.
    private var inksRead: [String: ScoreInkStore.Layers] = [:]

    /// This member, as their layers are named: the same on all their
    /// devices, and no address on the sheet.
    var inkAuthor: String {
        let who = team?.lastActingEmail ?? nearbyName
        return SHA256.hash(data: Data(who.lowercased().utf8)).prefix(5).map { String(format: "%02x", $0) }.joined()
    }

    func inkLayers(_ item: ScoreStandItem) -> ScoreInkStore.Layers {
        if let layers = inks[item.id] ?? inksRead[item.id] { return layers }
        let layers = ScoreInkStore.load(item.id)
        inksRead[item.id] = layers
        return layers
    }

    /// A page's drawing: everyone else's as their stands drew it, and this
    /// member's own.
    static func pageInk(_ layers: ScoreInkStore.Layers, page: Int) -> PageInk {
        PageInk(othersRich: layers.rich.values.compactMap { $0[String(page)] },
                mineDrawing: layers.mineDrawings[String(page)])
    }

    /// The pages with their drawings and corrected lyrics laid on, for a
    /// PDF or photos. The lyrics from the disk: a song in the 콘티 not opened
    /// yet has none loaded here.
    /// The pages as they go out of the app. On 원본, the print alone, as
    /// the stand shows 원본 — no chord, drawing or lyric fix over it — so
    /// the PDF and every stand agree on what the song is played from.
    private func exportPages(_ item: ScoreStandItem, _ state: State) -> [ScoreTransposer.Page] {
        guard state.showsOriginal else { return inked(item, state.pages) }
        return state.pages.map { page in
            var page = page
            page.chords = []
            return page
        }
    }

    private func inked(_ item: ScoreStandItem, _ pages: [ScoreTransposer.Page]) -> [ScoreTransposer.Page] {
        let layers = inkLayers(item)
        let lyrics = ScoreLyricFixStore.load(item.id).filter { $0.isOnPage }
        return pages.enumerated().map { index, page in
            var page = page
            page.ink = InkRender.image(Self.pageInk(layers, page: index), lyrics: lyrics.filter { $0.page == index },
                                       size: page.pointSize)
            return page
        }
    }

    /// The drawer's own page changed on their canvas.
    func setMyInk(_ item: ScoreStandItem, page: Int, drawing: RichPage) {
        var layers = inkLayers(item)
        layers.mineDrawings[String(page)] = drawing
        inks[item.id] = layers
        // To the room before the disk: the stands nearby are waiting.
        sendInk(item, page: page)
        ScoreInkStore.save(layers, for: item.id)
    }

    /// This member's drawing of one page, to the room, as PencilKit drew it.
    private func sendInk(_ item: ScoreStandItem, page: Int) {
        guard let drawing = inkLayers(item).mineDrawings[String(page)] else { return }
        RehearsalLink.shared.send(.init(kind: .ink, fileId: item.attachment.fileId, key: SharedEdits.key(pages: item.pages),
                                        author: inkAuthor, page: page, rich: drawing, from: nearbyName))
    }

    /// A member's drawing of a page, from the room. This member's own,
    /// drawn on another of their devices, replaces this device's.
    private func takeInk(_ item: ScoreStandItem, author: String, page: Int, rich: RichPage) {
        var layers = inkLayers(item)
        if author == inkAuthor { layers.mineDrawings[String(page)] = rich }
        else { layers.rich[author, default: [:]][String(page)] = rich }
        inks[item.id] = layers
        ScoreInkStore.save(layers, for: item.id)
    }

    // MARK: 세션 리더 따라가기

    /// Where the leader is: a chart, by its file and pages, and a page of it.
    struct Lead: Equatable {
        let sender: String
        let name: String
        let fileId: String
        let key: String
        let page: Int
        /// The key the leader has the song in, as a root (0 = C): a key
        /// raised mid-song is raised on every stand following.
        var root: Int? = nil

        func matches(_ item: ScoreStandItem) -> Bool {
            item.attachment.fileId == fileId && SharedEdits.key(pages: item.pages) == key
        }
    }

    /// Someone else leading, as last heard.
    @Published private(set) var lead: Lead?
    /// This stand leading the room.
    @Published private(set) var leading = false
    private var leadHeard = Date.distantPast
    private var leadAt: (item: ScoreStandItem, page: Int)?
    private var leadBeat: Task<Void, Never>?

    /// This stand leads from here: everyone else's turns to this chart and
    /// page, and follows as it turns. Someone else leading stops.
    func startLeading(_ item: ScoreStandItem, page: Int) {
        leading = true
        lead = nil
        leadAt = (item, page)
        // Back to the 콘티's keys first: a key stepped here to practise is
        // not the room's (user, 2026-11-20). For this session only — the
        // stand opened from 예배 sets them again anyway — and only songs
        // that have a 콘티 or 순서 key; the room follows from there.
        for known in knownItems.values {
            guard let state = states[known.id], state.isRead, let team = state.defaultShift,
                  state.shift != team || state.showsOriginal else { continue }
            update(known) { state in
                state.shift = team
                state.showsOriginal = false
            }
        }
        sendLead()
    }

    func stopLeading() {
        guard leading else { return }
        leading = false
        if let (item, _) = leadAt { send(.leadEnd, item) }
    }

    /// The leader turned to another chart or page.
    func leaderMoved(_ item: ScoreStandItem, page: Int) {
        guard leading, leadAt?.item.id != item.id || leadAt?.page != page else { return }
        leadAt = (item, page)
        sendLead()
    }

    private func sendLead() {
        guard leading, let (item, page) = leadAt else { return }
        RehearsalLink.shared.send(.init(kind: .lead, fileId: item.attachment.fileId,
                                        key: SharedEdits.key(pages: item.pages),
                                        root: states[item.id]?.targetRoot, page: page, from: nearbyName))
    }

    /// The leader changed key: the room hears it at once.
    func leaderChangedKey(_ item: ScoreStandItem) {
        guard leading, leadAt?.item.id == item.id else { return }
        sendLead()
    }

    /// A chart shown in a key — the leader's — when its chords are read
    /// and its own key is known; nothing is read for it.
    func show(_ item: ScoreStandItem, in root: Int) {
        guard let state = states[item.id], state.isRead, let from = state.scoreRoot,
              state.targetRoot != root else { return }
        var shift = ((root - from) % 12 + 12) % 12
        if shift > 6 { shift -= 12 }
        // Following the leader's key is for this session, not this
        // device's key for the song.
        update(item) { state in
            state.shift = shift
            state.showsOriginal = false
        }
    }

    private func heardLead(_ message: RehearsalLink.Message) {
        switch message.kind {
        case .lead:
            // Someone took the lead after this stand did: theirs now.
            if leading { leading = false }
            leadHeard = Date()
            let heard = Lead(sender: message.sender, name: message.from.isEmpty ? "세션 리더" : message.from,
                             fileId: message.fileId, key: message.key, page: message.page ?? 0, root: message.root)
            if heard != lead { lead = heard }
        case .leadEnd:
            if lead?.sender == message.sender { lead = nil }
        default:
            break
        }
    }

    /// Every two seconds: the leader says where it is; a follower that has
    /// heard nothing for seven lets the leader go — they left the room, or
    /// their stand closed.
    private func beat() {
        leadBeat?.cancel()
        leadBeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if self.leading { self.sendLead() }
                if self.lead != nil, Date().timeIntervalSince(self.leadHeard) > 7 { self.lead = nil }
            }
        }
    }

    // MARK: The room

    /// The name shown to the devices nearby.
    var nearbyName = ""
    private var linkToken: UUID?

    /// While the stand is open: the team's devices in the room, and every
    /// chart of the set, so a change to a song not on screen lands too.
    func joinRoom(items: [ScoreStandItem], team sheetId: String?) {
        for item in items where knownItems[item.id] == nil { knownItems[item.id] = item }
        guard linkToken == nil else { return }
        // Beyond the room too, when the build has a Firebase database.
        RehearsalLink.shared.remote = FirebaseRelay.isConfigured ? FirebaseRelay.shared : nil
        RehearsalLink.shared.start(team: RehearsalLink.teamTag(sheetId), name: nearbyName)
        linkToken = RehearsalLink.shared.listen { [weak self] message in self?.heard(message) }
        followRemote()
        beat()
        roomWatch = RehearsalLink.shared.$peers
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.readIfInRoom() } }
        remoteWatch = FirebaseRelay.shared.$live
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in Task { @MainActor in self?.readIfInRoom() } }
    }

    /// Every chart of the set, heard from beyond the room — as the room
    /// hears a change to a song not on screen.
    private func followRemote() {
        RehearsalLink.shared.follow(knownItems.values.filter { !$0.isBlank }
            .map { (fileId: $0.attachment.fileId, key: SharedEdits.key(pages: $0.pages)) })
    }

    func leaveRoom() {
        stopLeading()
        leadBeat?.cancel()
        lead = nil
        guard let linkToken else { return }
        RehearsalLink.shared.unlisten(linkToken)
        RehearsalLink.shared.stop()
        self.linkToken = nil
        roomWatch = nil
        remoteWatch = nil
    }

    private var roomWatch: AnyCancellable?
    private var remoteWatch: AnyCancellable?
    private var onScreen: ScoreStandItem?

    /// With someone in the room — someone just come in, or a chart just
    /// opened — the chart on screen is made the room's: its chords ahead,
    /// theirs if they have read it, else read here; which chart this stand
    /// has, so two that differ settle on the one corrected last; and this
    /// member's drawing on it, for whoever has not seen it.
    private func readIfInRoom() {
        // Only stands elsewhere: which chart this one has, if it is read —
        // never a wait for an answer before reading, nor every drawing
        // again, for stands that may not be open at all.
        if RehearsalLink.shared.peers.isEmpty, FirebaseRelay.shared.live, let item = onScreen,
           states[item.id]?.isReady == true, states[item.id]?.isReading != true,
           let pages = states[item.id].flatMap({ $0.isRead ? $0.pages.map(\.chords) : nil }) {
            send(.digest, item, digest: digest(item, pages), corrected: ScoreEditStore.load(item.id)?.correctedAt)
            return
        }
        guard !RehearsalLink.shared.peers.isEmpty, let item = onScreen,
              states[item.id]?.isReady == true, states[item.id]?.isReading != true else { return }
        if let pages = readChords(item) {
            send(.digest, item, digest: digest(item, pages), corrected: ScoreEditStore.load(item.id)?.correctedAt)
        } else {
            askRoom(item)
        }
        for page in inkLayers(item).mineDrawings.keys.compactMap(Int.init) { sendInk(item, page: page) }
    }

    /// One printed chord on two devices: the same id, or — read on each
    /// device under its own ids — the same spot on the page.
    static func samePrinted(_ a: ScoreChord, _ b: ScoreChord) -> Bool {
        a.id == b.id || (abs(a.box.midX - b.box.midX) < 0.015 && abs(a.box.midY - b.box.midY) < 0.01)
    }

    private func heard(_ message: RehearsalLink.Message) {
        // Where the leader is: about the room, not one chart this stand has.
        if message.kind == .lead || message.kind == .leadEnd { heardLead(message); return }
        for item in knownItems.values
        where item.attachment.fileId == message.fileId && SharedEdits.key(pages: item.pages) == message.key {
            // Meant for another device: not this one's to answer or take.
            if let to = message.to, to != RehearsalLink.shared.me_ { continue }
            switch message.kind {
            case .want:
                // Answered by whoever has the chords read: chords and lyric
                // fixes, and when they were last corrected.
                if let pages = readChords(item) {
                    let (pdfPages, sizes) = placement(item, count: pages.count)
                    let document = CorrectionsBody.document(pages, lyrics: ScoreLyricFixStore.load(item.id))
                    send(.chords, item, xfdf: XFDF.encode(document, pdfPages: pdfPages, sizes: sizes),
                         corrected: ScoreEditStore.load(item.id)?.correctedAt, root: states[item.id]?.scoreRoot,
                         to: message.sender)
                }
                continue
            case .ink:
                guard let author = message.author, let page = message.page, let rich = message.rich else { continue }
                takeInk(item, author: author, page: page, rich: rich)
                continue
            case .digest:
                // Two charts of one song in the room: the one corrected
                // later is the room's — a stand that was not corrected, or
                // was corrected before, takes it. Corrected at the same
                // moment, or never: the device that sorts later takes the
                // other's, so the room ends on one.
                guard let pages = readChords(item), let theirs = message.digest,
                      theirs != digest(item, pages) else { continue }
                guard RoomRule.takesTheirs(mine: ScoreEditStore.load(item.id)?.correctedAt, theirs: message.corrected,
                                           me: RehearsalLink.shared.me_, them: message.sender) else { continue }
                send(.want, item, to: message.sender)
                continue
            case .chords:
                guard let document = message.xfdf.flatMap(XFDF.decode) else { continue }
                takeChords(item, pages: document.pages.map { $0.map(CorrectionsBody.chord) },
                           lyrics: document.lyrics.map(CorrectionsBody.lyric), corrected: message.corrected,
                           root: message.root)
            case .delta:
                guard let command = message.xfdf.flatMap(XFDF.decodeCommand) else { continue }
                let parts = Set((command.add + command.modify + command.delete).map(\.part))
                let delta = ChartDelta<ScoreChord>(pages: parts.sorted().map { part in
                    ChartDelta<ScoreChord>.Page(
                        index: part,
                        changed: command.modify.filter { $0.part == part }.map(CorrectionsBody.chord),
                        added: command.add.filter { $0.part == part }.map(CorrectionsBody.chord),
                        removed: command.delete.filter { $0.part == part }.map(CorrectionsBody.chord))
                })
                guard let current = readChords(item) else {
                    // Not read here yet: the room's reading, not a new one.
                    askRoom(item)
                    continue
                }
                let laid = delta.applied(to: current, same: Self.samePrinted)
                keep(item, pages: laid.pages, corrected: message.corrected ?? Date())
                // Fell partly on nothing: this copy was read differently.
                // The whole chart, from the one who changed it.
                if laid.missed > 0 { askRoom(item) }
            case .lead, .leadEnd:
                continue
            case .lyrics:
                let fixes = message.xfdf.flatMap(XFDF.decode)?.lyrics.map(CorrectionsBody.lyric) ?? []
                takeLyricFixes(item, fixes)
                if var saved = ScoreEditStore.load(item.id) {
                    saved.correctedAt = message.corrected ?? Date()
                    saved.imported = nil
                    ScoreEditStore.write(saved, for: item.id)
                }
            }
            let who = message.from.isEmpty ? "팀원" : message.from
            if message.kind != .chords {
                sayForAWhile("\(who) 님이 고친 것을 바로 받았습니다", for: item.id)
            } else if message.corrected != nil {
                // The room's chart replaced this stand's: said, so nobody
                // wonders where their copy went.
                sayForAWhile("\(who) 님이 마지막으로 고친 악보로 맞췄습니다", for: item.id)
            }
        }
    }

    /// The chords this device has for a chart: on screen if read, else kept.
    private func readChords(_ item: ScoreStandItem) -> [[ScoreChord]]? {
        states[item.id].flatMap { $0.isRead ? $0.pages.map(\.chords) : nil } ?? ScoreEditStore.load(item.id)?.pages
    }

    /// The room's chart, kept as this device's copy — corrected when the
    /// room's was.
    private func keep(_ item: ScoreStandItem, pages: [[ScoreChord]], corrected: Date?) {
        var saved = ScoreEditStore.load(item.id) ?? .init(pages: pages, edited: true, version: ScoreRecognition.version)
        saved.pages = pages
        saved.edited = true
        saved.correctedAt = corrected
        // The room's corrections: bringing the same file in again must not
        // undo them (LocalScores.add(pdf:)).
        saved.imported = nil
        ScoreEditStore.write(saved, for: item.id)
        if states[item.id]?.isReady == true { adopt(item, pages: pages) }
    }

    /// Another device's chart, whole: its chords and lyric fixes.
    private func takeChords(_ item: ScoreStandItem, pages: [[ScoreChord]], lyrics: [LyricFix], corrected: Date?,
                            root: Int?) {
        // Every stand with a reading answers a 「want」, the first one was
        // taken and the rest dropped, none of it by date: a reading never
        // corrected wiped a fix made here or taken a moment ago (audit,
        // 2026-11-14). Only a chart at least as recently corrected is taken.
        let theirs = corrected ?? .distantPast
        if let taken = tookChords[item.id], Date().timeIntervalSince(taken.at) < 2,
           theirs <= (taken.corrected ?? .distantPast) { return }
        if let mine = ScoreEditStore.load(item.id), mine.edited, let mineAt = mine.correctedAt, theirs < mineAt { return }
        keep(item, pages: pages, corrected: corrected)
        if let root {
            // Mid-song, the key a teammate's reading gives is not a step on
            // its own: it waits for 연주 to end.
            if performing { heldRoots[item.id] = (item, root) } else { useRoot(item, root) }
        }
        takeLyricFixes(item, lyrics)
        tookChords[item.id] = (Date(), corrected)
        waitingForRoom.remove(item.id)
    }
    private var tookChords: [String: (at: Date, corrected: Date?)] = [:]
    private var waitingForRoom: Set<String> = []

    /// Asks the room for a chart's chords; reads them here only if nobody
    /// answers within two seconds — and not in 연주 모드, where a chart turned
    /// to mid-song must not stop for seconds of reading.
    private func askRoom(_ item: ScoreStandItem) {
        guard !waitingForRoom.contains(item.id) else { return }
        waitingForRoom.insert(item.id)
        send(.want, item)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.waitingForRoom.remove(item.id) != nil,
                  self.states[item.id]?.isRead != true, !self.performing else { return }
            await self.ensureRead(item)
        }
    }

    /// 연주 모드 is on: nothing is read that was not asked for. What the
    /// room sent meanwhile that would read a 코드표 again or move the key
    /// waits for 연주 to end.
    var performing = false {
        didSet { if oldValue, !performing { settleAfterPerforming() } }
    }
    /// 코드표 shown while 연주 went on, out of date by a teammate's fix.
    private var staleCharts: Set<String> = []
    /// A key the room worked out for a chart, held while 연주 goes on.
    private var heldRoots: [String: (item: ScoreStandItem, root: Int)] = [:]

    /// A chart's 코드표 made again — later, in 연주 모드: a teammate's fix
    /// mid-song turned the 코드표 into 「읽는 중」 for seconds (audit,
    /// 2026-11-15). The old one stays on screen until 연주 ends.
    private func refreshChart(_ item: ScoreStandItem) {
        if performing, charts[item.id] != nil {
            staleCharts.insert(item.id)
        } else {
            charts[item.id] = nil
        }
    }

    private func settleAfterPerforming() {
        for id in staleCharts { charts[id] = nil }
        staleCharts = []
        for (_, held) in heldRoots { useRoot(held.item, held.root) }
        heldRoots = [:]
    }

    /// The chords for a dark page with 가사 외 흐리게: the room's reading
    /// if there is a room, else this device's — unless 연주 모드 is on.
    func readForDarkPage(_ item: ScoreStandItem) async {
        guard let state = states[item.id], state.isReady, !state.isRead, !state.isReading, !performing else { return }
        if RehearsalLink.shared.peers.isEmpty { await ensureRead(item) } else { askRoom(item) }
    }

    private func send(_ kind: RehearsalLink.Message.Kind, _ item: ScoreStandItem, xfdf: String? = nil,
                      digest: String? = nil, corrected: Date? = nil, root: Int? = nil, to: String? = nil) {
        RehearsalLink.shared.send(.init(kind: kind, fileId: item.attachment.fileId,
                                        key: SharedEdits.key(pages: item.pages), xfdf: xfdf, digest: digest,
                                        corrected: corrected, root: root, to: to, from: nearbyName))
    }

    /// This stand's chart as the room compares it: chords, lyric fixes and
    /// the key it is taken to be in.
    private func digest(_ item: ScoreStandItem, _ pages: [[ScoreChord]]) -> String {
        Self.digest(pages, lyrics: ScoreLyricFixStore.load(item.id)) + "k\(states[item.id]?.scoreRoot ?? -1)"
    }

    /// The room's key for a chart: the key the stand it came from takes it
    /// to be in. A key in the chart's name is the same on every stand
    /// already; a guess from its chords is not, read from another copy.
    private func useRoot(_ item: ScoreStandItem, _ root: Int) {
        update(item) { state in
            guard state.writtenKey == nil, state.scoreRoot != root else { return }
            state.estimatedRoot = root
            state.scoreRoot = root
            state.defaultShift = ScoreRecognition.shift(fromRoot: root, toKey: item.teamKey)
            state.shift = Self.savedShift(for: item.id) ?? state.defaultShift ?? 0
        }
    }

    /// A chart, as a few characters the same on every device that has it:
    /// each chord's text and place, in order, and its lyric fixes.
    static func digest(_ pages: [[ScoreChord]], lyrics: [LyricFix] = []) -> String {
        let chords: [String] = pages.enumerated().map { page, chords in
            chords.map { chord -> String in
                let at = chord.placed
                return "\(page):\(chord.original)@\(Int(at.midX * 200)),\(Int(at.midY * 200))"
            }.sorted().joined(separator: ";")
        }
        let words: [String] = lyrics.map { fix in
            if let page = fix.page, let box = fix.box {
                return "p\(page)@\(Int(box.midX * 200)),\(Int(box.midY * 200))=\(fix.to)"
            }
            return "\(fix.system).\(fix.bar).\(fix.cell).\(fix.verse)=\(fix.to)"
        }.sorted()
        let text = chords.joined(separator: "|") + "#" + words.joined(separator: ";")
        return SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Which page of the file each page of the chart is, and its size in
    /// points — where XFDF puts a chord for any PDF reader.
    private func placement(_ item: ScoreStandItem, count: Int) -> (pdfPages: [Int], sizes: [CGSize]) {
        (item.pages ?? Array(0..<count), states[item.id]?.pages.map(\.pointSize) ?? [])
    }

    /// Set by the view: the team, for who this member is.
    weak var team: TeamStore?
    /// Charts being read again on request (다시 읽기).
    private var rereading: Set<String> = []
    /// A line for the header: what just came from the room.
    @Published var shareStatus: [String: String] = [:]

    /// A teammate's fix arriving, said and then gone: the line stayed, and
    /// on a phone the header grew by it and the page moved down mid-song.
    private func sayForAWhile(_ text: String, for id: String) {
        shareStatus[id] = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.shareStatus[id] == text { self?.shareStatus[id] = nil }
        }
    }

    private var knownItems: [String: ScoreStandItem] = [:]

    /// Chords from the room, on the chart on screen.
    ///
    /// The chart's key is worked out once, when its chords are first had —
    /// not again on every change: a chord taken off on one stand moved the
    /// guess on the stands that heard it, and they transposed by another
    /// step than the stand that made the change, showing other chords.
    private func adopt(_ item: ScoreStandItem, pages: [[ScoreChord]]) {
        guard var state = states[item.id], state.pages.count == pages.count else { return }
        let first = !state.isRead
        // Not read here yet, in 연주 모드: it stays as printed. Taken on
        // screen, it went to the team's key mid-song, and to its 코드표.
        // The chords are kept (keep) and are there when the key is asked.
        if first, performing { return }
        for index in pages.indices { state.pages[index].chords = pages[index] }
        state.isEdited = true
        state.isRead = true
        if first { applyKeys(&state, item) }
        states[item.id] = state
        Self.cache[item.id] = state
        refreshChart(item)
        // ↩ went back to a chart from before a teammate's fix, and sent
        // that to the room — undoing their fix everywhere.
        history[item.id] = nil
    }

    private func update(_ item: ScoreStandItem, _ change: (inout State) -> Void) {
        guard var state = states[item.id] else { return }
        change(&state)
        states[item.id] = state
        Self.cache[item.id] = state
    }

    // MARK: Export

    /// "주님 뜻대로 (A).pdf" — named for the key it is now in.
    func fileName(_ item: ScoreStandItem) -> String {
        let state = states[item.id]
        // The song as sung — not the upload's 「[새찬송가 546장] … | 팀」 —
        // and a file's name without its own extension.
        let base = (item.song.isEmpty ? (item.attachment.name as NSString).deletingPathExtension
                                      : PlanSongTitle.split(item.song).title)
            .replacingOccurrences(of: "/", with: "-")
        guard let state, let root = state.targetRoot else { return "\(base).pdf" }
        let key = Self.name(root, flats: state.useFlats)
        return "\(base) (\(key)).pdf"
    }

    private func pdf(_ item: ScoreStandItem, caption: String? = nil, notice: String? = nil) async -> Data? {
        guard let state = states[item.id] else { return nil }
        let pages = exportPages(item, state)
        let shift = state.showsOriginal ? 0 : state.shift
        let flats: Bool? = state.useFlats
        let scale = chordScale(item)
        return await Task.detached(priority: .userInitiated) {
            ScoreTransposer.transposed(pages: pages, by: shift, useFlats: flats, scale: scale,
                                       caption: caption, notice: notice)
        }.value
    }

    /// The chart as it is on the stand — key, corrections — into Photos,
    /// a page an image.
    func saveToPhotos(_ item: ScoreStandItem) async {
        guard let state = states[item.id] else { return }
        isExporting = true
        defer { isExporting = false }
        let pages = exportPages(item, state)
        let shift = state.showsOriginal ? 0 : state.shift
        let flats: Bool? = state.useFlats
        let scale = chordScale(item)
        let images = await Task.detached(priority: .userInitiated) {
            ScoreTransposer.images(pages: pages, by: shift, useFlats: flats, scale: scale)
        }.value
        switch await PHPhotoLibrary.requestAuthorization(for: .addOnly) {
        case .authorized, .limited: break
        default:
            note = "사진에 저장하려면 설정 > SolaPraise > 사진에서 「사진 추가」를 허용하세요."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for image in images { PHAssetChangeRequest.creationRequestForAsset(from: image) }
            }
            note = images.count == 1 ? "사진에 저장했습니다." : "사진에 \(images.count)장 저장했습니다."
        } catch {
            note = "사진에 저장하지 못했습니다."
        }
    }

    /// The chart as it is on the stand, as a PDF into Files — where to, the
    /// person chooses.
    func saveToFiles(_ item: ScoreStandItem, notice: String? = nil) async {
        isExporting = true
        defer { isExporting = false }
        guard let data = await pdf(item, notice: notice) else {
            note = "PDF를 만들지 못했습니다."
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName(item))
        do {
            try data.write(to: url, options: .atomic)
            SharePresenter.exportToFiles(url)
        } catch {
            note = "PDF를 저장하지 못했습니다."
        }
    }

    func exportPDF(_ item: ScoreStandItem, notice: String? = nil) async {
        isExporting = true
        defer { isExporting = false }
        guard let data = await pdf(item, notice: notice) else {
            note = "PDF를 만들지 못했습니다."
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName(item))
        do {
            try data.write(to: url, options: .atomic)
            export = ExportFile(url: url)
        } catch {
            note = "PDF를 저장하지 못했습니다."
        }
    }

    // MARK: For other devices and apps

    /// 교정본: the chart's own file, its corrections laid on as standard PDF
    /// annotations — FreeText, a white box with the chord — so any PDF app,
    /// on any phone, shows them; and hides them, in those that can. In the
    /// chart's own key: the printed chords under them are that key.
    func exportAnnotated(_ item: ScoreStandItem) async {
        isExporting = true
        defer { isExporting = false }
        guard let state = states[item.id], let data = ScoreFileCache.load(item.attachment.fileId) else {
            note = "악보 파일이 이 기기에 아직 없습니다. 악보를 한 번 연 뒤 다시 해 보세요."
            return
        }
        let source: PDFDocument
        if let pdf = PDFDocument(data: data) {
            source = pdf
        } else if let image = UIImage(data: data), let page = PDFPage(image: image) {
            source = PDFDocument()
            source.insert(page, at: 0)
        } else {
            note = "이 파일로는 교정본을 만들 수 없습니다."
            return
        }
        let wanted = item.pages ?? Array(0..<source.pageCount)
        let out = PDFDocument()
        // Where it came from goes with it: brought into 작업실 elsewhere, it
        // replaces that device's copy, and its corrections find their page.
        if let stamp = ChartAnnotations.stamp(of: source) { ChartAnnotations.stamp(out, stamp) }
        for (part, index) in wanted.enumerated() {
            guard let page = source.page(at: index)?.copy() as? PDFPage else { continue }
            ChartAnnotations.clear(page)
            let bounds = page.bounds(for: .mediaBox)
            let chords = state.pages.indices.contains(part) ? state.pages[part].chords : []
            // Corrections shown over the printed chords; the rest of the
            // reading hidden, so this app opens the file already read.
            for chord in chords {
                let changed = chord.userAdded || chord.corrected == true || chord.offset != .zero
                let mark = ChartAnnotations.Chord(text: chord.original, box: chord.placed, corrected: changed)
                guard changed else {
                    page.addAnnotation(ChartAnnotations.hidden(mark, in: bounds))
                    continue
                }
                let annotation = ChartAnnotations.shown(mark, in: bounds)
                annotation.font = UIFont.boldSystemFont(ofSize: max(6, annotation.bounds.height * 0.75))
                annotation.fontColor = .black
                annotation.color = .white
                annotation.alignment = .center
                page.addAnnotation(annotation)
            }
            // The marks drawn by hand, as ink annotations — one width a
            // stroke, which is what a PDF's ink can say.
            let layers = inkLayers(item)
            let strokes = layers.strokes(page: part)
            for stroke in strokes where stroke.points.count > 1 {
                let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
                let path = UIBezierPath()
                func at(_ point: CGPoint) -> CGPoint {
                    CGPoint(x: point.x * bounds.width, y: bounds.height - point.y * bounds.height)
                }
                path.move(to: at(stroke.points[0]))
                for point in stroke.points.dropFirst() { path.addLine(to: at(point)) }
                annotation.add(path)
                annotation.color = InkBridge.color(stroke.color).withAlphaComponent(stroke.opacity)
                let border = PDFBorder()
                border.lineWidth = max(1, stroke.width * bounds.width)
                annotation.border = border
                annotation.userName = "SolaPraise"
                page.addAnnotation(annotation)
            }
            out.insert(page, at: out.pageCount)
        }
        guard let pdf = out.dataRepresentation() else {
            note = "교정본을 만들지 못했습니다."
            return
        }
        share(pdf, named: baseName(item) + " (교정본).pdf")
    }

    /// The corrections alone, as XFDF — the file PDF apps import onto their
    /// own copy of the chart.
    func exportXFDF(_ item: ScoreStandItem) async {
        guard let pages = readChords(item) else {
            note = "코드를 읽은 뒤에 내보낼 수 있습니다."
            return
        }
        let (pdfPages, sizes) = placement(item, count: pages.count)
        var document = CorrectionsBody.document(pages, lyrics: ScoreLyricFixStore.load(item.id))
        document.inks = inkLayers(item).strokes()
        let xml = XFDF.encode(document, pdfPages: pdfPages, sizes: sizes)
        share(Data(xml.utf8), named: baseName(item) + ".xfdf")
    }

    /// The 코드표 as a ChordPro file, in the key on screen — what chord apps
    /// on any phone open, transpose and print.
    func exportChordPro(_ item: ScoreStandItem) async {
        isExporting = true
        defer { isExporting = false }
        if charts[item.id] == nil { await loadChart(item) }
        guard let systems = charts[item.id], !systems.isEmpty, let state = states[item.id] else {
            note = "코드표를 만들 수 없는 악보입니다."
            return
        }
        let text = ChordProSheet.text(chordPro(item, systems: systems, state: state))
        share(Data(text.utf8), named: baseName(item) + ".chordpro")
    }

    /// The 코드표 as ChordPro sees it, in the key on screen.
    func chordPro(_ item: ScoreStandItem, systems: [ScoreChart.System], state: State) -> ChordProSheet.Song {
        let originals = Dictionary(state.pages.flatMap(\.chords).map { ($0.id, $0.original) }, uniquingKeysWith: { a, _ in a })
        let shift = state.showsOriginal ? 0 : state.shift
        let flats = state.useFlats
        let key = state.targetRoot.map { Self.name($0, flats: flats) }
        // Kept: the stand asks again each time it is redrawn, and each time
        // the words were spaced anew (LyricSpacing), on the main thread.
        let made = ChordProMade(systems: systems, originals: originals, shift: shift, flats: flats, key: key, song: item.song)
        if let kept = chordProKept[item.id], kept.made == made { return kept.sheet }
        let sheet = ChordProSheet.song(systems: systems,
                                       chord: { id in originals[id].map { ScoreTransposer.symbol($0, by: shift, useFlats: flats) ?? $0 } },
                                       title: item.song.isEmpty ? nil : PlanSongTitle.split(item.song).title,
                                       key: key)
        chordProKept[item.id] = (made, sheet)
        return sheet
    }

    /// What a chart's chord sheet was made from.
    private struct ChordProMade: Equatable {
        var systems: [ScoreChart.System]
        var originals: [UUID: String]
        var shift: Int
        var flats: Bool
        var key: String?
        var song: String
    }
    private var chordProKept: [String: (made: ChordProMade, sheet: ChordProSheet.Song)] = [:]

    private func baseName(_ item: ScoreStandItem) -> String {
        (item.song.isEmpty ? (item.attachment.name as NSString).deletingPathExtension : PlanSongTitle.split(item.song).title)
            .replacingOccurrences(of: "/", with: "-")
    }

    private func share(_ data: Data, named name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            export = ExportFile(url: url)
        } catch {
            note = "파일을 만들지 못했습니다."
        }
    }

    /// Every song in the set, each in the key it is shown in, as ONE PDF
    /// in 순서 order — for printing the whole 콘티, or sending it ahead.
    ///
    /// A song not opened yet is read first, so this can take a few seconds
    /// a song on a set nobody has paged through. A song whose file cannot
    /// be read is left out and named, rather than failing the whole file.
    /// - upload: a new 콘티 version is put up for the team first; what
    ///   happened is said, and the share sheet follows.
    func exportSet(_ items: [ScoreStandItem], title: String?, fileName: String? = nil,
                   captions: [String: String] = [:], notices: [String: String] = [:],
                   upload: ((Data, String) async -> String)? = nil) async {
        isExporting = true
        defer { isExporting = false }
        let combined = PDFDocument()
        var skipped: [String] = []
        for item in items {
            await load(item)
            // Another load of the same song may be running — the one the
            // stand started for the page on screen. Wait for it.
            var waited = 0
            while states[item.id]?.isReady != true, states[item.id]?.failure == nil, waited < 600 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            // Read, as the 콘티 put up was: an unread chart has no key to
            // move from, and went into the PDF in its printed key while the
            // 콘티 said the team's (audit, 2026-11-14).
            await ensureRead(item)
            guard let data = await pdf(item, caption: captions[item.song], notice: notices[item.song]),
                  let document = PDFDocument(data: data) else {
                skipped.append(item.song.isEmpty ? item.attachment.name : item.song)
                continue
            }
            for index in 0..<document.pageCount {
                if let page = document.page(at: index) { combined.insert(page, at: combined.pageCount) }
            }
        }
        // Marked as the app's own, so no device takes it back as charts.
        combined.documentAttributes = [PDFDocumentAttribute.creatorAttribute: ContiPages.creator,
                                       PDFDocumentAttribute.titleAttribute: title ?? "콘티"]
        guard combined.pageCount > 0, let data = combined.dataRepresentation() else {
            note = "PDF를 만들지 못했습니다."
            return
        }
        let base = (title?.isEmpty == false ? title! : "콘티").replacingOccurrences(of: "/", with: "-")
        // As the 콘티 folder names its files, a version up, when given — to
        // save straight into that folder from the share sheet.
        let file = fileName.map { $0.replacingOccurrences(of: "/", with: "-") + ".pdf" } ?? "\(base) 악보.pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(file)
        do {
            try data.write(to: url, options: .atomic)
            if let upload, fileName != nil {
                let said = await upload(data, file)
                pendingExport = ExportFile(url: url)
                note = skipped.isEmpty ? said : said + "\n열 수 없는 악보는 빠졌습니다: \(skipped.joined(separator: ", "))"
            } else if skipped.isEmpty {
                export = ExportFile(url: url)
            } else {
                // An alert and the share sheet cannot both be up: say what
                // is missing first, and share when it is dismissed.
                pendingExport = ExportFile(url: url)
                note = "열 수 없는 악보는 빠졌습니다: \(skipped.joined(separator: ", "))"
            }
        } catch {
            note = "PDF를 저장하지 못했습니다."
        }
    }

    // MARK: Remembered shift

    private static func savedShift(for id: String) -> Int? {
        UserDefaults.standard.object(forKey: "score.shift.\(id)") as? Int
    }

    private static func saveShift(_ shift: Int?, for id: String) {
        UserDefaults.standard.set(shift, forKey: "score.shift.\(id)")
    }

    /// On 원본 on this device: played from the print.
    static func playsOriginal(_ item: ScoreStandItem) -> Bool { savedOriginal(for: item.id) }

    private static func savedOriginal(for id: String) -> Bool {
        UserDefaults.standard.bool(forKey: "score.original.\(id)")
    }

    private static func saveOriginal(_ on: Bool, for id: String) {
        UserDefaults.standard.set(on ? true : nil, forKey: "score.original.\(id)")
    }

    /// The key the chart is shown in now, written the way a player reads
    /// it: 「A♭」, not 「Ab」.
    static func keyName(_ state: State) -> String? {
        guard let root = state.targetRoot else { return nil }
        let name = Self.name(root, flats: state.useFlats)
        guard name.count == 2 else { return name }
        return String(name.prefix(1)) + (name.hasSuffix("b") ? "♭" : "♯")
    }

    static func name(_ root: Int, flats: Bool) -> String {
        let sharps = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]
        let flatNames = ["C","Db","D","Eb","E","F","Gb","G","Ab","A","Bb","B"]
        return (flats ? flatNames : sharps)[((root % 12) + 12) % 12]
    }
}

/// UIActivityViewController, for handing the PDF to Files, AirDrop, Mail or
/// a print dialog — wherever a team actually keeps its charts.
/// A chart's chords as last read or corrected, kept on this device per
/// attachment — so a chart opens without being read again, and a chart
/// corrected once stays corrected.
/// Each 코드표 as read, on this device only — never shared or uploaded:
/// it holds the song's words.
enum ScoreChartStore {
    private struct Saved: Codable {
        let signature: String
        let systems: [ScoreChart.System]
    }

    /// The readers' versions and every chord's id and place: what the
    /// reading depends on besides the page itself, which a file id fixes.
    static func signature(_ pages: [[ScoreChart.ChordMark]]) -> String {
        "\(ScoreChart.version).\(ScoreRecognition.version)|" + pages.map { marks in
            marks.map { "\($0.id.uuidString)@\(Int($0.box.minX * 10000)),\(Int($0.box.minY * 10000))" }
                .joined(separator: ",")
        }.joined(separator: "|")
    }

    private static var folder: URL? {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let url = base?.appendingPathComponent("ScoreCharts", isDirectory: true)
        if let url { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    static func load(_ id: String, signature: String) -> [ScoreChart.System]? {
        guard let url = ScoreEditStore.file(id, in: folder), let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.signature == signature else { return nil }
        return saved.systems
    }

    static func save(_ systems: [ScoreChart.System], for id: String, signature: String) {
        guard let url = ScoreEditStore.file(id, in: folder),
              let data = try? JSONEncoder().encode(Saved(signature: signature, systems: systems)) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Lyrics corrected by hand — on the 코드표, and on the page in 가사 고치기
/// (LyricFixes) — on this device, or taken from the room or a 콘티.
enum ScoreLyricFixStore {
    private static var folder: URL? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let url = base?.appendingPathComponent("ScoreLyricFixes", isDirectory: true)
        if let url { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    static func load(_ id: String) -> [LyricFix] {
        guard let url = ScoreEditStore.file(id, in: folder), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LyricFix].self, from: data)) ?? []
    }

    static func save(_ fixes: [LyricFix], for id: String) {
        guard let url = ScoreEditStore.file(id, in: folder) else { return }
        if fixes.isEmpty { try? FileManager.default.removeItem(at: url); return }
        if let data = try? JSONEncoder().encode(fixes) { try? data.write(to: url, options: .atomic) }
    }

    /// The list last shared with the room or taken from it: what the room's
    /// next list is merged against (LyricFixes.merged). Nil before any.
    static func base(_ id: String) -> [LyricFix]? {
        guard let url = ScoreEditStore.file(id + "~base", in: folder), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([LyricFix].self, from: data)
    }

    static func setBase(_ fixes: [LyricFix], for id: String) {
        guard let url = ScoreEditStore.file(id + "~base", in: folder),
              let data = try? JSONEncoder().encode(fixes) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Chords taken off a chart by hand on this device, to put back later.
enum ScoreRemovedStore {
    private static var folder: URL? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let url = base?.appendingPathComponent("ScoreRemoved", isDirectory: true)
        if let url { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    static func load(_ id: String) -> [[ScoreChord]] {
        guard let url = ScoreEditStore.file(id, in: folder), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([[ScoreChord]].self, from: data)) ?? []
    }

    static func save(_ pages: [[ScoreChord]], for id: String) {
        guard let url = ScoreEditStore.file(id, in: folder) else { return }
        if pages.allSatisfy(\.isEmpty) { try? FileManager.default.removeItem(at: url); return }
        if let data = try? JSONEncoder().encode(pages) { try? data.write(to: url, options: .atomic) }
    }

    static func remove(_ id: String) {
        if let url = ScoreEditStore.file(id, in: folder) { try? FileManager.default.removeItem(at: url) }
    }
}

enum ScoreEditStore {
    struct Saved: Codable {
        var pages: [[ScoreChord]]
        /// Changed by hand, as opposed to only recognised.
        var edited: Bool
        /// ScoreRecognition.version that read it; nil before versions.
        var version: Int?
        /// Its corrected chords carry ScoreChord.corrected. Nil for edits
        /// kept before the mark existed, or received from a teammate's
        /// older app — marked once, by reading the page again.
        var marksCorrections: Bool? = nil
        /// When it was last corrected by hand, here or on a stand in the
        /// room: of two charts of one song, the later is the room's.
        var correctedAt: Date? = nil
        /// Brought in with the chart — an answer key's chords, or a chart
        /// exported from another device (ChartAnnotations). Kept through a
        /// new recogniser, like a correction: it was never this app's guess.
        var imported: Bool? = nil
    }

    private static var folder: URL? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let url = base?.appendingPathComponent("ScoreEdits", isDirectory: true)
        if let url { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    static func file(_ id: String, in folder: URL?) -> URL? {
        let safe = id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        return folder?.appendingPathComponent(safe + ".json")
    }

    static func load(_ id: String) -> Saved? {
        guard let url = file(id, in: folder), let data = try? Data(contentsOf: url) else { return nil }
        if let saved = try? JSONDecoder().decode(Saved.self, from: data) { return saved }
        // The first format held only hand-edited pages.
        return (try? JSONDecoder().decode([[ScoreChord]].self, from: data)).map { Saved(pages: $0, edited: true, version: nil) }
    }

    static func save(_ pages: [[ScoreChord]], edited: Bool, for id: String, correctedAt: Date? = nil) {
        write(Saved(pages: pages, edited: edited, version: ScoreRecognition.version,
                    marksCorrections: true, correctedAt: correctedAt), for: id)
    }

    static func write(_ saved: Saved, for id: String) {
        guard let url = file(id, in: folder), let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func remove(_ id: String) {
        if let url = file(id, in: folder) { try? FileManager.default.removeItem(at: url) }
    }
}

/// The chart files themselves, in Caches: the system may clear them when
/// space is short, which costs only a download.
enum ScoreFileCache {
    private static var folder: URL? {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let url = base?.appendingPathComponent("Scores", isDirectory: true)
        if let url { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    static func load(_ id: String) -> Data? {
        ScoreEditStore.file(id, in: folder).flatMap { try? Data(contentsOf: $0) }
    }

    static func save(_ data: Data, for id: String) {
        guard let url = ScoreEditStore.file(id, in: folder) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func has(_ id: String) -> Bool {
        ScoreEditStore.file(id, in: folder).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// A chart replaced on this device: the next opening takes the new file.
    static func remove(_ id: String) {
        if let url = ScoreEditStore.file(id, in: folder) { try? FileManager.default.removeItem(at: url) }
    }

    /// A chart, not what Drive sends in its place for a file not shared by
    /// link — a sign-in page: a PDF, or a picture.
    static func isChart(_ data: Data) -> Bool {
        data.prefix(4) == Data("%PDF".utf8) || UIImage(data: data) != nil
    }
}

/// The key each chart was last shown in, by Drive file id, for the 예배표.
enum ScoreKeyStore {
    private static let key = "score.keys"

    static func key(for fileId: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[fileId]
    }

    static func set(_ value: String?, for fileId: String) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        all[fileId] = value
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// 「근처 3명」: the stands in the room that a fix reaches at once.
private struct NearbyBadge: View {
    /// In the title row (wide screens), or as a line under it (a phone,
    /// whose title row the song's name already fills).
    let inRow: Bool
    @ObservedObject private var link = RehearsalLink.shared
    @ObservedObject private var remote = FirebaseRelay.shared
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        if link.peers.isEmpty, link.roomFull, inRow == (width != .compact) {
            // Eight stands already: this one is not let in, and says why.
            Label("근처 방이 가득 찼습니다 (최대 \(RehearsalLink.roomSize)대)", systemImage: "person.3.fill")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(Color.orange.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.white)
                .lineLimit(1)
        } else if !link.peers.isEmpty, inRow == (width != .compact) {
            // Short on a phone too: 따라가기 shares its line.
            Label("근처 \(link.peers.count)명",
                  systemImage: "dot.radiowaves.left.and.right")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(Color.green.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.white)
                .lineLimit(1)
                // Whole, always: a long song name or leader's name gives way.
                .fixedSize()
                .accessibilityLabel("근처 팀원 \(link.peers.count)명과 바로 연결됨: \(link.peers.joined(separator: ", "))")
        } else if remote.live, inRow == (width != .compact) {
            // Nobody nearby, but fixes still reach the team's stands elsewhere.
            Label("원격 연결", systemImage: "icloud")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(Color.blue.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel("다른 곳의 팀원 악보와 연결됨: 고친 코드가 바로 갑니다")
        }
    }
}

/// A page of the stand as one screen, on an iPad: the whole page fitted
/// into what the scroll shows, centred, with a little room around it.
private struct ScreenPage: ViewModifier {
    let on: Bool
    /// Zoomed, the page is the screen times the zoom: the same layout,
    /// larger, scrolled both ways.
    var zoom: CGFloat = 1
    var screen: CGSize = .zero

    func body(content: Content) -> some View {
        if on, zoom > 1 {
            content
                .padding(8)
                .frame(width: screen.width * zoom, height: screen.height * zoom)
        } else if on {
            content
                .padding(8)
                .containerRelativeFrame([.horizontal, .vertical])
        } else {
            content
        }
    }
}

/// The key card of a swipe in 연주 모드 (`keyCard`): the key, and which
/// way it is stepping — the arrow lit once the swipe has gone far enough.
struct KeyCard: Equatable {
    var name: String
    var step: Int
    /// Taken: the finger has lifted and the key stepped.
    var done = false
}

private struct KeyCardView: View {
    let card: KeyCard

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: "chevron.up")
                .opacity(card.step > 0 ? 1 : 0.25)
            Text(card.name)
                .font(.system(size: 64, weight: .bold))
                .contentTransition(.numericText(value: Double(card.step)))
            Image(systemName: "chevron.down")
                .opacity(card.step < 0 ? 1 : 0.25)
        }
        .font(.system(size: 22, weight: .bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 28).padding(.vertical, 12)
        // Lighter than a dark page, so it reads as a card over it.
        .background(Color(white: 0.2).opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

/// ▲ key ▼, small in a corner in 연주 모드: a song that steps up for its
/// last chorus is stepped up there and then, the bars left away. Faint, so
/// it is not read as part of the page.
private struct KeyNudge: View {
    @ObservedObject var model: ScoreStandModel
    let item: ScoreStandItem

    var body: some View {
        let state = model.states[item.id]
        VStack(spacing: 2) {
            Button { model.step(item, 1) } label: {
                Image(systemName: "chevron.up").frame(width: 44, height: 36)
            }
            .accessibilityLabel("키 반음 올리기")
            Text(state?.targetRoot.map { ScoreStandModel.name($0, flats: state?.useFlats ?? false) } ?? "–")
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .accessibilityHidden(true)
            Button { model.step(item, -1) } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 36)
            }
            .accessibilityLabel("키 반음 내리기")
        }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        .opacity(0.75)
    }
}

/// 세션 리더 하기 · 세션 리더 (나) · ○○ 따라가는 중: who the room turns
/// with. Anyone in the room can lead — whoever turns the pages for the
/// band, not only the worship leader.
private struct LeadControl: View {
    @ObservedObject var model: ScoreStandModel
    @ObservedObject private var link = RehearsalLink.shared
    @Environment(\.horizontalSizeClass) private var width
    let inRow: Bool
    let following: Bool
    /// The leader's song is in this stand's list.
    let available: Bool
    let onLead: () -> Void
    let onFollow: (Bool) -> Void

    var body: some View {
        if !link.peers.isEmpty, inRow == (width != .compact) {
            Button(action: tap) {
                Label(title, systemImage: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(tint.opacity(active ? 0.45 : 0.2), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(model.lead != nil && !available)
            .fixedSize(horizontal: !inRow ? false : true, vertical: false)
            .accessibilityHint(hint)
        }
    }

    private var title: String {
        if model.leading { return "세션 리더 (나)" }
        guard let lead = model.lead else { return "세션 리더 하기" }
        if !available { return "\(lead.name): 목록에 없는 곡" }
        return following ? "\(lead.name) 따라가는 중" : "\(lead.name) 따라가기"
    }

    private var symbol: String {
        if model.leading { return "music.mic" }
        if model.lead != nil { return following ? "figure.walk.motion" : "figure.walk" }
        return "music.mic"
    }

    private var active: Bool { model.leading || (model.lead != nil && following) }
    private var tint: Color { model.leading ? .accentColor : model.lead != nil ? .blue : .white }

    private var hint: String {
        if model.leading { return "세션 리더 끝내기" }
        if model.lead != nil { return following ? "따라가기 멈추기" : "세션 리더가 보는 곡과 페이지로 가기" }
        return "근처 팀원 모두가 이 기기의 곡과 페이지를 따라오게 하기 — 누구든 리더가 될 수 있습니다"
    }

    private func tap() {
        if model.leading { model.stopLeading() }
        else if model.lead != nil { onFollow(!following) }
        else { onLead() }
    }
}

/// One page's drawing: the team's and this member's own, as their
/// PencilKit drew them.
struct PageInk {
    /// Others' pages, heard from the room.
    var othersRich: [RichPage] = []
    var mineDrawing: RichPage? = nil
}

/// A part of the stand built in a body of its own.
///
/// WHY: SwiftUI builds a view's body as one value, every nested stack and
/// modifier inside it; on a Debug build each level keeps its share on the
/// thread's stack. The stand — header, pages, bar, menus — built as one
/// came to most of the main thread's 1 MB, and opened from 작업실 it ran
/// out and the app quit. A part built here is built when SwiftUI comes to
/// it, apart from its parent, not inside it.
private struct Built<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// A button's face on the stand's bar.
private func standPill<V: View>(_ content: V, active: Bool = false, wide: Bool = false) -> some View {
    content
        .font(.system(size: 18, weight: .semibold))
        .frame(width: wide ? 60 : 44, height: 40)
        .background(active ? Color.accentColor.opacity(0.5) : Color.white.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10))
}

/// 저장·공유: the end of the stand's bar.

/// No 「조옮김한 악보를 드라이브에 첨부」: a chart the app has drawn on is
/// its output, and attached to the song it became a version of it — read
/// and drawn over again. A transposed chart goes out as a PDF (공유 · 파일에
/// 저장) or in a new 콘티.
private struct StandShareMenu: View {
    @ObservedObject var model: ScoreStandModel
    let item: ScoreStandItem
    let isReady: Bool
    let notice: String?
    /// 진행 on the stand and in these PDFs, where a song has one.
    let showsForm: Binding<Bool>?
    /// The whole 콘티 as one file, when there is more than one song.
    let setLabel: String?
    let exportSet: () async -> Void
    var setForm: (() -> Void)?
    var hasForm = false

    var body: some View {
        // One song, or the whole 콘티 as one file — to share, or keep in
        // Files: the share sheet offers both.
        let shareLabel = standPill(model.isExporting ? AnyView(ProgressView().tint(.white))
                                                     : AnyView(Image(systemName: "square.and.arrow.up")))
        // As it is on the stand — the key, every correction — kept where
        // the person wants it: Photos a page an image, Files a PDF.
        Menu {
            Section(item.song.isEmpty ? "현재 악보" : PlanSongTitle.split(item.song).title) {
                Button { Task { await model.saveToPhotos(item) } } label: {
                    Label("사진에 저장", systemImage: "photo.on.rectangle")
                }
                Button { Task { await model.saveToFiles(item, notice: notice) } } label: {
                    Label("파일에 저장", systemImage: "folder")
                }
                Button { Task { await model.exportPDF(item, notice: notice) } } label: {
                    Label("공유…", systemImage: "square.and.arrow.up")
                }
            }
            // For phones without this app, and other chord and PDF apps.
            Section("다른 기기·앱에서 보기") {
                Button { Task { await model.exportAnnotated(item) } } label: {
                    Label("교정본 PDF — 원래 키, 고친 코드는 주석", systemImage: "doc.richtext")
                }
                if ScoreStandView.chartEnabled {
                    Button { Task { await model.exportChordPro(item) } } label: {
                        Label("코드표 ChordPro — 지금 키", systemImage: "music.note.list")
                    }
                }
                Button { Task { await model.exportXFDF(item) } } label: {
                    Label("교정 XFDF — PDF 앱에서 가져오기", systemImage: "doc.badge.gearshape")
                }
            }
            // The page as it is will do: unread, it is the chart as printed.
            .disabled(!isReady)

            if let setLabel {
                Button { Task { await exportSet() } } label: {
                    Label(setLabel, systemImage: "doc.on.doc")
                }
            }
            if let setForm {
                Section("이 곡") {
                    Button(action: setForm) {
                        Label(hasForm ? "진행 고치기 · 녹음에서 제안" : "진행 정하기 · 녹음에서 제안", systemImage: "list.number")
                    }
                }
            }
            if let showsForm {
                Section("이 기기") {
                    Toggle(isOn: showsForm) {
                        Label("진행 보이기 — 악보와 PDF", systemImage: "list.number")
                    }
                }
            }
        } label: { shareLabel }
        .menuOrder(.fixed)
        .disabled(model.isExporting)
        .accessibilityLabel("저장·공유")

    }
}

/// A song 곡 정보 is open for from the stand.
struct StandSong: Identifiable {
    let id: String
}

// MARK: - A 콘티 put up (ContiManifest)

/// A chart as the leader's stand had it, carried in a 콘티 put up: its
/// chords as read and corrected, and its lyric fixes.
struct ContiManifestChart: Codable {
    var pages: [[ScoreChord]]
    var lyrics: [LyricFix]
}

extension ScoreStandModel {

    /// The key a chart is played in on this device, without the stand: its
    /// printed key — from its name, else its chords — moved by the shift
    /// chosen here, else to the 순서's key. Nil until its chords are read.
    static func playedKey(_ item: ScoreStandItem) -> String? {
        guard let saved = ScoreEditStore.load(item.id) else { return nil }
        let symbols = saved.pages.flatMap { $0.map(\.original) }
        let hint = ScoreChordText.keyHint(in: item.attachment.name) ?? ScoreChordText.keyHint(in: item.song)
        guard let root = hint?.root ?? ScoreChordText.likelyRoot(of: symbols) else { return nil }
        let fallback = ScoreRecognition.shift(fromRoot: root, toKey: item.teamKey) ?? 0
        let shift = savedOriginal(for: item.id) ? 0 : (savedShift(for: item.id) ?? fallback)
        let target = ((root + shift) % 12 + 12) % 12
        let name = Self.name(target, flats: [5, 10, 3, 8, 1, 6].contains(target))
        guard name.count == 2 else { return name }
        return String(name.prefix(1)) + (name.hasSuffix("b") ? "♭" : "♯")
    }

    /// The song as it goes into a 콘티 put up from this device.
    static func manifestSong(_ item: ScoreStandItem, videoId: String?) -> ContiManifest.Song {
        let saved = ScoreEditStore.load(item.id)
        let lyrics = ScoreLyricFixStore.load(item.id)
        let chart = saved.map { ContiManifestChart(pages: $0.pages, lyrics: lyrics) }
        let text = chart.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        // A lyric corrected is a correction as a chord moved is.
        let corrected = saved?.edited == true || !lyrics.isEmpty
        return .init(title: item.song, videoId: videoId, key: playedKey(item) ?? item.teamKey,
                     fileId: item.attachment.fileId, pages: item.pages, chart: text,
                     correctedAt: corrected ? saved?.correctedAt : nil,
                     original: savedOriginal(for: item.id) ? true : nil)
    }

    /// Reads a chart's chords on this device and keeps them — before a 콘티
    /// is put up, so the team gets the leader's reading rather than each
    /// stand reading the page on its own. Pressed for, never on its own.
    static func readAndKeep(_ item: ScoreStandItem) async -> Bool {
        if ScoreEditStore.load(item.id) != nil { return true }
        var data = ScoreFileCache.load(item.attachment.fileId)
        if data == nil {
            data = try? await URLSession.shared.data(from: item.attachment.url.directDownload).0
            if let data, ScoreFileCache.isChart(data) { ScoreFileCache.save(data, for: item.attachment.fileId) }
        }
        guard let data, ScoreFileCache.isChart(data),
              let read = await ScoreTransposer.read(data: data, only: item.pages) else { return false }
        ScoreEditStore.save(read.pages.map(\.chords), edited: false, for: item.id)
        cache[item.id] = nil
        return true
    }

    /// The 콘티 put up, laid onto this device before its stand opens: each
    /// chart's reading — the leader's, unless a correction made here is
    /// later — and, the first time a version is seen, the key it gives: a
    /// key chosen here for an older version gives way to the new one.
    /// - resetKeys: every song back to the key the 콘티 put up gives it,
    ///   whatever was stepped on this device since — 예배 opens its 콘티
    ///   in the 콘티's keys, every time (user, 2026-11-20). Without it, only
    ///   a 콘티 not adopted before sets the keys.
    static func adopt(_ manifest: ContiManifest, items: [ScoreStandItem], resetKeys: Bool = false) {
        // When it was put up too: a version taken down and made again
        // under the same number is a new 콘티, its keys and 원본 to adopt.
        let key = ContiManifest.fileKey(scope: manifest.scope, version: manifest.version)
            + "@\(Int(manifest.at.timeIntervalSince1970))"
        for song in manifest.songs {
            guard let item = items.first(where: { $0.attachment.fileId == song.fileId && $0.pages == song.pages })
            else { continue }
            let mark = "conti.adopted.\(item.id)"
            if resetKeys || UserDefaults.standard.string(forKey: mark) != key {
                saveShift(nil, for: item.id)
                // Played from the print, if the leader's was.
                saveOriginal(song.original == true, for: item.id)
                // The 예배표's badge says the key the 콘티 put up gives it.
                ScoreKeyStore.set(song.key, for: item.id)
                UserDefaults.standard.set(key, forKey: mark)
                // A state kept from earlier in this launch had the old key.
                cache[item.id] = nil
            }
            guard let text = song.chart,
                  let chart = try? JSONDecoder().decode(ContiManifestChart.self, from: Data(text.utf8)) else { continue }
            let mine = ScoreEditStore.load(item.id)
            let myLyrics = ScoreLyricFixStore.load(item.id)
            // A lyric corrected here is a correction too: the chart put up
            // without it took it away each time the stand opened.
            guard ContiManifest.takesPublished(localEdited: mine?.edited == true || !myLyrics.isEmpty,
                                               localCorrectedAt: mine?.correctedAt,
                                               publishedCorrectedAt: song.correctedAt) else { continue }
            if mine?.pages == chart.pages, myLyrics == chart.lyrics { continue }
            ScoreEditStore.write(.init(pages: chart.pages, edited: song.correctedAt != nil, version: ScoreRecognition.version,
                                       marksCorrections: true, correctedAt: song.correctedAt), for: item.id)
            ScoreLyricFixStore.save(chart.lyrics, for: item.id)
            ScoreLyricFixStore.setBase(chart.lyrics, for: item.id)
            cache[item.id] = nil
        }
    }
}

private extension View {
    /// A song with no chart yet has nothing to show as printed, no key to
    /// step and nothing to edit or draw on: 원본, the key, A/A, 편집 and
    /// 그리기 are not shown on its title page. Hidden, not removed, so the
    /// bar keeps its size and the page its place; 공유 and the song arrows
    /// stay.
    func hiddenOnTitlePage(_ item: ScoreStandItem) -> some View {
        opacity(item.isBlank ? 0 : 1)
            .allowsHitTesting(!item.isBlank)
            .accessibilityHidden(item.isBlank)
    }
}
