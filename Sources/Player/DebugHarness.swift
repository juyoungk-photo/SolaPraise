//
//  DebugHarness.swift
//  SolaPraise
//
//  DEBUG-only launch-argument entry point into WatchScreen, so the end-screen
//  interception can be verified without a signed-in account or a tap:
//
//    xcrun simctl launch <udid> com.juyoungkim.solapraise \
//        -uiTestVideoId dQw4w9WgXcQ -uiTestSeekToEnd YES
//
//  `-uiTestSeekToEnd` jumps to (duration - 3s) once the player reports ready,
//  so the video reaches a real ENDED event a few seconds later and the overlay
//  path is exercised end-to-end rather than simulated.
//

import Foundation

#if DEBUG
import SwiftData

/// A channel's page on its own, for -uiTestChannel.
struct DebugChannelPage: View {
    let name: String
    @Query private var channels: [Channel]

    var body: some View {
        NavigationStack {
            if let channel = channels.first(where: { $0.title.contains(name) }) {
                ChannelDetailView(channel: channel)
            } else {
                Text("no channel \(name)")
            }
        }
    }
}

enum DebugHarness {
    static var args: [String] { ProcessInfo.processInfo.arguments }

    /// Video id to open straight into, bypassing the sign-in gate.
    static var videoId: String? {
        guard let i = args.firstIndex(of: "-uiTestVideoId"), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        return value.hasPrefix("-") ? nil : value
    }

    static var seeksToEnd: Bool {
        args.contains("-uiTestSeekToEnd")
    }

    /// Seconds of playback left after the debug seek.
    static let tailSeconds: Double = 3

    /// 곡 제목 확인 on its own, with made-up video titles — the sheet is
    /// otherwise behind a sign-in and a playlist: -uiTestTitleReview
    static var titleReview: Bool { args.contains("-uiTestTitleReview") }

    /// Skip the Google sign-in gate. The Word feed needs no auth at all —
    /// its data comes from the free Atom feeds — so it can be exercised
    /// without credentials.
    static var bypassAuth: Bool { args.contains("-uiTestBypassAuth") }

    /// Re-arm the once-a-day reading gate so it can be screenshotted:
    /// -uiTestForceGate
    static var forceReadingGate: Bool { args.contains("-uiTestForceGate") }

    /// Show a sample lead sheet with derived sections: -uiTestLeadSheet
    static var showLeadSheet: Bool { args.contains("-uiTestLeadSheet") }

    /// Show a sample chord sheet, so 악보 rendering and PDF export can be
    /// verified without a microphone: -uiTestChordSheet
    static var showChordSheet: Bool { args.contains("-uiTestChordSheet") }

    /// Run a read-only API self-check and print the result:
    /// -uiTestApiCheck
    static var apiCheck: Bool { args.contains("-uiTestApiCheck") }

    /// Open the home search sheet on launch: -uiTestShowSearch
    static var showHomeSearch: Bool { args.contains("-uiTestShowSearch") }

    /// Open the psalm grid on launch: -uiTestShowPsalmGrid
    static var showPsalmGrid: Bool { args.contains("-uiTestShowPsalmGrid") }

