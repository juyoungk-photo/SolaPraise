//
//  PlayerCoordinator.swift
//  SolaPraise
//
//  The JS bridge PraiseTheLord's player never had.
//
//  PraiseTheLord/Sources/YouTubePlayerView.swift claims in its header to use
//  the IFrame Player API, but embeds a bare <iframe> with no message handler —
//  so playback state is unobservable and YouTube's end-screen suggestion grid
//  paints freely when a video finishes. Since `rel=0` has only *restricted*
//  suggestions to the same channel since 2018 (it has never disabled them),
//  observing the ENDED state is the only reliable way to stop the grid.
//
//  This coordinator receives player events over WKScriptMessageHandler and
//  publishes them to SwiftUI.
//

import Foundation
import UIKit
import WebKit
import Combine
import AVKit

/// What happens the instant a video reports ENDED.
///
/// This single switch is the whole Track A / Track B difference:
///
/// - `.overlay` — paint an opaque card over the player before the suggestion
///   grid can render. Correct for a personal build; prohibited for a
///   distributed one by YouTube's Developer Policies §III.I.4 / §III.I.6 and
///   the Required Minimum Functionality rules, which forbid obscuring the
///   player or the links inside it.
/// - `.dismiss` — leave the player untouched and pop the screen, returning to
///   the finite feed. Ordinary app navigation, so policy-safe, and it achieves
///   most of the same effect.
enum EndBehavior {
    case overlay
    case dismiss
}

enum SolaPraiseConfig {
    /// Track A. Flip to `.dismiss` before any public distribution.
    static let endBehavior: EndBehavior = .overlay
}

/// Mirrors YT.PlayerState.
enum YTPlayerState: Int {
    case unstarted = -1
    case ended     = 0
    case playing   = 1
    case paused    = 2
    case buffering = 3
    case cued      = 5
}

@MainActor
final class PlayerCoordinator: NSObject, ObservableObject {

    nonisolated static let messageName = "focusTubePlayer"

    @Published private(set) var state: YTPlayerState = .unstarted
    @Published private(set) var isReady = false
    @Published private(set) var didEnd = false
    // Not published: the page reports them every second, nothing on screen
    // draws them, and published they redrew every view observing the
    // player once a second while it played. Read when needed.
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    @Published private(set) var errorMessage: String?
    /// True when playback failed because the rights holder disabled embedding
    /// (101/150/152). Nothing in-app can fix that, so the UI offers YouTube.
    @Published private(set) var isEmbedBlocked = false

    /// High-water mark of playback position, used for the watch log. Seeking
    /// backwards must not shrink what we recorded as watched.
    private(set) var maxTimeReached: Double = 0

    /// Owned, not borrowed.
    ///
    /// The web view used to be created by FocusPlayerView and referenced
    /// weakly here, which meant it died with whatever screen was showing it —
    /// fine while the player only ever existed full-screen, and fatal for a
    /// mini player, where moving between presentations would tear the document
    /// down and restart the song. The coordinator builds it once and hands the
    /// same instance to whoever is displaying it.
    private(set) var webView: WKWebView?

    /// What the live player currently holds, so a re-render does not reload.
    private var loadedVideoId: String?
    private var pendingAutoplay = true
    private var hasRetriedLoad = false
    private var readinessWatchdog: Task<Void, Never>?
    /// The player PAGE has said it is ready — the document, not the song.
    /// A song is swapped in by script only into a page that has; into one
    /// still loading, or one whose process iOS has killed, the script found
    /// no `player`, threw inside a try/catch, and the song never came.
    private var documentReady = false
    /// The watchdog has already rebuilt the page once for this song.
    private var recoveredAutomatically = false
    /// A page being built again in place of one that died: where the song
    /// was and whether it was playing, picked up when the page says `ready`.
    /// Without it a song came back from the start, playing — in the
    /// background too, and if it had been paused.
    private struct Resume {
        let at: Double
        var playing: Bool
    }
    private var resume: Resume?
    /// A song was playing as the app was left, so coming back plays it —
    /// unless someone paused it meanwhile (see pause() and the `state` event).
    private var playingWhenLeft = false
    private var wentToBackground = false
    /// The page now loading was asked to start by itself (`autoplay=1`).
    /// The embed sometimes ignores that and stops at its own big play
    /// button — the song tapped in 찬양 waited for a second tap (user,
    /// 2026-11-27, on the device; the simulator started it) — so `ready`
    /// presses play itself when it was asked to and nothing has started.
    private var startsByItself = false

    /// True when the failure is worth another attempt rather than a hand-off.
    @Published private(set) var canRetryLoad = false
    /// Whether `errorMessage` was raised by the readiness watchdog rather
    /// than reported by YouTube. Only a watchdog error may be withdrawn:
    /// a real 150 does not stop being true because a `time` event arrived.
    private var errorWasWatchdog = false
    /// YouTube's own code for the last failure, so a caller can tell "this
    /// video is gone" from "this video will not embed" from "the page never
    /// loaded". Nil when nothing has failed.
    @Published private(set) var errorCode: Int?

    // MARK: Picture-in-Picture

    /// Whether the video is showing in the system's floating window.
    @Published private(set) var isPictureInPicture = false
    /// The system has finished moving the video into its PiP window.
    let pictureInPictureSettled = PassthroughSubject<Void, Never>()
    /// Whether a PiP request has somewhere to go: the frame holding the
    /// <video> has introduced itself, and the device supports PiP at all.
    @Published private(set) var canPictureInPicture = false
    /// The YouTube embed's frame. The <video> lives in there, cross-origin
    /// to the page this app serves, so it is reached by evaluating script in
    /// that frame directly rather than through the page.
    private var mediaFrame: WKFrameInfo?
    /// Called when a song ends while in PiP, so the queue can carry on in
    /// the floating window rather than stopping on an end card nobody can
    /// see. Returns false when there is nothing next.
    var advanceAtEnd: (() -> Bool)?
    /// ⏮ ⏭ from earphones, a car or the lock screen: true for next.
    var onRemoteTrack: ((_ next: Bool) -> Void)?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var backgroundPause: Task<Void, Never>?
    /// Set when PiP was started to carry the song over a page opened
    /// outside the app (carryIntoPictureInPicture), so returning can put
    /// the video back where it was. A PiP the viewer started stays.
    private var startedForLeaving = false
    /// Out of PiP was asked for and the video has not said it is back.
    /// Kept until it does: WebKit can ignore the request — see
    /// replaceWebViewStuckInPictureInPicture.
    private var exitPending = false
    private var exitWatch: Task<Void, Never>?
    /// The window the video goes on in when the app is left while it
    /// plays, opened by the system and not by a request — LeavingWindow.
    let leavingWindow = LeavingWindow()
    private var leavingWatch: AnyCancellable?
    /// Counts the web views this player has had. FocusPlayerView is
    /// identified by it, so a replaced one is built anew.
    @Published private(set) var webViewGeneration = 0

