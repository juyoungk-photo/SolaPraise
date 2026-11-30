//
//  FocusPlayerView.swift
//  SolaPraise
//
//  A real YouTube IFrame Player API embed, with a JS→Swift message bridge.
//
//  Two defects in PraiseTheLord's YouTubePlayerView are fixed here:
//    1. It had no JS bridge at all, so ENDED was unobservable.
//    2. Its updateUIView reloaded the whole HTML string on every SwiftUI
//       update, restarting playback. Here, changing the video calls
//       loadVideoById on the live player instead.
//

import SwiftUI
import WebKit

struct FocusPlayerView: UIViewRepresentable {

    let videoId: String
    var autoplay: Bool = true
    @ObservedObject var coordinator: PlayerCoordinator

    /// The web view belongs to the coordinator, so the same document survives
    /// being moved between presentations — full screen, mini player, and back.
    ///
    /// It is shown inside a holder rather than as the view itself: when the
    /// app is left with a song playing, the web view moves into the floating
    /// window and back (LeavingWindow), and the holder is the place it left.
    func makeUIView(context: Context) -> PlayerWebHolder {
        let holder = PlayerWebHolder()
        holder.backgroundColor = .black
        coordinator.host(in: holder)
        coordinator.present(videoId: videoId, autoplay: autoplay)
        return holder
    }

    func updateUIView(_ holder: PlayerWebHolder, context: Context) {
        coordinator.present(videoId: videoId, autoplay: autoplay)
    }

    // Deliberately no dismantleUIView: the view is reused rather than
    // destroyed, and removing the message handler here would kill the player
    // every time it changed presentation. Teardown is PlayerCoordinator's
    // detach(), called when playback actually ends.

    // The player document itself is PlayerPage, built from FocusPlayerKit.
}
