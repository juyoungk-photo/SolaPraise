//
//  FeedRefreshPolicy.swift
//  SolaPraise
//
//  When arriving at a feed fetches it again.
//
//  WHY: 찬양 fetched every channel each time the tab appeared, and every save
//  of that fetch redrew all the tabs behind it — so the moment you came to
//  scroll was the moment the main thread was busiest. A feed fetched a moment
//  ago has nothing new. A pull always fetches; this is only for arriving.
//

import Foundation

enum FeedRefreshPolicy {
    static let interval: TimeInterval = 15 * 60

    /// - Parameters:
    ///   - last: when this feed was last fetched, if ever.
    ///   - newestAddition: the latest a channel or topic was added to it —
    ///     something added since has nothing to show until it is fetched.
    static func isDue(last: Date?, newestAddition: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        if let newestAddition, newestAddition > last { return true }
        // A clock set back must not hold the feed until it catches up.
        return now < last || now.timeIntervalSince(last) >= interval
    }
}