    /// Builds the player document, or returns the one already running.
    func hostedWebView() -> WKWebView {
        if let webView { return webView }

        let controller = WKUserContentController()
        controller.add(self, name: Self.messageName)
        controller.addUserScript(WKUserScript(
            source: Self.mediaFrameScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false))
        observeLifecycle()

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true

        let web = WKWebView(frame: .zero, configuration: config)

        // Double-tap a side to skip ten seconds, as in YouTube's own app.
        //
        // On the web view itself rather than as a SwiftUI overlay. YouTube's
        // controls inside the embed respond to a single tap — show the bar,
        // pause — and an overlay would swallow every touch before the page
        // saw it. This recognizer does not cancel touches and recognises
        // alongside the page's own, so single taps still reach the player
        // and only a double-tap on a side is taken.
        let doubleTap = UITapGestureRecognizer(target: self,
                                               action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delaysTouchesBegan = false
        doubleTap.delaysTouchesEnded = false
        doubleTap.delegate = self
        web.addGestureRecognizer(doubleTap)
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.navigationDelegate = self

        webView = web
        return web
    }

    /// Puts the web view on screen, in `holder`, and makes the floating
    /// window for leaving the app out of that place.
    func host(in holder: PlayerWebHolder) {
        let web = hostedWebView()
        // Out in the window still (the screen built again while away):
        // it comes back to the new place when the window closes.
        if !leavingWindow.isOpen { holder.hold(web) }
        leavingWindow.attach(holder: holder, web: web)
        readyLeavingWindow(state: state, inPictureInPicture: isPictureInPicture)
    }

    /// Shows `videoId`, swapping it inside the live player when one is already
    /// running rather than reloading the document.
    func present(videoId: String, autoplay: Bool) {
        pendingAutoplay = autoplay
        guard loadedVideoId != videoId else { return }
        // A document is only "already running" if the web view that held it
        // still exists. detach() clears that reference, and swapping a video
        // by JavaScript into a view that is gone loaded nothing and reported
        // nothing — a black rectangle with no error to explain it.
        let isFirst = loadedVideoId == nil || webView == nil
        guard isFirst else {
            // `loadedVideoId` is left as it is: by it load() tells the
            // video already in the player from a new one. Set here first,
            // every song chosen while another played was 「the same
            // video」 — seeked to its start and played on: the player
            // opened on the new title over the old song (user,
            // 2026-11-29).
            load(videoId: videoId)
            return
        }
        loadedVideoId = videoId
        hasRetriedLoad = false
        recoveredAutomatically = false

        // A song that begins part-way: picked up there when the page
        // says `ready`, as a page built again is (Resume).
        let start = startOf?(videoId) ?? 0
        if start > 0 {
            resume = Resume(at: start, playing: autoplay)
            #if DEBUG
            print("[FocusPlayer] page for \(videoId) from \(Int(start))s")
            #endif
        }
        serve(videoId: videoId)
        watchForSilentFailure(videoId: videoId)
    }

    /// Where a song begins when it is come to — the place its link names,
    /// for a 순서's song linked into the middle of a long recording
    /// (PlayableVideo.start; user, 2026-11-28). Asked of the host, which
    /// holds the queue: every way to a song — the first of a queue, the
    /// next, a tap in the list, ⏭ from the lock screen — then begins at
    /// the same place, without each having to say so.
    var startOf: ((String) -> Double)?

    /// Where the loaded song begins: 0, or the place its link names.
    /// 「처음부터」 — a song under way started again, 한 곡 반복 — is here.
    var songStart: Double { loadedVideoId.flatMap { startOf?($0) } ?? 0 }

    /// Where a song stops, when its link names that too
    /// (PlayableVideo.end); asked of the host like `startOf`.
    var endOf: ((String) -> Double?)?

    /// Where the loaded song stops, if before the video does.
    var songEnd: Double? { loadedVideoId.flatMap { endOf?($0) } }

    /// The song has gone past its end and that has been acted on: the
    /// time comes once a second, and a second report before the next song
    /// has loaded must not move on again. Cleared when the song is back
    /// before its end, and by a new song.
    private var passedSongEnd = false

    /// An end marked at the place playing now is for the next time the
    /// song is played: this time it plays on. Acted on at once, the song
    /// was gone — on to the next in a queue — before it could be kept or
    /// put into a 콘티 with the end just marked.
    func songEndMarkedHere() { passedSongEnd = true }

    /// The song is over — the video ended, or the song's own end in it
    /// was reached: again for 연습, else on to the next, else stopped.
    private func songEnded() {
        // 연습: the song, or the section, again — before anything
        // moves on to the next one.
        if repeatsSong || loopStart != nil {
            seek(to: loopEnd != nil ? (loopStart ?? songStart) : songStart)
            play()
            return
        }
        // In PiP the end card cannot be seen, and stopping would
        // close the floating window. Carry on to the next song
        // instead; YouTube's grid is drawn in the page, not in PiP.
        if advanceAtEnd?() == true {
            return
        }
        // Nothing next: no window left open on a player that has stopped.
        leavingWindow.comeBack()
        // THE critical line. Stop before YouTube can paint its
        // end-screen grid, then let SwiftUI cover the player.
        stop()
        didEnd = true
    }

    /// Turns an unexplained black player into something a person can act on.
    ///
    /// Every known failure so far — a stale loopback port, a torn-down web
    /// view, a page that never ran its script — looks identical from the
    /// outside: black, no error, no spinner. If the player has not reported
    /// itself ready in a few seconds, say so and offer the way out.
    private func watchForSilentFailure(videoId: String) {
        readinessWatchdog?.cancel()
        readinessWatchdog = Task { [weak self] in
            // Checked every second up to a deadline rather than judged once.
            //
            // A single shot at six seconds condemned any player that became
            // ready at seven — and then left the message up, because nothing
            // ever looked again. On a slow connection that is an ordinary
            // load, not a failure.
            //
            // Only seconds the app is on screen count: a page does not load
            // while the app is away, so a song moved to from the background
            // was condemned before anyone could see it, and the message waited
            // on return.
            var second = 0
            while second < 14 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled,
                      self.loadedVideoId == videoId else { return }
                if self.isAlive { return }
                guard UIApplication.shared.applicationState == .active else { continue }
                second += 1
                // Halfway, do once what 「다시 시도」 does — a fresh server
                // and page — since that is what fixed it when people pressed
                // it. The message is for when that fails too.
                if second == 7, !self.recoveredAutomatically {
                    self.recoveredAutomatically = true
                    #if DEBUG
                    print("[FocusPlayer] not alive after 7s — rebuilding the page")
                    #endif
                    self.isReady = false
                    self.hasRetriedLoad = false
                    LocalPlayerServer.shared.stop()
                    self.serve(videoId: videoId)
                }
            }
            guard let self, !Task.isCancelled,
                  self.loadedVideoId == videoId, !self.isAlive,
                  self.errorMessage == nil else { return }
            self.errorMessage = "영상이 열리지 않습니다. 다시 시도하거나 YouTube에서 열어 보세요."
            self.errorWasWatchdog = true
            self.canRetryLoad = true
        }
    }