    /// Mark psalms 1…n as read so the colour coding is visible:
    /// -uiTestSeedRead 37
    static var seedReadThrough: Int? {
        guard let i = args.firstIndex(of: "-uiTestSeedRead"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// Open a local score on the 악보 stand, with the 순서's key, so reading
    /// and transposing can be checked without uploading anything:
    ///   -uiTestScore /path/to/score.pdf -uiTestScoreKey A
    static var scorePath: String? {
        guard let i = args.firstIndex(of: "-uiTestScore"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// 「녹음에서 진행 제안」 run on this file as soon as 곡 정보 shows it:
    /// -uiTestFormRecording /path/to/take.caf
    static var formRecordingPath: String? {
        guard let i = args.firstIndex(of: "-uiTestFormRecording"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Attach a local score to the sample team's songs (with -uiTestTeam).
    static var sampleScorePath: String? {
        guard let i = args.firstIndex(of: "-uiTestSampleScore"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static var scoreTeamKey: String? {
        guard let i = args.firstIndex(of: "-uiTestScoreKey"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Export the whole set as one PDF as soon as the stand opens (with
    /// -uiTestScore a::b): the share menu cannot be driven from here.
    static var exportScoreSet: Bool { args.contains("-uiTestExportSet") }

    /// Open 찬양 with this already typed in its search: -uiTestSearch 2027
    static var searchQuery: String? {
        guard let i = args.firstIndex(of: "-uiTestSearch"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Attach a local 콘티 file to every sample service, whole, with a 순서
    /// of the songs in it (with -uiTestTeam): -uiTestSampleConti /path.pdf
    static var sampleContiPath: String? {
        guard let i = args.firstIndex(of: "-uiTestSampleConti"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// 「받은 콘티 PDF 불러오기」 with a local file, on the nearest
    /// sample service, its 순서 left empty (with -uiTestTeam):
    /// -uiTestImportConti /path.pdf
    static var importContiPath: String? {
        guard let i = args.firstIndex(of: "-uiTestImportConti"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// With -uiTestImportConti: the 순서 already begun, as titles split by
    /// 「|」 — a 콘티 arriving while the leader is still adding songs.
    /// The first song gets a chart of its own when -uiTestSampleScore is
    /// given. -uiTestImportPlan "Song A|Song B"
    static var importPlanTitles: [String]? {
        guard let i = args.firstIndex(of: "-uiTestImportPlan"), i + 1 < args.count else { return nil }
        return args[i + 1].split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Open 곡별 페이지 지정 for a local 콘티 file: -uiTestContiPages /path.pdf
    static var contiPagesPath: String? {
        guard let i = args.firstIndex(of: "-uiTestContiPages"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// A sample 순서 of the songs in the real 콘티 folder's 10/11 콘티.
    static var contiFolderPlan: Bool { args.contains("-uiTestContiFolderPlan") }

    /// The sample team answering on a 응답 tab: -uiTestGrid
    static var sampleGrid: Bool { args.contains("-uiTestGrid") }

    /// Run the team notification check on the sample team at launch:
    /// -uiTestNotify (turns the setting on, asks for permission).
    static var notifyCheck: Bool { args.contains("-uiTestNotify") }
    /// The sample sheet answers after a second, as a real one does — to
    /// see what taps feel like while an answer is being written.
    static var slowSheet: Bool { args.contains("-uiTestSlowSheet") }

    /// Open 악보 연주모드 for the first service: -uiTestOpenStand
    static var openStand: Bool { args.contains("-uiTestOpenStand") }
    /// 순서 요약 for the first service with songs, open on load: -uiTestSummary
    static var openSummary: Bool { args.contains("-uiTestSummary") }
    /// The 코드표 on the stand, opened as the chart, while its switch is
    /// still down for everyone: -uiTestChart
    static var showChart: Bool { args.contains("-uiTestChart") }

    /// The sample team's nearest service with a 콘티 put up by another
    /// leader, v1 and v2 (with -uiTestTeam): what a member sees arrive.
    static var samplePublished: Bool { args.contains("-uiTestPublished") }

    /// 자르기 on a picture, in a sheet as 「이 악보로 연주」 opens it:
    /// -uiTestCrop /path/to/image.png
    static var cropImagePath: String? {
        guard let i = args.firstIndex(of: "-uiTestCrop"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// With -uiTestDock: leave the player for PiP after this many seconds,
    /// as its chevron does — a device cannot be tapped from the Mac, and
    /// a PiP started in the app has to be seen to carry on outside it:
    ///   -uiTestPiPAfter 8
    static var pipAfter: Int? {
        guard let i = args.firstIndex(of: "-uiTestPiPAfter"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// 악보 검색 opened on a page: -uiTestFinder file:///path/page.html
    static var finderURL: URL? {
        guard let i = args.firstIndex(of: "-uiTestFinder"), i + 1 < args.count else { return nil }
        return URL(string: args[i + 1])
    }

    /// The live chord line fed a made-up progression, no microphone:
    /// -uiTestLiveChords
    static var liveChordsDemo: Bool { args.contains("-uiTestLiveChords") }

    /// 가사 확인 opened on the stand's 코드표 with this video's description
    /// (with -uiTestScore): -uiTestLyricCheck VIDEOID
    static var lyricCheckVideo: String? {
        guard let i = args.firstIndex(of: "-uiTestLyricCheck"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Open one channel's page, by part of its title: -uiTestChannel 코너스톤교회
    static var channelPage: String? {
        guard let i = args.firstIndex(of: "-uiTestChannel"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Open 아침 알람 settings directly: -uiTestMorningSettings
    static var morningSettings: Bool { args.contains("-uiTestMorningSettings") }

    /// Answer the morning alarm at launch, as its 「예배 틀기」 would:
    ///   -uiTestMorningStart
    static var morningStart: Bool { args.contains("-uiTestMorningStart") }

    /// With -uiTestDock: a 취침 timer of this many SECONDS, so the pause
    /// can be watched without waiting ten minutes: -uiTestSleepSeconds 20
    static var sleepSeconds: Int? {
        guard let i = args.firstIndex(of: "-uiTestSleepSeconds"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// Show in-development features (작업실) without a developer account:
    ///   -uiTestDevGate
    static var unlockDevGate: Bool { args.contains("-uiTestDevGate") }

    /// Show the repeated-songs warning in the sample team: -uiTestDuplicates
    static var seedDuplicates: Bool { args.contains("-uiTestDuplicates") }

    /// Mark today's reading gate as already seen: -uiTestSkipGate
    static var skipReadingGate: Bool { args.contains("-uiTestSkipGate") }

    /// Force the reading translation: -uiTestTranslation krv | esv
    static var translation: String? {
        guard let i = args.firstIndex(of: "-uiTestTranslation"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Jump straight to a psalm: -uiTestPsalm 23
    static var psalm: Int? {
        guard let i = args.firstIndex(of: "-uiTestPsalm"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// Spend the whole search budget at launch, to verify the refusal path:
    /// -uiTestDrainQuota
    static var drainQuota: Bool { args.contains("-uiTestDrainQuota") }

    /// Seed a saved topic search: -uiTestSeedTopic "찬양 피아노"
    static var seedTopic: String? {
        guard let i = args.firstIndex(of: "-uiTestSeedTopic"), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        return value.hasPrefix("-") ? nil : value
    }

    /// Override the per-channel cap, so the finite-feed end marker can be
    /// screenshotted without scrolling: -uiTestPerChannelCap 1
    static var perChannelCap: Int? {
        guard let i = args.firstIndex(of: "-uiTestPerChannelCap"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// The 말씀 tab with one of its sheets or pages open, for a simulator
    /// nobody is there to tap: -uiTestWord note | daily | journal |
    /// channel | memory | recall | add | verses
    static var word: String? {
        guard let i = args.firstIndex(of: "-uiTestWord"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// The 말씀 tab's weeks from this one: -uiTestWordWeek -1
    static var wordWeek: Int? {
        guard let i = args.firstIndex(of: "-uiTestWordWeek"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// A church's stream kept as if read from its Live playlist, in
    /// memory only — a video and the moment it went up, device time — so
    /// that where a service's recording begins can be looked at with the
    /// sample team (-uiTestTeam) and no sign-in:
    ///   -uiTestWordRecording zPWqx5E7qYI@2026-11-22T12:23:52
    static var wordRecording: (id: String, startedAt: Date)? {
        guard let i = args.firstIndex(of: "-uiTestWordRecording"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return format.date(from: parts[1]).map { (parts[0], $0) }
    }

    /// The 말씀 tab with a week written on and verses kept, in memory
    /// only: -uiTestWordSeed
    static var wordSeed: Bool { args.contains("-uiTestWordSeed") }

    /// With -uiTestWord memory: the step it opens at, 0 읽기 … 3 가리기:
    /// -uiTestWordStage 2
    static var wordStage: Int? {
        guard let i = args.firstIndex(of: "-uiTestWordStage"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// The 말씀 tab's 매일 묵상 on another day of its week, 0 주일 … 6 토:
    /// -uiTestWordDay 1
    static var wordDay: Int? {
        guard let i = args.firstIndex(of: "-uiTestWordDay"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// Force the initial tab: -uiTestTab word | worship | library
    /// Start with a video already docked in the mini player:
    ///   -uiTestDock dQw4w9WgXcQ
    /// Layout review needs the docked state, and reaching it by hand means
    /// play, then minimise — two taps a screenshot-only harness cannot make.
    static var dockVideoId: String? {
        guard let i = args.firstIndex(of: "-uiTestDock"), i + 1 < args.count
        else { return nil }
        let value = args[i + 1]
        return value.hasPrefix("-") ? nil : value
    }

    /// Fill 예배 with sample data so its layout can be reviewed:
    ///   -uiTestTeam
    /// The tab otherwise needs a signed-in roster account and a real sheet,
    /// neither of which a simulator has, so the one screen that most needs
    /// looking at was the one that could not be looked at.
    static var seedTeam: Bool { args.contains("-uiTestTeam") }

    /// The player's 「여기부터」 pressed once the song has played this many
    /// seconds, then 담아 두기, then the song into the first coming
    /// service, then the player closed — the chain the mark connects, for
    /// a simulator nobody is there to tap (with -uiTestTeam -uiTestDock):
    ///   -uiTestMarkStart 20
    static var markStartAt: Int? {
        guard let i = args.firstIndex(of: "-uiTestMarkStart"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// With -uiTestDock: the video come to by a link that names a place,
    /// this many seconds in: -uiTestDockStart 298
    static var dockStart: Int? {
        guard let i = args.firstIndex(of: "-uiTestDockStart"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// 「이 곡만」 pressed on this line (from 0) of the 찬양 순서 the
    /// video's description gives, then 담아 두기, the song into the first
    /// coming service, and the player closed (with -uiTestTeam
    /// -uiTestDock): -uiTestSetSong 1. With -uiTestDockStart instead of a
    /// line, -1: nothing pressed — the link's place alone names the song.
    ///
    /// Several lines, one after another, each kept and added — two songs
    /// of one video into one service, and the second again to see it
    /// refused: -uiTestSetSong 0,1,1
    static var setSongLines: [Int]? {
        guard let i = args.firstIndex(of: "-uiTestSetSong"), i + 1 < args.count else { return nil }
        let lines = args[i + 1].split(separator: ",").compactMap { Int($0) }
        return lines.isEmpty ? nil : lines
    }

    /// The sample team's coming service sings two songs out of one video
    /// (with -uiTestTeam): the first to N seconds, the second from there
    /// — a boundary made up so the step from one to the other comes
    /// soon. Negative: the second song first, N seconds of it, then the
    /// first — a step back in the video: -uiTestSampleMedley 20
    static var sampleMedley: Int? {
        guard let i = args.firstIndex(of: "-uiTestSampleMedley"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// With -uiTestMarkStart: 「여기까지」 pressed too, once the song has
    /// played this far, before it is kept and added: -uiTestMarkEnd 28
    static var markEndAt: Int? {
        guard let i = args.firstIndex(of: "-uiTestMarkEnd"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// The sample 순서's song that begins part-way stops this many seconds
    /// later (with -uiTestTeam): -uiTestSongEnd 10
    static var sampleSongEnd: Int? {
        guard let i = args.firstIndex(of: "-uiTestSongEnd"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// -uiTestPlayWeek N: 이번 주 찬양 played from its Nth song (1-based)
    /// once 찬양 is up, as its chip plays it.
    static var playsWeekFrom: Int? {
        guard let i = args.firstIndex(of: "-uiTestPlayWeek"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// 곡 정보 open for the Nth song (1-based) of the first coming
    /// service's 순서 (with -uiTestTeam -uiTestTab team): -uiTestSongInfo 2
    static var songInfoIndex: Int? {
        guard let i = args.firstIndex(of: "-uiTestSongInfo"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// With -uiTestSongInfo: its 재생 구간 typed as given — 「start-end」,
    /// either side may be empty — and 저장 pressed: -uiTestSpan 1:00-1:10
    static var songSpan: (start: String, end: String)? {
        guard let i = args.firstIndex(of: "-uiTestSpan"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(parts.first ?? ""), parts.count > 1 ? String(parts[1]) : "")
    }

    /// With -uiTestOpenStand: the stand opened on the Nth song (1-based)
    /// of the 순서, and the bar under the chart pressed to play it — what
    /// it plays, and from where, is printed: -uiTestStandSong 2
    static var standSong: Int? {
        guard let i = args.firstIndex(of: "-uiTestStandSong"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// With -uiTestSongInfo: its title typed as given and 저장 pressed —
    /// what the device then calls that part of the video is printed
    /// (SongTitleChoices): -uiTestSongTitle "은혜로"
    static var songTitle: String? {
        guard let i = args.firstIndex(of: "-uiTestSongTitle"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// 담아 둔 곡 played as 찬양's 「담아 둔 곡 이어 듣기」 plays it, once
    /// the tab is up: -uiTestPlayDraft
    static var playsDraft: Bool { args.contains("-uiTestPlayDraft") }

    static var initialTab: String? {
        guard let i = args.firstIndex(of: "-uiTestTab"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Comma-separated UC… channel ids to seed into the Word whitelist:
    ///   -uiTestSeedChannels UC_x5XG1OV2P6uZZ5FSM9Ttw,UCBR8-60-B28hp2BmDPdntcQ
    static var seedChannels: [String] {
        guard let i = args.firstIndex(of: "-uiTestSeedChannels"), i + 1 < args.count else { return [] }
        return args[i + 1]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

import SwiftUI
import SwiftData
import QuartzCore

/// Wraps ContentView and seeds debug channels before it renders.
struct DebugSeedContainer: View {
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        ContentView()
            .task { seed() }
    }

    private func seed() {
        let existing = (try? modelContext.fetch(FetchDescriptor<Channel>())) ?? []
        let known = Set(existing.map(\.youtubeChannelId))

        if let topic = DebugHarness.seedTopic {
            let topics = (try? modelContext.fetch(FetchDescriptor<TopicSearch>())) ?? []
            if !topics.contains(where: { $0.label == topic }) {
                modelContext.insert(TopicSearch(label: topic, query: topic, purpose: .worship))
            }
        }

        for (index, id) in DebugHarness.seedChannels.enumerated() where !known.contains(id) {
            modelContext.insert(Channel(
                youtubeChannelId: id,
                title: "Loading…",          // the Atom feed supplies the real name
                purpose: .word,
                sortOrder: index,
                isPinned: index == 0
            ))
        }
        try? modelContext.save()
    }
}
/// NOTE: the DEBUG guard used to close here, which left the two views below
/// it compiled into Release — where SwiftUI is not even imported, because
/// that import is inside the guard. The app would not build for a device at
/// all: `unknown attribute 'State'`, `cannot find type 'View'`. It is a
/// compile error rather than a runtime one, so every simulator build passed
/// and only an archive would have caught it. The guard now closes at the end
/// of the file, where it belongs.

/// Builds a SavedSong from the sample session so the lead sheet, section
/// detection and PDF export can be checked without a microphone.
struct DebugLeadSheetContainer: View {
    @Environment(\.modelContext) private var modelContext
    @State private var song: SavedSong?

    var body: some View {
        NavigationStack {
            if let song {
                LeadSheetView(song: song)
            } else {
                ProgressView().task { build() }
            }
        }
    }

    private func build() {
        let session = Session.debugSample
        let made = SavedSong(
            session: session,
            sections: SongStructure.detect(chords: session.chords)
        )
        modelContext.insert(made)
        try? modelContext.save()
        song = made
    }
}

/// Read-only verification that the signed-in API path actually works.
///
/// Exercises exactly the calls the Library depends on and reports the quota
/// consumed, so a wrong call (a 100-unit search where a 1-unit read belongs)
/// shows up immediately. Makes no writes — nothing in the account changes.
struct ApiCheckView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var auth: GoogleAuthManager
    @EnvironmentObject private var quota: QuotaLedger
    @State private var lines: [String] = ["실행 중…"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .task { await run() }
    }

    private func run() async {
        var out: [String] = []
        func log(_ s: String) { out.append(s); lines = out; print("[SolaPraise] CHECK \(s)") }

        // restorePreviousSignIn is async; checking immediately reports a
        // false negative.
        var waited = 0
        while auth.isRestoring && waited < 50 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        log("restored after \(waited * 100)ms")
        log("signedIn=\(auth.isSignedIn) email=\(auth.email ?? "-")")
        guard auth.isSignedIn else { log("로그인 필요 — 중단"); return }

        let before = quota.unitsUsed
        log("quota before: \(before)")

        let client = AppServices.client(auth: auth, quota: quota)

        do {
            let playlists = try await client.myPlaylists()
            log("playlists.list → \(playlists.count)개  (+\(quota.unitsUsed - before) units)")
            for p in playlists.prefix(6) {
                log("   • \(p.title) — \(p.itemCount)곡 [\(p.privacy.label)]")
            }

            if let first = playlists.first {
                let mark = quota.unitsUsed
                let items = try await client.playlistItems(playlistId: first.id)
                log("playlistItems.list → \(items.count)곡  (+\(quota.unitsUsed - mark) units)")
                if let song = items.first { log("   첫 곡: \(song.title.prefix(40))") }
            }
        } catch {
            log("실패: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
        }

        // Why does the 시편 듣기 card say "아직 없음"? Either the channel's
        // psalm readings were never cached, or they exist under a title the
        // matcher does not recognise. Report enough to tell them apart.
        let psalmId = DefaultChannels.psalmAudioChannelId
        let all = (try? context.fetch(FetchDescriptor<CachedVideo>())) ?? []
        let fromChannel = all.filter { $0.channelId == psalmId }
        log("공동체성경읽기 캐시: \(fromChannel.count)개 (전체 \(all.count))")

        let psalmTitled = fromChannel.filter { $0.title.contains("시편") }
        log("제목에 '시편' 포함: \(psalmTitled.count)개")
        for v in psalmTitled.prefix(8) { log("   · \(v.title.prefix(42))") }

        // The psalm readings are older than any sane upload walk, so the
        // channel's own playlists are the right index into them.
        let pls = (try? context.fetch(FetchDescriptor<CachedPlaylist>())) ?? []
        let channelPls = pls.filter { $0.channelId == psalmId }
        log("공동체성경읽기 재생목록: \(channelPls.count)개")
        for pl in channelPls.prefix(25) {
            log("   ▸ \(pl.title.prefix(40)) (\(pl.itemCount))")
        }

        for n in [72, 73, 74] {
            let pattern = "시편\\s*\(n)\\s*[편장]"
            let hit = fromChannel.first { $0.title.range(of: pattern, options: .regularExpression) != nil }
            log("   시편 \(n)편 → \(hit.map { String($0.title.prefix(34)) } ?? "없음")")
        }

        log("quota after: \(quota.unitsUsed)  (총 +\(quota.unitsUsed - before))")
        log("검색 남음: \(quota.searchesRemaining)/\(QuotaLedger.dailySearchLimit)")
    }
}


/// -uiTestHitches: every frame that took more than two frames' time, and
/// when, with the stand's own marks (`HitchLog.mark`) — to find what makes
/// a swipe stutter. Printed to the console; nothing kept.
///
/// A frame gap alone does not say the app was stuck: the display link rests
/// while nothing changes on screen, and an idle stand showed gaps of ten
/// seconds. `[Stall]` is the main thread itself not answering, timed from
/// another thread — that is what a freeze is.
enum HitchLog {
    static var on: Bool { DebugHarness.args.contains("-uiTestHitches") }
    private static let start = CACurrentMediaTime()
    private static var link: CADisplayLink?
    private static var last: CFTimeInterval = 0
    private final class Target: NSObject {
        @objc func tick(_ link: CADisplayLink) {
            let now = link.timestamp
            if HitchLog.last > 0, now - HitchLog.last > 0.034 {
                print(String(format: "[Hitch] t=%.3f gap=%.0fms", HitchLog.last - HitchLog.start, (now - HitchLog.last) * 1000))
            }
            HitchLog.last = now
        }
    }
    private static let target = Target()

    static func begin() {
        guard on, link == nil else { return }
        let link = CADisplayLink(target: target, selector: #selector(Target.tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        watchMainThread()
    }

    /// Every 10 ms, a block sent to the main thread; one that takes more
    /// than 80 ms to run is printed, with how long it took.
    private static func watchMainThread() {
        let started = start
        Thread.detachNewThread {
            while true {
                let sent = CACurrentMediaTime()
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                answered.wait()
                let took = CACurrentMediaTime() - sent
                if took > 0.08 {
                    print(String(format: "[Stall] t=%.3f main blocked %.0fms", sent - started, took * 1000))
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }

    static func mark(_ what: @autoclosure () -> String) {
        guard DebugHarness.args.contains("-uiTestHitches") else { return }
        print(String(format: "[Mark] t=%.3f %@ %@", CACurrentMediaTime() - start, what(), Thread.isMainThread ? "(main)" : ""))
    }
}

#endif
