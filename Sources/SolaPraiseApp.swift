//
//  SolaPraiseApp.swift
//  SolaPraise
//
//  App entry: SwiftData container + Google sign-in gate.
//  Structure follows PraiseTheLordApp.swift.
//

import SwiftUI
import UserNotifications
import SwiftData

#if canImport(GoogleSignIn)
import GoogleSignIn
#endif

@main
struct SolaPraiseApp: App {

    @StateObject private var auth = GoogleAuthManager()
    /// Held, not observed (`@State`, not `@StateObject`): the ledger
    /// publishes at every call to YouTube, and observed here it drew the
    /// app's root again for each — sixty-four times through one feed
    /// refresh (2026-11-27). The root shows nothing of it; the views that
    /// do observe it themselves, from the environment (Unobserved).
    @State private var quota = QuotaLedger()
    @StateObject private var daily = DailyReading()
    /// `@Kept`, not `@AppStorage`: the root was drawn again at every write
    /// to the defaults — sixty-four times through one feed refresh
    /// (KeptDefault). It still follows 설정 when the appearance is chosen.
    @Kept("app.appearance") private var appearanceRaw = AppAppearance.system.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    private let container: ModelContainer = {
        do {
            return try ModelContainer(
                for: Schema(SolaPraiseSchema.models),
                configurations: ModelConfiguration(isStoredInMemoryOnly: false)
            )
        } catch {
            // A corrupt store shouldn't brick the app — fall back to memory so
            // the user can still sign in and use the (server-backed) library.
            print("SwiftData container failed, falling back to in-memory: \(error)")
            return try! ModelContainer(
                for: Schema(SolaPraiseSchema.models),
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
        }
    }()

    /// App level on purpose: an analysis must survive the screen that
    /// started it, so you can go and listen to something while it runs.
    @StateObject private var analyzer = AudioFileAnalyzer()

    /// App level so a song survives leaving the screen that started it.
    @StateObject private var playerHost = PlayerHost()
    @StateObject private var team = TeamStore()
    @StateObject private var planning = PlanningAuth()
    /// The account that manages the church's channel, when connected.
    @StateObject private var channelManager = ChannelManagerAuth()
    /// The church account's YouTube, for the team's playlists, when connected.
    @StateObject private var churchYouTube = ChurchYouTubeAuth()
    /// App level: the morning alarm opens the app on whichever tab, and
    /// the wait for the stream must outlive any one screen.
    @StateObject private var morning = MorningPlayback()

    @Environment(\.scenePhase) private var scenePhase

    init() {
        // What the title reader knows of songs apart from a video: the
        // catalog, read the first time a title is — set before anything
        // reads one, so a title is read one way from the start.
        SongSearchSuggestions.isKnownSong = { SongCatalog.bundled?.knows($0) ?? false }
        // Thumbnails and channel art survive a relaunch: the default URL
        // cache (a few MB on disk) evicted a feed's worth within a scroll.
        URLCache.shared = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
        // Must happen during launch, before the scene is active.
        BackgroundRefresh.register(container: container)
        // Before the scene: a tapped notification can be what launches us.
        UNUserNotificationCenter.current().delegate = AppNotificationDelegate.shared
        #if DEBUG
        if DebugHarness.morningStart { MorningAlarm.requestStart() }
        AudioBenchRunner.runIfAsked()
        if DebugHarness.drainQuota {
            MainActor.assumeIsolated { QuotaLedger().debugDrain() }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .background { if MacSupport.isMac { MacWindowScale() } }
                .overlay { ToastOverlay() }
                .overlay(alignment: .top) { MorningPlaybackBanner().padding(.top, 8) }
                .animation(.default, value: morning.phase)
                .onReceive(NotificationCenter.default.publisher(for: .morningAlarmStart)) { _ in
                    startMorningIfAsked()
                }
                .environmentObject(auth)
                .environmentObject(quota)
                .environmentObject(daily)
                .environmentObject(analyzer)
                .environmentObject(playerHost)
                .environment(\.playerActions, playerHost)
                .environment(\.quotaLedger, quota)
                .environmentObject(team)
                .environmentObject(planning)
                .environmentObject(channelManager)
                .environmentObject(churchYouTube)
                .environmentObject(morning)
                .preferredColorScheme(appearance.colorScheme)
                .onAppear { recordPlays() }
                // The alarms set match the settings: an alarm left over —
                // by an earlier version, or two set at once — is cleared,
                // and one turned off stays off.
                .task {
                    #if DEBUG
                    if DebugHarness.morningSettings { return }
                    #endif
                    await MorningAlarm.reschedule()
                }
                .onOpenURL { url in
                    // A PDF shared to the app: a 콘티 for the 예배 tab.
                    if IncomingConti.shared.take(url) { return }
                    #if canImport(GoogleSignIn)
                    GIDSignIn.sharedInstance.handle(url)
                    #endif
                }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            // The alarm's button may have opened us before the scene was
            // up to hear about it.
            if phase == .active { startMorningIfAsked() }
            if phase == .background {
                BackgroundRefresh.schedule()
                // Re-arm on the way out so a changed time or a cleared
                // system queue is picked up without needing Settings.
                Task { await ReadingNotifications.schedule() }
            }
        }
    }

    /// 재생 기록: each video the player leaves is one entry, on this device
    /// only. The store is the app's, so the player is handed a way to write.
    private func recordPlays() {
        let context = container.mainContext
        playerHost.recordWatch = { video, seconds, completed in
            context.insert(WatchEvent(videoId: video.id,
                                      title: video.title.isEmpty ? nil : video.title,
                                      secondsWatched: seconds, completed: completed,
                                      channelTitle: video.channelTitle, channelId: video.channelId,
                                      purpose: video.purpose))
            try? context.save()
        }
    }

    private func startMorningIfAsked() {
        guard MorningAlarm.takePendingStart() else { return }
        morning.start(host: playerHost, client: AppServices.client(auth: auth, quota: quota))
    }

    /// Sign-in gate. In DEBUG a launch argument can open the player directly,
    /// which is how the end-screen interception gets verified without an
    /// account or a tap — see DebugHarness.
    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if DebugHarness.apiCheck {
            ApiCheckView()
        } else if DebugHarness.showLeadSheet {
            DebugLeadSheetContainer()
        } else if DebugHarness.showChordSheet {
            NavigationStack { ChordSheetView(session: .debugSample) }
        } else if DebugHarness.args.contains("-uiTestSettings") {
            SettingsView()
        } else if DebugHarness.morningSettings {
            NavigationStack { MorningAlarmSettingsView() }
        } else if let name = DebugHarness.channelPage {
            DebugChannelPage(name: name)
        } else if DebugHarness.titleReview {
            SongTitleReviewSheet(
                playlistTitle: "Debug",
                songs: ["새벽 기도회 시리즈 | 빛의 노래 | 하늘팀 2024", "[봄의 앨범] 작은 고백 (Official MV)", "빛의 노래"]
                    .enumerated().map { TeamSong(order: $0 + 1, title: $1, url: nil, key: nil, transpose: 0, notes: nil) },
                onSend: { _ in }, onCancel: {})
        } else if let path = DebugHarness.contiPagesPath {
            ContiPagesSheet(attachment: Attachment(date: Date(), song: "", name: "팀원 콘티.pdf",
                                                   fileId: "debug-conti", url: URL(fileURLWithPath: path),
                                                   addedBy: ""),
                            songs: ["주 예수 내 산 소망", "거룩하신 전능의 주", "어려운 일 당할 때"])
        } else if let path = DebugHarness.scorePath {
            // Several scores, as a set: paths joined by 「::」.
            ScoreStandView(items: path.components(separatedBy: "::").map { path in
                let name = (path as NSString).lastPathComponent
                let song = ((name as NSString).deletingPathExtension as String)
                    .components(separatedBy: " | ").first ?? name
                return ScoreStandItem(
                    attachment: Attachment(date: Date(), song: song, name: name,
                                           fileId: path, url: URL(fileURLWithPath: path),
                                           addedBy: ""),
                    song: song,
                    teamKey: DebugHarness.scoreTeamKey)
            }, setTitle: "Debug set")
        } else if let debugId = DebugHarness.videoId {
            WatchScreen()
                .task {
                    playerHost.play(queue: [
                        PlayableVideo(id: debugId, title: "Debug playback")
                    ])
                }
        } else if DebugHarness.bypassAuth {
            DebugSeedContainer()
        } else {
            gatedView
        }
        #else
        gatedView
        #endif
    }

    /// The app as it is, signed in or not. There is no sign-in wall: what
    /// needs an account asks for it when it is used (AccountPrompt).
    @ViewBuilder
    private var gatedView: some View {
        if auth.isRestoring {
            LaunchPlaceholder()
        } else {
            ContentView()
        }
    }
}

/// Shown for the moment `restorePreviousSignIn` takes, so the app doesn't
/// flash the sign-in screen at an already-signed-in user.
private struct LaunchPlaceholder: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tint)
            ProgressView()
        }
    }
}