    /// Any evidence the page is working, from whatever message carried it.
    ///
    /// Readiness used to mean one thing: the `ready` message. A message can
    /// be missed — a page that reloads, a handler attached a moment late, an
    /// event coalesced away — and when it was, `isReady` stayed false while
    /// `state` and `time` events kept arriving from a video that was plainly
    /// playing. The watchdog then put 「영상이 열리지 않습니다」 over a working
    /// player. Docking and re-expanding appeared to fix it, which it did:
    /// that path clears the error, not the fault.
    private var isAlive: Bool {
        if isReady || currentTime > 0 { return true }
        switch state {
        case .playing, .paused, .buffering, .cued, .ended: return true
        case .unstarted: return false
        }
    }

    /// Called from every message that proves the page is alive.
    private func noteAlive() {
        if !isReady { isReady = true }
        guard errorWasWatchdog else { return }
        // The watchdog was wrong; take the message back rather than leaving
        // it over a video the viewer can see playing.
        errorMessage = nil
        canRetryLoad = false
        errorWasWatchdog = false
        readinessWatchdog?.cancel()
    }

    /// Rebuilds the loopback server and the document from scratch.
    func retryLoad() {
        guard let videoId = loadedVideoId else { return }
        rebuildPage(videoId: videoId, playing: true)
    }

    /// A fresh server and page for the song, carrying on from where it was.
    private func rebuildPage(videoId: String, playing: Bool) {
        let at = currentTime > 0 ? currentTime : (resume?.at ?? 0)
        // From the very start and playing is what a new page does anyway.
        resume = at == 0 && playing ? nil : Resume(at: at, playing: playing && !didEnd)
        errorMessage = nil
        errorCode = nil
        errorWasWatchdog = false
        canRetryLoad = false
        isEmbedBlocked = false
        isReady = false
        state = .unstarted
        // Nothing has played on this page yet: left as it was, the old time
        // told the watchdog the new page was fine (isAlive).
        currentTime = 0
        documentReady = false
        hasRetriedLoad = false
        recoveredAutomatically = false
        mediaFrame = nil
        canPictureInPicture = false
        // A floating window goes with its page, and says nothing as it goes:
        // the player stayed hidden for a window that was gone, and the song
        // the new page played had sound and no picture anywhere.
        if isPictureInPicture { isPictureInPicture = false }
        LocalPlayerServer.shared.stop()
        serve(videoId: videoId)
        watchForSilentFailure(videoId: videoId)
    }

    /// The song's page is being built, so the state says nothing yet about
    /// whether it is playing.
    var isBuildingPage: Bool { loadedVideoId != nil && !documentReady }

    /// Where the song was, on the page just built for it.
    private func pickUp(_ resume: Resume) {
        guard let id = loadedVideoId else { return }
        let start = Int(resume.at)
        currentTime = resume.at
        if !resume.playing {
            run("player.cueVideoById({ videoId: '\(escape(id))', startSeconds: \(start) });")
        } else if start > 0 {
            run("player.loadVideoById({ videoId: '\(escape(id))', startSeconds: \(start) });")
        } else {
            play()
        }
    }

    private func serve(videoId: String) {
        guard webView != nil else { return }
        documentReady = false
        // Awaited, not blocked on. Starting the server used to sleep the
        // calling thread for up to two seconds — on the main thread, during
        // view construction, which is its own way to produce a black screen.
        Task { @MainActor in
            let port = await LocalPlayerServer.shared.ensureStarted()
            // The user may have moved on while that was starting.
            guard self.loadedVideoId == videoId, let webView = self.webView else { return }

            // Serve over loopback HTTP so the frame has a real origin AND
            // sends a Referer. See LocalPlayerServer for why neither
            // loadHTMLString(baseURL:) nor loadSimulatedRequest is enough.
            self.startsByItself = self.pendingAutoplay && self.resume == nil
            if let port,
               let url = URL(string: "http://localhost:\(port)/player.html?v=\(videoId)&autoplay=\(self.startsByItself ? 1 : 0)") {
                webView.load(URLRequest(url: url))
            } else {
                self.loadFallback(videoId: videoId)
            }
        }
    }

    private func loadFallback(videoId: String) {
        guard let webView else { return }
        webView.loadSimulatedRequest(
            URLRequest(url: URL(string: "https://www.youtube.com/embed")!),
            responseHTML: PlayerPage.html(config: .init(videoId: videoId, autoplay: startsByItself))
        )
    }

    // MARK: - Commands

