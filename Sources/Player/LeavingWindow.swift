//
//  LeavingWindow.swift
//  SolaPraise
//
//  The floating window a playing video goes on in when the app is left —
//  Home, another app, a notification tapped — without anything pressed
//  first (user, 2026-11-30: 「다른 앱으로 갈때 현재 플레이어가 자동으로
//  PiP로」).
//
//  Why it is not WebKit's own window. That one (setPictureInPicture) can
//  only be *asked for*, and the app learns it is being left when it is
//  already inactive: iOS refuses a PiP asked for then. Measured on an
//  iPad (27.2) and on the 26.4 and 27.2 simulators: the <video> reports
//  'picture-in-picture', no window ever comes, and on return WebKit would
//  not let go of it — the web view had to be replaced. A PiP started while
//  the app is in use carries on outside it, which is why this looked as if
//  it ought to work. Putting the video into WebKit's fullscreen on the way
//  out, for the system to take from there, was tried too: it paused.
//
//  What iOS does start by itself is a window the app has *ready* before it
//  leaves (canStartPictureInPictureAutomaticallyFromInline). WebKit has no
//  such window to offer for a <video>, so the app keeps one of its own —
//  the kind made for a call's picture, whose content is any view — and
//  the web view itself moves into it as the window opens, and back when
//  the app is returned to. The page never knows: the same document, the
//  same player, the song where it was. On the iPad the video went on over
//  Safari with nothing pressed.
//
//  The window has the system's two buttons and no others: back to the
//  app, and ✕. Its ✕ pauses — sound never goes on with no picture.
//
//  Both devices: there is no device branch here. Not on the Mac, where an
//  app set aside is still on screen; and not in a simulator, which has no
//  PiP of this kind (isPictureInPictureSupported) — there, as wherever the
//  window cannot open, leaving pauses and returning plays on.
//

import AVKit
import UIKit

/// What FocusPlayerView puts on screen: where the web view is while the
/// app is in use, and the place the floating window grows out of and
/// comes back to.
final class PlayerWebHolder: UIView {
    func hold(_ web: UIView) {
        if web.superview !== self {
            web.removeFromSuperview()
            addSubview(web)
        }
        web.frame = bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }
}

@MainActor
final class LeavingWindow: NSObject {

    static var isSupported: Bool {
        !MacSupport.isMac && AVPictureInPictureController.isPictureInPictureSupported()
    }

    /// The video is in the window, outside the app.
    private(set) var isOpen = false
    /// Closed with the window's own ✕, the app still away.
    var onClosed: (() -> Void)?

    private let content = AVPictureInPictureVideoCallViewController()
    private var controller: AVPictureInPictureController?
    private weak var holder: PlayerWebHolder?
    private weak var web: UIView?
    /// The window is closing because the app is come back to, or the
    /// song is over — not because its ✕ was pressed.
    private var comingBack = false

    /// The web view's place on screen, each time the player screen is
    /// built. The window is made for that place when it is wanted.
    func attach(holder: PlayerWebHolder, web: UIView) {
        guard Self.isSupported else { return }
        self.holder = holder
        self.web = web
        guard !isOpen else { return }
        // Made again for the new place.
        drop()
        make()
    }

    /// Whether leaving the app now would open the window: true only
    /// while a song plays on screen. The system decides as the app goes,
    /// with no time to be asked — so the window *exists* only while it is
    /// wanted, rather than existing with its switch off
    /// (canStartPictureInPictureAutomaticallyFromInline): made once and
    /// switched, an iPad simulator opened it over a video that had not
    /// started. On an iPad, a song paused and the app left: no window.
    var opensOnLeaving = false {
        didSet {
            guard opensOnLeaving != oldValue, !isOpen else { return }
            if opensOnLeaving { make() } else { drop() }
        }
    }

    private func make() {
        guard opensOnLeaving, controller == nil, let holder, web != nil else { return }
        content.preferredContentSize = CGSize(width: 1280, height: 720)
        content.view.backgroundColor = .black
        let made = AVPictureInPictureController(contentSource: .init(
            activeVideoCallSourceView: holder, contentViewController: content))
        made.canStartPictureInPictureAutomaticallyFromInline = true
        made.delegate = self
        controller = made
    }

    private func drop() {
        controller?.delegate = nil
        controller = nil
    }

    /// Back in the app, or nothing left to show: the window closes and
    /// the video is on the player screen again.
    func comeBack() {
        guard isOpen, let controller else { return }
        comingBack = true
        controller.stopPictureInPicture()
    }

    /// The player is gone: no window, and none to open.
    func detach() {
        if isOpen {
            comingBack = true
            controller?.stopPictureInPicture()
        }
        isOpen = false
        drop()
        // Not left behind in the window's own view.
        if let web, web.superview === content.view { web.removeFromSuperview() }
        holder = nil
        web = nil
    }

    private func putBack() {
        if let web, let holder { holder.hold(web) }
    }
}

extension LeavingWindow: AVPictureInPictureControllerDelegate {

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            #if DEBUG
            print("[LeavingWindow] opening")
            #endif
            isOpen = true
            comingBack = false
            guard let web else { return }
            web.removeFromSuperview()
            content.view.addSubview(web)
            web.frame = content.view.bounds
            web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        MainActor.assumeIsolated {
            #if DEBUG
            print("[LeavingWindow] would not open: \(error.localizedDescription)")
            #endif
            isOpen = false
            putBack()
            drop()
            make()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated {
            // The window's 「back to the app」, or comeBack(): the video is
            // where the window flies back to before it gets there.
            comingBack = true
            putBack()
        }
        completionHandler(true)
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            #if DEBUG
            print("[LeavingWindow] closed, \(comingBack ? "back in the app" : "by its ✕")")
            #endif
            let byItsClose = !comingBack
            isOpen = false
            comingBack = false
            putBack()
            // Made again, if it is still wanted: for what changed while
            // it was open — a song paused, the setting turned off, the
            // player screen built again in another place.
            drop()
            make()
            if byItsClose { onClosed?() }
        }
    }
}
