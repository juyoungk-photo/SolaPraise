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
    /// Set when PiP was started by leaving the app, so returning can put
    /// the video back where it was. A PiP the viewer started stays.
    private var startedForLeaving = false
    /// Out of PiP was asked for and the video has not said it is back.
    /// Kept until it does: WebKit can ignore the request — see
    /// replaceWebViewStuckInPictureInPicture.
    private var exitPending = false
    private var exitWatch: Task<Void, Never>?
    /// Where to pick up in a replaced web view, once its player is ready.
    private var resumeAt: Double?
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
        loadedVideoId = videoId
        hasRetriedLoad = false
        recoveredAutomatically = false

        if isFirst {
            serve(videoId: videoId)
            watchForSilentFailure(videoId: videoId)
        } else {
            load(videoId: videoId)
        }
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
            for second in 1...14 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled,
                      self.loadedVideoId == videoId else { return }
                if self.isAlive { return }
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
        errorMessage = nil
        errorCode = nil
        errorWasWatchdog = false
        canRetryLoad = false
        isReady = false
        hasRetriedLoad = false
        LocalPlayerServer.shared.stop()
        serve(videoId: videoId)
        watchForSilentFailure(videoId: videoId)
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
            if let port,
               let url = URL(string: "http://localhost:\(port)/player.html?v=\(videoId)&autoplay=\(self.pendingAutoplay ? 1 : 0)") {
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
            responseHTML: PlayerPage.html(config: .init(videoId: videoId, autoplay: pendingAutoplay))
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
    ///   was left.
    func load(videoId: String, start: Double = 0) {
        reportLeaving()
        // Whoever asks — the next song, a tap in the queue, PiP carrying on —
        // this is now the song, watched like any other. Callers that came
        // straight here used to leave `loadedVideoId` on the last song, so a
        // failure was checked against the wrong one, or not at all.
        loadedVideoId = videoId
        hasRetriedLoad = false
        recoveredAutomatically = false
        watchForSilentFailure(videoId: videoId)
        didEnd = false
        errorMessage = nil
        errorCode = nil
        errorWasWatchdog = false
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

    /// Queues without autoplaying — used when the user should press play.
    func cue(videoId: String) {
        didEnd = false
        maxTimeReached = 0
        currentTime = 0
        run("player.cueVideoById('\(escape(videoId))');")
    }

    func play()  { run("player.playVideo();") }
    func pause() { run("player.pauseVideo();") }
    func stop()  { run("player.stopVideo();") }

    func seek(to seconds: Double) {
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
        webView = nil
        loadedVideoId = nil
        documentReady = false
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
        resumeAt = nil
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
    /// PiP asked for on the way out of the app (willLeave) may never start:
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
    /// it is the last resort, and the document is otherwise never rebuilt.
    private func replaceWebViewStuckInPictureInPicture() {
        guard let videoId = loadedVideoId, webView != nil else { return }
        #if DEBUG
        print("[FocusPlayer] PiP would not end — replacing the web view")
        #endif
        exitPending = false
        resumeAt = currentTime
        webView?.configuration.userContentController
            .removeScriptMessageHandler(forName: Self.messageName)
        webView?.stopLoading()
        webView = nil
        documentReady = false
        mediaFrame = nil
        canPictureInPicture = false
        // Here rather than from the view's make: the view takes this one
        // (hostedWebView), and present() sees the song already loaded.
        _ = hostedWebView()
        serve(videoId: videoId)
        webViewGeneration += 1
        // While `state` still says playing: PlayerHost brings the page back.
        isPictureInPicture = false
        state = .unstarted
        isReady = false
        currentTime = 0
        watchForSilentFailure(videoId: videoId)
    }

    /// Leaving the app: into PiP if a song is playing, otherwise paused.
    ///
    /// The rule this enforces is that sound never continues without the
    /// video being visible. YouTube's terms forbid audio-only background
    /// play, and the app declares background audio only so that the PiP
    /// window may keep running. So:
    ///
    /// - on the way out (resign active), a playing video is moved to PiP;
    /// - once in the background, anything not in PiP is paused.
    ///
    /// Resign-active also fires for Control Center and the notification
    /// shade, which is why PiP is only *started* there — the pause waits
    /// for an actual move to the background, and coming straight back
    /// closes the window again.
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
            }
        ]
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

    private func willLeave() {
        guard state == .playing, !isPictureInPicture,
              canPictureInPicture, autoPictureInPicture else { return }
        startedForLeaving = true
        setPictureInPicture(true)
    }

    private func didLeave() {
        backgroundPause?.cancel()
        // A moment's grace: PiP that was just requested reports itself a
        // beat later, and pausing first would close it.
        backgroundPause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled else { return }
            guard UIApplication.shared.applicationState == .background else { return }
            if !self.isPictureInPicture, self.state == .playing || self.state == .buffering {
                #if DEBUG
                print("[FocusPlayer] background without PiP — paused")
                #endif
                self.pause()
            }
        }
    }

    private func didReturn() {
        backgroundPause?.cancel()
        if startedForLeaving || exitPending {
            startedForLeaving = false
            exitPending = false
            if isPictureInPicture { setPictureInPicture(false) }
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
            self.documentReady = false
            self.isReady = false
            self.state = .unstarted
            guard let videoId = self.loadedVideoId else { return }
            self.hasRetriedLoad = false
            self.serve(videoId: videoId)
            self.watchForSilentFailure(videoId: videoId)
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
            if let resumeAt {
                self.resumeAt = nil
                seek(to: resumeAt)
            }

        case "state":
            let raw = (body["state"] as? Int) ?? -1
            state = YTPlayerState(rawValue: raw) ?? .unstarted
            if state != .unstarted { noteAlive() }
            if let d = body["duration"] as? Double, d > 0 { duration = d }

            if state == .ended {
                // 연습: the song, or the section, again — before anything
                // moves on to the next one.
                if repeatsSong || loopStart != nil {
                    seek(to: loopEnd != nil ? (loopStart ?? 0) : 0)
                    play()
                    return
                }
                // In PiP the end card cannot be seen, and stopping would
                // close the floating window. Carry on to the next song
                // instead; YouTube's grid is drawn in the page, not in PiP.
                if advanceAtEnd?() == true {
                    return
                }
                // THE critical line. Stop before YouTube can paint its
                // end-screen grid, then let SwiftUI cover the player.
                stop()
                didEnd = true
            }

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
            // YouTube has answered, so the watchdog has nothing left to
            // guess at — and must not overwrite a specific reason with a
            // vague one a few seconds later.
            readinessWatchdog?.cancel()

        default:
            break
        }
    }

    /// YouTube IFrame API error codes.
    private static func describeError(_ code: Int) -> String {
        switch code {
        case 2:            return "That video ID isn't valid."
        case 5:            return "This video can't play in the embedded player."
        case 100:          return "That video was removed or made private."
        case 101, 150, 152:
            // 152 is undocumented but behaves the same: embedded playback is
            // restricted outside youtube.com. Extremely common on CCM uploads.
            return "이 영상은 앱에서 재생할 수 없도록 설정되어 있습니다."
        default:           return "The player hit an unexpected error (\(code))."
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