    /// Told once for each video as it is left — for the next one, or the
    /// player closing: its id, the furthest point reached in seconds, and
    /// whether it ran to the end. 재생 기록 is written from this.
    ///
    /// WHY HERE: every way of leaving a song comes through load or detach —
    /// next, previous, the song ending and the next starting by itself, a
    /// tap in the queue, closing from PiP. The screen used to record a play
    /// from three of its own buttons, so a song that simply ended into the
    /// next was never recorded, and one that ended and was then skipped was
    /// recorded twice.
    var onLeave: ((_ videoId: String, _ seconds: Int, _ completed: Bool, _ position: Double) -> Void)?

    private func reportLeaving() {
        guard let id = loadedVideoId else { return }
        let seconds = Int(maxTimeReached.rounded())
        if seconds > 0 { onLeave?(id, seconds, didEnd, currentTime) }
        maxTimeReached = 0
    }

    /// - start: where to begin, in seconds — 이전 곡으로 picks up where it
    ///   was left. Nil for where the song itself begins (startOf).
    func load(videoId: String, start: Double? = nil) {
        let start = start ?? startOf?(videoId) ?? 0
        // The next song is in the video already playing — two songs of a
        // medley, each a line of a 순서, or the same song gone back to.
        // The video is not loaded again: where the next begins where
        // this one stopped it simply plays on, as the medley was sung;
        // else it moves there. Only a video that is playing or paused —
        // one that failed, or ended, is loaded afresh below.
        if videoId == loadedVideoId, documentReady, isReady, !didEnd, errorMessage == nil,
           state == .playing || state == .buffering || state == .paused {
            #if DEBUG
            print("[FocusPlayer] same video \(videoId): on from \(Int(start))s, at \(Int(currentTime))s")
            #endif
            reportLeaving()
            passedSongEnd = false
            loopStart = nil
            loopEnd = nil
            if abs(currentTime - start) > 3 {
                currentTime = start
                run("player.seekTo(\(start), true);")
            }
            play()
            return
        }
        passedSongEnd = false
        #if DEBUG
        print("[FocusPlayer] load \(videoId) from \(Int(start))s, after \(loadedVideoId ?? "nothing") (page ready: \(documentReady))")
        #endif
        reportLeaving()
        // Whoever asks — the next song, a tap in the queue, PiP carrying on —
        // this is now the song, watched like any other. Callers that came
        // straight here used to leave `loadedVideoId` on the last song, so a
        // failure was checked against the wrong one, or not at all.
        loadedVideoId = videoId
        hasRetriedLoad = false
        recoveredAutomatically = false
        resume = nil
        playingWhenLeft = false
        watchForSilentFailure(videoId: videoId)
        didEnd = false
        errorMessage = nil
        errorCode = nil
        errorWasWatchdog = false
        canRetryLoad = false
        isEmbedBlocked = false
        maxTimeReached = 0
        currentTime = 0
        // A section belongs to the song it was marked in.
        loopStart = nil
        loopEnd = nil
        // This song is not playing until it says so. Left as they were, the
        // last song's `ready` and `playing` made the watchdog think a swap
        // that had failed was fine, so it never offered a way out.
        isReady = false
        state = .unstarted

        guard documentReady, let webView else {
            // No page to swap the song into: a new one, which begins at
            // the start unless told where to pick up.
            if start > 0 { resume = Resume(at: start, playing: true) }
            serve(videoId: videoId)
            return
        }
        let js = "(function () { if (!window.player || !player.loadVideoById) return false; "
            + (start > 0
               ? "player.loadVideoById({ videoId: '\(escape(videoId))', startSeconds: \(Int(start)) }); return true; })()"
               : "player.loadVideoById('\(escape(videoId))'); return true; })()")
        webView.evaluateJavaScript(js) { [weak self] result, error in
            guard let self, self.loadedVideoId == videoId else { return }
            if error != nil || (result as? Bool) != true {
                #if DEBUG
                print("[FocusPlayer] swap failed (\(error?.localizedDescription ?? "no player")) — serving a fresh page")
                #endif
                self.serve(videoId: videoId)
            }
        }
    }

