//
//  HomeVideos.swift
//  SolaPraise
//
//  The home screen's videos, asked of the store by channel — and the 말씀
//  tab's, which had the same list for the same few channels.
//
//  WHY THIS EXISTS: the home screen held every cached video — a `@Query`
//  of the whole table — for the handful of channels its cards and bars
//  read: 시편 듣기's, 매일성경's, a card's. The store reads such a list
//  again after every save, and a feed coming in saves channel by channel:
//  the 찬양 tab's thousands of rows read again, dozens of times, by a
//  screen that shows none of them, while that tab was opening (user,
//  2026-11-27: 「스크롤이 부드럽게 되는데 수 초의 시간이 걸렸어」).
//
//  Now a channel's videos are asked for when a card first wants them and
//  kept (`Kept`). After a save the store is asked only *which* rows those
//  channels have — identifiers, no row read — and what is kept is let go,
//  and the screen drawn again, only when that has changed. A save of
//  another tab's videos costs the home screen a question and no drawing.
//
//  The predicate is the plainest there is, one channel's id — the forms
//  that take a set of ids are the ones a store has refused
//  (WorshipVideos). Foundation, Combine and SwiftData only:
//  Tools/check-home-videos.swift puts every question here to a store of
//  made-up rows, beside the plain reading it replaced.
//

import Combine
import CoreData
import Foundation
import SwiftData

enum HomeVideos {

    private static let newestFirst = [SortDescriptor(\CachedVideo.publishedAt, order: .reverse)]

    /// One channel's videos, newest first.
    static func videos(ofChannel id: String, in context: ModelContext) -> [CachedVideo] {
        let descriptor = FetchDescriptor<CachedVideo>(predicate: #Predicate { $0.channelId == id }, sortBy: newestFirst)
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Which rows a channel has: the store's names for them, no row read.
    /// Nil when the store would not say — taken as changed.
    ///
    /// In no order: names asked for in an order, with changes not yet
    /// saved counted in, the store refuses outright
    /// (`sortingPendingChangesWithIdentifiers`) — and a refusal read as
    /// "changed" would have let everything go at every save, quietly.
    static func rows(ofChannel id: String, in context: ModelContext) -> Set<PersistentIdentifier>? {
        let descriptor = FetchDescriptor<CachedVideo>(predicate: #Predicate { $0.channelId == id })
        return (try? context.fetchIdentifiers(descriptor)).map(Set.init)
    }

    /// No video cached at all: a first launch, before any feed came in.
    static func none(in context: ModelContext) -> Bool {
        var one = FetchDescriptor<CachedVideo>()
        one.fetchLimit = 1
        return ((try? context.fetchCount(one)) ?? 0) == 0
    }

    /// A store was saved to: time to ask whether what is kept still
    /// stands. At most twice a second, however fast a feed saves, and on
    /// the main queue — a scroll in progress does not hold it back, as a
    /// run loop's default mode would. From the store's own notices: Core
    /// Data's, which SwiftData saves through, and SwiftData's (not sent on
    /// iOS 17).
    static let saved: AnyPublisher<Void, Never> = {
        let center = NotificationCenter.default
        return center.publisher(for: .NSManagedObjectContextDidSave).map { _ in () }
            .merge(with: center.publisher(for: ModelContext.didSave).map { _ in () })
            .throttle(for: .milliseconds(500), scheduler: DispatchQueue.main, latest: true)
            .share()
            .eraseToAnyPublisher()
    }()

    /// What the home screen holds of the store between saves: its
    /// channels' videos, as they were when asked for.
    ///
    /// A box the screen does not watch: filling it while drawing draws
    /// nothing again. The screen draws again when `letGoOfChanged` says
    /// something was let go.
    final class Kept {
        private var kept: [String: (videos: [CachedVideo], rows: Set<PersistentIdentifier>)] = [:]

        /// The channels asked for so far.
        var channels: Set<String> { Set(kept.keys) }

        /// A channel's videos, newest first: asked of the store the first
        /// time, and again after `letGoOfChanged` let them go.
        ///
        /// A row the store has dropped since is left out, not read: its
        /// title is gone with it, and reading one stops the app. That is
        /// the half second between a save and the question after it.
        func videos(ofChannel id: String, in context: ModelContext) -> [CachedVideo] {
            if let have = kept[id]?.videos {
                return have.contains { $0.modelContext == nil } ? have.filter { $0.modelContext != nil } : have
            }
            let found = HomeVideos.videos(ofChannel: id, in: context)
            kept[id] = (found, Set(found.map(\.persistentModelID)))
            return found
        }

        /// Lets go of each channel whose rows in the store are no longer
        /// the ones kept — a video come or gone. True when any was: the
        /// screen is to be drawn again. A row whose title or live state
        /// changed is the same row, and says so itself.
        func letGoOfChanged(in context: ModelContext) -> Bool {
            var changed = false
            for (id, have) in kept where HomeVideos.rows(ofChannel: id, in: context) != have.rows {
                kept[id] = nil
                changed = true
            }
            return changed
        }
    }
}