    /// The page was asked to play by itself: if, a moment after `ready`,
    /// it is still at the embed's play button (unstarted or cued), play —
    /// once. Nothing is done when it has started, or when someone paused.
    private func startIfStillWaiting() {
        guard let id = loadedVideoId else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, self.loadedVideoId == id else { return }
            guard self.state == .unstarted || self.state == .cued else { return }
            #if DEBUG
            print("[FocusPlayer] autoplay did not start — playing")
            #endif
            self.play()
        }
    }

    /// Queues without autoplaying — used when the user should press play.
    func cue(videoId: String) {
        didEnd = false
        maxTimeReached = 0
        currentTime = 0
        run("player.cueVideoById('\(escape(videoId))');")
    }

    func play()  { run("player.playVideo();") }
    func pause() {
        // Someone's decision — the viewer's, the 취침 timer's. Coming back to
        // the app does not undo it.
        playingWhenLeft = false
        run("player.pauseVideo();")
    }
    func stop()  { run("player.stopVideo();") }

    func seek(to seconds: Double) {
        // A place asked for while the song's page is still being built is
        // where the page begins. Said to a page not there yet it was lost:
        // a line of the 찬양 순서 pressed as the player opened — the list
        // is there before the video is — marked the song from 4:57 and
        // played it from 0:00.
        if isBuildingPage {
            resume = Resume(at: seconds, playing: resume?.playing ?? pendingAutoplay)
            return
        }
        run("player.seekTo(\(seconds), true);")
    }

    // MARK: - 연습

    /// The song again when it ends, instead of the next one.
    @Published var repeatsSong = false
    /// A section to play over and over: A, then B. With only A, the song
    /// plays on from A and starts there again.
    @Published private(set) var loopStart: Double?
    @Published private(set) var loopEnd: Double?

    /// A, then B, then off — one button, the way a practice loop is set
    /// while playing along.
    func markLoop() {
        if loopStart == nil {
            loopStart = max(currentTime - 0.5, 0)
        } else if loopEnd == nil, let a = loopStart, currentTime > a + 1 {
            loopEnd = currentTime
            seek(to: a)
            currentTime = a
        } else {
            clearLoop()
        }
    }

    func clearLoop() {
        loopStart = nil
        loopEnd = nil
    }

    func togglePlay() {
        if state == .playing { pause() } else { play() }
    }

    /// Which side was double-tapped, and when — the view draws the ripple
    /// from this and lets it fade on its own.
    struct SkipFlash: Equatable {
        let forward: Bool
        /// Accumulated: tapping again within the window adds another ten,
        /// the way YouTube shows 「20초」 after a second double-tap.
        let seconds: Int
        let at: Date
    }
    @Published private(set) var skipFlash: SkipFlash?

    /// Ten seconds either way, clamped to the video.
    func skip(forward: Bool) {
        let step = 10.0
        let target = forward
            ? min(currentTime + step, max(duration - 1, 0))
            : max(currentTime - step, 0)
        seek(to: target)
        // Optimistic, so a second double-tap a moment later measures from
        // where the first one landed rather than from a `time` event that
        // has not arrived yet — otherwise two quick taps skip ten, not
        // twenty.
        currentTime = target

        let continuing = skipFlash.map {
            $0.forward == forward && Date().timeIntervalSince($0.at) < 1.0
        } ?? false
        skipFlash = SkipFlash(forward: forward,
                              seconds: continuing ? (skipFlash!.seconds + 10) : 10,
                              at: Date())
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard let view = recognizer.view else { return }
        let x = recognizer.location(in: view).x
        let width = view.bounds.width
        // Left and right thirds, as YouTube does. The middle is left to the
        // player's own controls, where a double-tap would otherwise fight
        // the play/pause button.
        #if DEBUG
        print("[FocusPlayer] double-tap at \(Int(x))/\(Int(width))")
        #endif
        if x < width / 3 { skip(forward: false) }
        else if x > width * 2 / 3 { skip(forward: true) }
    }

    func replay() {
        didEnd = false
        run("player.seekTo(0, true); player.playVideo();")
    }

    private func run(_ js: String) {
        guard let webView else { return }
        webView.evaluateJavaScript("try { \(js) } catch (e) { }")
    }

    /// Single-quote escaping for ids interpolated into JS.
    private func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "'", with: "\\'")
    }

    // MARK: - Teardown

    /// Must be called when the view goes away, or the userContentController
    /// keeps a strong reference to this coordinator forever.
    func detach() {
        reportLeaving()
        readinessWatchdog?.cancel()
        readinessWatchdog = nil
        canRetryLoad = false
        webView?.configuration.userContentController
            .removeScriptMessageHandler(forName: Self.messageName)
        webView?.stopLoading()
        leavingWindow.detach()
        webView = nil
        loadedVideoId = nil
        documentReady = false
        resume = nil
        playingWhenLeft = false
        wentToBackground = false
        state = .unstarted
        isReady = false
        didEnd = false
        currentTime = 0
        duration = 0
        errorMessage = nil
        errorCode = nil
        errorWasWatchdog = false
        isEmbedBlocked = false
        mediaFrame = nil
        canPictureInPicture = false
        isPictureInPicture = false
        backgroundPause?.cancel()
        exitWatch?.cancel()
        exitPending = false
    }
}

// MARK: - Picture-in-Picture

extension PlayerCoordinator {

    /// Runs in every frame from the start of its document, and acts only in
    /// YouTube's embed frame, where the <video> is.
    ///
    /// The player page cannot reach into that frame — it is cross-origin —
    /// but a user script installed on the web view can, because WebKit
    /// injects it into subframes regardless of origin. It does two things:
    /// introduces the frame (so a PiP request can be sent to it) and
    /// reports PiP starting and stopping, whoever started it — our button,
    /// the system on leaving the app, or the floating window's own controls.
    static let mediaFrameScript = """
    (function () {
      if (window.top === window) return;
      if (!/(^|\\.)youtube(-nocookie)?\\.com$/.test(location.hostname)) return;
      function post(p) {
        try { window.webkit.messageHandlers.\(messageName).postMessage(p); } catch (e) {}
      }
      var hooked = null;
      function scan() {
        var v = document.querySelector('video');
        if (!v || v === hooked) return;
        hooked = v;
        v.addEventListener('webkitpresentationmodechanged', function () {
          post({ event: 'pip', mode: v.webkitPresentationMode });
        });
        // When the system has finished putting the video into its window
        // — the end of its animation, not the start that the event above
        // reports. What the player waits for before it leaves the screen.
        v.addEventListener('enterpictureinpicture', function () {
          post({ event: 'pipSettled', on: true });
        });
        // Whether the method exists, not webkitSupportsPresentationMode:
        // that answers false until the video has loaded media, which is
        // after this runs, and would hide the button for good.
        post({ event: 'media',
               pip: typeof v.webkitSetPresentationMode === 'function' });
      }
      // A tap on the bare video shows the controls; it does not pause.
      //
      // YouTube's embed does both from one click on its touch layer
      // (.player-controls-background), so the first tap of a double-tap
      // stopped the music — and a skip had nothing left to skip.
      //
      // Re-checked against the embed itself (2026-10): without this, one
      // tap pauses; stopping the click — at the layer or any ancestor —
      // stops the pause but YouTube's controls never appear either, since
      // that one handler is the only thing that shows them; adding its
      // 「fadein」 class by hand does not render them. So the click goes
      // through and only the pause it would cause is declined: a pause()
      // asked for within a moment of a tap on the layer is ignored. The
      // pause button, the app's own pause and everything else still pause.
      var surface = '.player-controls-background, .html5-video-container, video';
      var declineUntil = 0;
      window.addEventListener('click', function (e) {
        var t = e.target;
        if (t && t.closest && t.closest(surface) && !t.closest('button, a, [role="button"]')) {
          declineUntil = Date.now() + 400;
        }
      }, true);
      var originalPause = HTMLMediaElement.prototype.pause;
      HTMLMediaElement.prototype.pause = function () {
        if (Date.now() < declineUntil) {
          // The video keeps playing; YouTube's own player has already
          // marked itself paused, so tell it it is not. Nothing stops, so
          // there is no gap in the sound — only the controls appear.
          var video = this;
          setTimeout(function () {
            video.dispatchEvent(new Event('play'));
            video.dispatchEvent(new Event('playing'));
          }, 0);
          return;
        }
        return originalPause.apply(this, arguments);
      };
      // Earphones, a car, the lock screen: their ⏮ ⏭ are the song before
      // and after in the app's queue. iOS sends them to the page's media
      // session, which is this frame's — so the handlers are set here and
      // kept: YouTube's embed sets its own for these actions (nothing, or
      // its own playlist), which would leave the buttons dead.
      if (navigator.mediaSession && navigator.mediaSession.setActionHandler) {
        var session = navigator.mediaSession;
        var set = session.setActionHandler.bind(session);
        var ours = {
          nexttrack: function () { post({ event: 'remote', action: 'next' }); },
          previoustrack: function () { post({ event: 'remote', action: 'previous' }); }
        };
        session.setActionHandler = function (action, handler) {
          return set(action, ours[action] || handler);
        };
        try { set('nexttrack', ours.nexttrack); set('previoustrack', ours.previoustrack); } catch (e) {}
      }
      new MutationObserver(scan).observe(document.documentElement,
                                         { childList: true, subtree: true });
      document.addEventListener('DOMContentLoaded', scan);
      scan();
    })();
    """

    /// The simulator answers no here, though WebKit's own PiP runs there;
    /// trusting it would leave the path untestable anywhere but a device.
    static var systemSupportsPictureInPicture: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        AVPictureInPictureController.isPictureInPictureSupported()
        #endif
    }

    func togglePictureInPicture() {
        setPictureInPicture(!isPictureInPicture)
    }

    /// Asks the embed's <video> to move into, or out of, the floating window.
    ///
    /// evaluateJavaScript runs with a user gesture, which is what WebKit
    /// requires before a video may enter PiP.
    func setPictureInPicture(_ on: Bool) {
        guard let webView, let frame = mediaFrame else { return }
        if on {
            // One window at a time: the one kept ready for leaving the app
            // is put away before WebKit's is asked for, and is ready again
            // if WebKit's does not come.
            leavingWindow.opensOnLeaving = false
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                self.readyLeavingWindow(state: self.state, inPictureInPicture: self.isPictureInPicture)
            }
        }
        let mode = on ? "picture-in-picture" : "inline"
        webView.evaluateJavaScript(
            "var v = document.querySelector('video'); if (v) { v.webkitSetPresentationMode('\(mode)'); } true;",
            in: frame, in: .page) { _ in }
        exitWatch?.cancel()
        exitPending = !on
        if !on { watchForStuckExit() }
    }

    /// Two seconds is long past the system's own animation back, which is
    /// under one; a request that lands is never touched by this.
    private func watchForStuckExit() {
        exitWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, self.exitPending else { return }
            // Away again meanwhile: looked at again on return (didReturn).
            guard UIApplication.shared.applicationState == .active else { return }
            guard self.isPictureInPicture else {
                self.exitPending = false
                return
            }
            self.replaceWebViewStuckInPictureInPicture()
        }
    }

    /// The one way out once WebKit will not let go of the video.
    ///
    /// PiP asked for on the way out of the app may never start (it was
    /// asked for in willLeave until 2026-11-30, and still is before a page
    /// is opened outside the app):
    /// seen on the iPad simulator, every few times out, rotated or not — iOS
    /// held the request until the app next left, and no
    /// `enterpictureinpicture` came. Until it does, WebKit keeps a window
    /// of its own over the whole app, with the video in it, and takes every
    /// touch — and drops the request to come back, so `webkitPresentationMode`
    /// stays 'picture-in-picture'. Without this the player page stayed hidden
    /// for good (mode .pip) behind a video band that was really that window,
    /// and nothing in the app could be pressed.
    ///
    /// Asking again, webkitExitFullscreen, closeAllMediaPresentations and
    /// taking the <video>'s source away were all tried on a stuck player:
    /// none closes that window. It goes with the web view. The song comes
    /// back where it was, with a moment's break in the sound — this is why
    /// it is the last resort.
    private func replaceWebViewStuckInPictureInPicture() {
        guard let videoId = loadedVideoId, webView != nil else { return }
        #if DEBUG
        print("[FocusPlayer] PiP would not end — replacing the web view")
        #endif
        exitPending = false
        let wasPlaying = state == .playing || state == .buffering || playingWhenLeft
        webView?.configuration.userContentController
            .removeScriptMessageHandler(forName: Self.messageName)
        webView?.stopLoading()
        webView = nil
        // Here rather than from the view's make: the view takes this one
        // (hostedWebView), and present() sees the song already loaded.
        _ = hostedWebView()
        webViewGeneration += 1
        rebuildPage(videoId: videoId, playing: wasPlaying)
    }

    /// Leaving the app: into PiP if a song is playing, otherwise paused.
    ///
    /// The rule this enforces is that sound never continues without the
    /// video being visible. YouTube's terms forbid audio-only background
    /// play, and the app declares background audio only so that the PiP
    /// window may keep running. So:
    ///
    /// - while a song plays on screen, a floating window is kept ready,
    ///   and the system opens it as the app goes to the background
    ///   (LeavingWindow) — not for Control Center or the notification
    ///   shade, which only make the app inactive;
    /// - once in the background, anything not in a window is paused;
    /// - back in the app, the window closes onto the player screen.
    func observeLifecycle() {
        guard lifecycleObservers.isEmpty else { return }
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.willLeave() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.didLeave() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.didReturn() }
            },
            // The setting turned off or on (Settings) while a song plays.
            center.addObserver(forName: UserDefaults.didChangeNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.readyLeavingWindow(state: self.state, inPictureInPicture: self.isPictureInPicture)
                }
            }
        ]
        // The window is ready to open exactly while a song plays on screen.
        // The values as they are being set: @Published tells before it
        // changes.
        leavingWatch = $state.combineLatest($isPictureInPicture)
            .sink { [weak self] state, inPictureInPicture in
                self?.readyLeavingWindow(state: state, inPictureInPicture: inPictureInPicture)
            }
        // Its ✕, pressed away from the app: the viewer's own stop. Paused,
        // and still paused on return.
        leavingWindow.onClosed = { [weak self] in
            guard let self else { return }
            self.playingWhenLeft = false
            self.run("player.pauseVideo();")
        }
    }

    /// Whether leaving the app now carries the video out with it: a song
    /// playing on the player screen, and the setting on. Not one already
    /// in WebKit's window — that one goes on by itself.
    private func readyLeavingWindow(state: YTPlayerState, inPictureInPicture: Bool) {
        leavingWindow.opensOnLeaving = autoPictureInPicture && !inPictureInPicture
            && (state == .playing || state == .buffering)
    }

    /// Whether leaving the app should carry the video into PiP. On by
    /// default, as in YouTube's own app; Settings can turn it off.
    static let autoPictureInPictureKey = "player.autoPictureInPicture"
    private var autoPictureInPicture: Bool {
        UserDefaults.standard.object(forKey: Self.autoPictureInPictureKey) as? Bool ?? true
    }

    /// Into PiP now, because the app is about to open something else —
    /// a 악보 page in Safari — and the song should go on over it. Closed
    /// again on return, like a PiP the app started on its way out. Not
    /// subject to the auto-PiP setting: this is asked for, a tap at a time.
    /// Into PiP inside the app, to stay there — the player left for
    /// another tab. Unlike carryIntoPictureInPicture, coming back to the
    /// app does not close it; the window's own buttons do.
    @discardableResult
    func enterPictureInPicture() -> Bool {
        guard state == .playing || state == .buffering, !isPictureInPicture, canPictureInPicture else { return false }
        setPictureInPicture(true)
        return true
    }

    @discardableResult
    func carryIntoPictureInPicture() -> Bool {
        guard state == .playing || state == .buffering, !isPictureInPicture, canPictureInPicture else { return false }
        startedForLeaving = true
        setPictureInPicture(true)
        return true
    }

    /// Nothing is asked for here. This used to ask WebKit for its window
    /// (setPictureInPicture): by now the app is inactive, and iOS refuses a
    /// PiP asked for then — no window came, the video stopped, and WebKit
    /// would not give it back on return. The window that does open is the
    /// one made ready beforehand, which the system opens itself as the app
    /// goes to the background (LeavingWindow).
    private func willLeave() {
        playingWhenLeft = state == .playing || state == .buffering
    }

    private func didLeave() {
        wentToBackground = true
        backgroundPause?.cancel()
        // A moment's grace: PiP that was just requested reports itself a
        // beat later, and pausing first would close it.
        backgroundPause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled else { return }
            guard UIApplication.shared.applicationState == .background else { return }
            if !self.isPictureInPicture, !self.leavingWindow.isOpen,
               self.state == .playing || self.state == .buffering {
                #if DEBUG
                print("[FocusPlayer] background without PiP — paused")
                #endif
                // Not pause(): this one is the app's, and undone on return.
                self.run("player.pauseVideo();")
            }
        }
    }

    private func didReturn() {
        backgroundPause?.cancel()
        // Out in the window the system opened: back onto the player screen.
        leavingWindow.comeBack()
        if startedForLeaving || exitPending {
            startedForLeaving = false
            exitPending = false
            if isPictureInPicture { setPictureInPicture(false) }
        }
        guard wentToBackground else {
            // Control Center or the notification shade, and straight back.
            playingWhenLeft = false
            return
        }
        wentToBackground = false
        checkPageOnReturn()
    }

    /// Back from another app: the song goes on, on a page that answers.
    ///
    /// Paused for leaving (no PiP to carry it), it stayed paused, which read
    /// as broken. And iOS can leave a page that no longer answers: nothing
    /// reports that, so it took 「다시 시도」 to find out. Asked here instead,
    /// and rebuilt in place if it does not answer, from where the song was.
    private func checkPageOnReturn() {
        guard let webView, let videoId = loadedVideoId else {
            playingWhenLeft = false
            return
        }
        let wanted = playingWhenLeft
        // Still being built: a fresh look now the app is here to load it.
        guard documentReady else {
            if wanted { resume?.playing = true }
            playingWhenLeft = false
            if errorWasWatchdog {
                errorMessage = nil
                errorWasWatchdog = false
                canRetryLoad = false
            }
            recoveredAutomatically = false
            watchForSilentFailure(videoId: videoId)
            return
        }
        let noAnswer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, !Task.isCancelled, self.loadedVideoId == videoId else { return }
            #if DEBUG
            print("[FocusPlayer] page did not answer on return — rebuilding")
            #endif
            self.playingWhenLeft = false
            self.rebuildPage(videoId: videoId, playing: wanted)
        }
        webView.evaluateJavaScript(
            "window.player && player.getPlayerState ? player.getPlayerState() : -9"
        ) { [weak self] result, error in
            noAnswer.cancel()
            guard let self, self.loadedVideoId == videoId else { return }
            self.playingWhenLeft = false
            let answer = (result as? NSNumber)?.intValue ?? -9
            if error != nil || answer == -9 || self.errorWasWatchdog
                || self.errorCode.map(Self.isWorthRetrying) == true {
                #if DEBUG
                print("[FocusPlayer] page unwell on return (\(answer)) — rebuilding")
                #endif
                self.rebuildPage(videoId: videoId, playing: wanted)
            } else if wanted, !self.didEnd,
                      ![YTPlayerState.playing, .buffering, .ended].contains(YTPlayerState(rawValue: answer)) {
                self.play()
            }
        }
    }
}

// MARK: - Navigation

extension PlayerCoordinator: WKNavigationDelegate {

    /// Takes WebKit's own double-tap out of the way, once the page exists.
    ///
    /// WKWebView carries an internal double-tap recogniser for its zoom, on
    /// a content view it builds only after a page loads. It claimed every
    /// double-tap first, so the skip recogniser never fired — verified by
    /// the log: a double-tap produced YouTube's control overlay and no seek
    /// at all. The player page cannot be zoomed (its viewport forbids it),
    /// so WebKit's double-tap had nothing to do anyway; disabling it lets
    /// ours through, and single taps reach the player sooner as a side
    /// effect, since they no longer wait to rule out a double.
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.yieldDoubleTap(in: webView) }
    }

    private func yieldDoubleTap(in root: UIView) {
        for recognizer in root.gestureRecognizers ?? [] {
            guard let tap = recognizer as? UITapGestureRecognizer,
                  tap.numberOfTapsRequired == 2,
                  tap.delegate !== self else { continue }
            tap.isEnabled = false
        }
        for child in root.subviews { yieldDoubleTap(in: child) }
    }

    /// iOS ends the page's web process to reclaim memory — commonly while
    /// the app sits in the background — and the view stays on screen,
    /// empty. Without this the next song was sent to a page that no longer
    /// existed. The song that was showing is served again.
    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in
            #if DEBUG
            print("[FocusPlayer] web content process ended — serving the page again")
            #endif
            guard let videoId = self.loadedVideoId else {
                self.documentReady = false
                self.isReady = false
                self.state = .unstarted
                return
            }
            // Away, it is built paused: no sound without the video on screen.
            // Coming back plays it, if it was playing (checkPageOnReturn).
            let onScreen = UIApplication.shared.applicationState == .active
            let wasPlaying = self.state == .playing || self.state == .buffering || self.playingWhenLeft
            self.rebuildPage(videoId: videoId, playing: onScreen && wasPlaying)
        }
    }

    /// A refused connection to the loopback port produces no error page, just
    /// a black view — which is what a stale port looked like. Rebuild the
    /// server once and retry before falling back.
    nonisolated func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        Task { @MainActor in
            guard let videoId = self.loadedVideoId else { return }
            guard !self.hasRetriedLoad else {
                self.loadFallback(videoId: videoId)
                return
            }
            self.hasRetriedLoad = true
            LocalPlayerServer.shared.stop()
            self.serve(videoId: videoId)
        }
    }
}

// MARK: - WKScriptMessageHandler

extension PlayerCoordinator: WKScriptMessageHandler {

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        // WebKit delivers these on the main thread, so read them there
        // rather than hopping — a Task defers every player event by a turn,
        // including ENDED, which is the one that has to paint before
        // YouTube's suggestion grid can.
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any],
                  let event = body["event"] as? String else { return }
            self.handle(event: event, body: body, frame: message.frameInfo)
        }
    }

    private func handle(event: String, body: [String: Any], frame: WKFrameInfo) {
        #if DEBUG
        if event != "time" { print("[FocusPlayer] \(event) \(body)") }
        #endif
        switch event {
        case "ready":
            documentReady = true
            noteAlive()
            if let d = body["duration"] as? Double { duration = d }
            if let resume {
                self.resume = nil
                startsByItself = false
                pickUp(resume)
            } else if startsByItself {
                startsByItself = false
                startIfStillWaiting()
            }

        case "state":
            let raw = (body["state"] as? Int) ?? -1
            state = YTPlayerState(rawValue: raw) ?? .unstarted
            // Paused in the floating window: the viewer's own pause.
            if state == .paused, isPictureInPicture { playingWhenLeft = false }
            if state != .unstarted { noteAlive() }
            if let d = body["duration"] as? Double, d > 0 { duration = d }

            if state == .ended { songEnded() }

        case "time":
            if let t = body["t"] as? Double {
                currentTime = t
                maxTimeReached = max(maxTimeReached, t)
                if t > 0 { noteAlive() }
                // Past the section's end — reported once a second, so it
                // turns back within a second of B.
                if let a = loopStart, let b = loopEnd, t >= b {
                    seek(to: a)
                    currentTime = a
                } else if let end = songEnd {
                    // The song's own end, before the video's: over, as
                    // if the video had ended there — within a second.
                    if t < end {
                        passedSongEnd = false
                    } else if !passedSongEnd {
                        passedSongEnd = true
                        #if DEBUG
                        print("[FocusPlayer] song end \(Int(end))s reached at \(Int(t))s")
                        #endif
                        songEnded()
                    }
                }
            }
            if let d = body["duration"] as? Double, d > 0 { duration = d }

        case "media":
            // The embed's <video> exists; remember which frame holds it.
            mediaFrame = frame
            canPictureInPicture = (body["pip"] as? Bool ?? false)
                && Self.systemSupportsPictureInPicture

        case "remote":
            onRemoteTrack?((body["action"] as? String) == "next")

        case "pipSettled":
            #if DEBUG
            print("[FocusPlayer] pip settled \(CACurrentMediaTime())")
            #endif
            pictureInPictureSettled.send()

        case "pip":
            isPictureInPicture = (body["mode"] as? String) == "picture-in-picture"
            if !isPictureInPicture { exitPending = false }
            #if DEBUG
            print("[FocusPlayer] pip \(isPictureInPicture) \(CACurrentMediaTime())")
            #endif

        case "error":
            let code = (body["code"] as? Int) ?? -1
            errorMessage = Self.describeError(code)
            errorCode = code
            errorWasWatchdog = false
            isEmbedBlocked = [101, 150, 152].contains(code)
            canRetryLoad = Self.isWorthRetrying(code)
            // YouTube has answered, so the watchdog has nothing left to
            // guess at — and must not overwrite a specific reason with a
            // vague one a few seconds later.
            readinessWatchdog?.cancel()

        default:
            break
        }
    }

    /// A fault of the moment, not of the video: an invalid id, a removed
    /// video and a blocked embed will say the same again.
    private static func isWorthRetrying(_ code: Int) -> Bool {
        ![2, 100, 101, 150, 152].contains(code)
    }

    /// YouTube IFrame API error codes.
    private static func describeError(_ code: Int) -> String {
        switch code {
        case 2:            return "That video ID isn't valid."
        case 5:            return "영상을 재생하지 못했습니다. 다시 시도해 보세요."
        case 100:          return "That video was removed or made private."
        case 101, 150, 152:
            // 152 is undocumented but behaves the same: embedded playback is
            // restricted outside youtube.com. Extremely common on CCM uploads.
            return "이 영상은 앱에서 재생할 수 없도록 설정되어 있습니다."
        default:           return "재생 중 문제가 생겼습니다 (\(code)). 다시 시도해 보세요."
        }
    }
}


extension PlayerCoordinator: UIGestureRecognizerDelegate {
    /// Alongside the page's own recognisers, never instead of them.
    nonisolated func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}
