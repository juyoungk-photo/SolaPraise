//
//  WorshipVideos.swift
//  SolaPraise
//
//  The 찬양 tab's videos, asked of the store for what is used.
//
//  WHY THIS EXISTS: the tab held every cached video — a `@Query` of the
//  whole table — and picked its own out of them as it drew. The store reads
//  such a list again after every save, and a feed coming in saves channel
//  by channel: thousands of rows read again, dozens of times, while the tab
//  opened. Those were the seconds before a scroll went smoothly (user,
//  2026-11-27). Now each use asks for what it needs — the list its first
//  120, completion its 500, a search its twenty — and only the song index,
//  when the count has changed, for all of them.
//
//  Asking is not free either — a fetch is a pass over the table and a few
//  hundred rows made, whatever its limit — so the list is asked for once a
//  save, not once a drawing: `saves` counts them, and what was asked is
//  kept until the count moves (the first version asked at every drawing,
//  twice a save, and was slower than the `@Query` it replaced).
//
//  A predicate the store cannot run does not fail quietly into an empty
//  tab: the rows are read plainly and asked here instead (`fetch`).
//
//  Foundation and SwiftData only: Tools/check-worship-videos.swift runs
//  every question here against a store of made-up rows, beside the plain
//  reading it replaced. Which forms of a predicate the store takes was
//  found by trying — `channelId ?? ""` inside `contains` and a forced
//  unwrap are both refused, the first by an exception nothing can catch.
//

import CoreData
import Foundation
import SwiftData

/// How long a video runs, as a thing you can ask for.
///
/// The 찬양 feed carries both four-minute songs and three-hour continuous
/// sets, and they are wanted at different moments: one to learn or rehearse,
/// the other to leave playing. Read from the video's own duration, so unlike
/// the genre filter it does not depend on an uploader having written the
/// right word in the title.
enum WorshipLength: String, CaseIterable, Identifiable {
    /// 찬양곡 first: the usual, and the menu's top line (user, 2026-11-20).
    /// 소식·기타 last: what the channels put up that is no song — a
    /// conference's invitation, an arrangement's tutorial, a sermon clip.
    /// Out of the songs, and kept where they can be found (user,
    /// 2026-11-25).
    case song, all, set, news

    var id: String { rawValue }

    var title: String {
        switch self {
        case .song: return "찬양곡"
        case .all:  return "모든 길이"
        case .set:  return "긴 묶음"
        case .news: return "소식·기타"
        }
    }

    /// What the menu's chip shows: a song, everything, a long set — not a
    /// clock, as it chooses what kind of video rather than a time.
    var symbol: String {
        switch self {
        case .song: return "music.note"
        case .all:  return "square.grid.2x2"
        case .set:  return "music.note.list"
        case .news: return "megaphone"
        }
    }

    /// A song, a set, or anything, by the video's length — and for a
    /// song by its title too: a clip that says 「#shorts」 is not a song to
    /// sing, a minute long or two (FeedFilter.isSongLength).
    func matches(seconds: Int?, title: String) -> Bool {
        switch self {
        case .all:  return true
        case .song: return FeedFilter.isSongLength(seconds: seconds, title: title)
        case .set:  return (seconds ?? 0) > FeedFilter.longestSongSeconds
        // Any length but a Short's: a Short is a song's clip, not news.
        // Which of them is no song is the index's to say (LatestSong.others).
        case .news: return (seconds ?? .max) > FeedFilter.shortsSeconds && !FeedFilter.saysShort(title)
        }
    }
}

enum WorshipVideos {

    private static let newestFirst = [SortDescriptor(\CachedVideo.publishedAt, order: .reverse)]
    private static let topicSearch = CachedVideo.Source.topicSearch.rawValue

    // MARK: - When the store changes

    /// How many times a store has been saved to since the app began: what
    /// was asked of the store is good until this moves. Heard from the
    /// store's own notices — Core Data's, which SwiftData saves through,
    /// and SwiftData's (not sent on iOS 17). Tools/check-worship-videos
    /// saves and listens: a system that stops sending both fails there.
    static var saves: Int { SaveCount.shared.value }

    private final class SaveCount: @unchecked Sendable {
        static let shared = SaveCount()
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }

        private init() {
            for name in [Notification.Name.NSManagedObjectContextDidSave, ModelContext.didSave] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    self.lock.withLock { self.count &+= 1 }
                }
            }
        }
    }

    /// Begins counting saves. Asked once before the first thing is kept:
    /// a save before anyone listened was not counted.
    static func watchSaves() { _ = SaveCount.shared }

    /// How many videos the store holds, the tab's or not: what is built
    /// from all of them (the song index, completion) is built again when
    /// this changes. Counted by the store; no row is read.
    static func count(in context: ModelContext) -> Int {
        (try? context.fetchCount(FetchDescriptor<CachedVideo>())) ?? 0
    }

    // MARK: - The tab's videos

    /// The tab's videos — its channels' and its topic searches' — newest
    /// first; the first `limit` of them, or all.
    static func all(channels: Set<String>, limit: Int? = nil, in context: ModelContext) -> [CachedVideo] {
        let ids = Array(channels), topicSearch = topicSearch
        var descriptor = FetchDescriptor<CachedVideo>(predicate: #Predicate { video in
            video.sourceRaw == topicSearch || (video.channelId.flatMap { ids.contains($0) } ?? false)
        }, sortBy: newestFirst)
        descriptor.fetchLimit = limit
        return fetch(descriptor, in: context) { video in
            video.sourceRaw == topicSearch || (video.channelId.map(channels.contains) ?? false)
        }
    }

    /// A video as a search reads it: what it is called, and which it is.
    struct Title {
        let id: String
        let title: String
    }

    /// Every one of the tab's videos by its title, newest first — what a
    /// search goes through for each letter typed. Values, not the store's
    /// rows: kept while the rows change under it, a title here can only
    /// be out of date.
    static func titles(channels: Set<String>, in context: ModelContext) -> [Title] {
        all(channels: channels, in: context).map { Title(id: $0.videoId, title: $0.title) }
    }

    /// These videos, in the order asked for; one the store no longer has
    /// is left out.
    static func videos(ids: [String], in context: ModelContext) -> [CachedVideo] {
        guard !ids.isEmpty else { return [] }
        let descriptor = FetchDescriptor<CachedVideo>(predicate: #Predicate { ids.contains($0.videoId) })
        let wanted = Set(ids)
        let found = fetch(descriptor, in: context) { wanted.contains($0.videoId) }
        let byId = Dictionary(found.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }

    // MARK: - The browse feed

    /// What the 최신 list is narrowed by.
    struct Browse: Equatable {
        /// The tab's channels.
        var channels: Set<String>
        /// One channel alone, from the channel chip.
        var channel: String?
        /// A saved topic's query, lowercased: titles that have it.
        var topic: String?
        var length: WorshipLength
        /// Clips standing for a song that has no full upload
        /// (`SongIndex.Built.standIns`).
        var standIns: Set<String> = []
        /// 안내 · 공지 · 예고편 out, as 설정 › 피드·찬양 검색 says.
        var skipsNotices = true

        func shows(_ video: CachedVideo) -> Bool {
            if video.isPinned { return false }
            if let channel {
                guard video.channelId == channel else { return false }
            } else {
                // Topic-search results belong here too: they were fetched
                // for 찬양 and have no channel in the whitelist.
                let inFeed = video.channelId.map(channels.contains) ?? false
                    || video.sourceRaw == WorshipVideos.topicSearch
                guard inFeed else { return false }
                if let topic, !video.title.lowercased().contains(topic) { return false }
            }
            // A clip standing for a song that has no full upload is that
            // song here, under 찬양곡 as under 모든 길이.
            guard length.matches(seconds: video.durationSeconds, title: video.title)
                    || (length == .song && standIns.contains(video.videoId)) else { return false }
            // A stream not yet aired has no length and is not a song; one
            // live now is a set, not a song.
            switch length {
            case .all: break
            case .song: if video.isUpcoming || video.broadcastRaw == "live" { return false }
            case .set: if video.isUpcoming { return false }
            // 소식·기타 is where a notice belongs: the setting keeps
            // them out of the songs, not out of here.
            case .news: return true
            }
            return !(skipsNotices && FeedFilter.isNotice(video.title))
        }
    }

    /// The browse feed: the newest `cap` videos the scope shows.
    ///
    /// The store narrows by what it can — pinned, channel, a set's length —
    /// and hands over a page; the rest of the scope (a title, a broadcast
    /// not yet aired) is asked here. A page that was full and still held
    /// fewer than `cap` is asked for again, four times as deep: three
    /// times the cap does for the usual feed, and 긴 묶음 or a quiet
    /// channel never reads further than it has to.
    static func browse(_ scope: Browse, cap: Int, firstPage: Int? = nil, in context: ModelContext) -> [CachedVideo] {
        let ids = Array(scope.channels), topicSearch = topicSearch
        // -1 is every length: only a set can be told by its seconds alone.
        let floor = scope.length == .set ? FeedFilter.longestSongSeconds : -1
        var descriptor: FetchDescriptor<CachedVideo>
        if let one = scope.channel {
            descriptor = FetchDescriptor(predicate: #Predicate { video in
                !video.isPinned && video.channelId == one && (video.durationSeconds ?? 0) > floor
            }, sortBy: newestFirst)
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { video in
                !video.isPinned && (video.durationSeconds ?? 0) > floor
                    && (video.sourceRaw == topicSearch || (video.channelId.flatMap { ids.contains($0) } ?? false))
            }, sortBy: newestFirst)
        }
        var page = max(1, firstPage ?? cap * 3)
        while true {
            descriptor.fetchLimit = page
            let rows = fetch(descriptor, in: context, plainly: scope.shows)
            var shown: [CachedVideo] = []
            shown.reserveCapacity(min(cap, rows.count))
            for video in rows where scope.shows(video) {
                shown.append(video)
                if shown.count == cap { return shown }
            }
            if rows.count < page { return shown }
            page *= 4
        }
    }

    /// The same feed read the plain way — every row, each asked. What
    /// `browse` replaced, kept as the measure it is checked against.
    static func browsePlainly(_ scope: Browse, cap: Int, in context: ModelContext) -> [CachedVideo] {
        let every = (try? context.fetch(FetchDescriptor<CachedVideo>(sortBy: newestFirst))) ?? []
        return Array(every.lazy.filter(scope.shows).prefix(cap))
    }

    // MARK: - Asking the store

    /// What the store answers — or, should it refuse the predicate (an
    /// older system may not take a form this one does), every row asked
    /// `belongs` here: slower, and not an empty tab.
    private static func fetch(_ descriptor: FetchDescriptor<CachedVideo>, in context: ModelContext,
                              plainly belongs: (CachedVideo) -> Bool) -> [CachedVideo] {
        do {
            return try context.fetch(descriptor)
        } catch {
            let every = (try? context.fetch(FetchDescriptor<CachedVideo>(sortBy: newestFirst))) ?? []
            let own = every.filter(belongs)
            return descriptor.fetchLimit.map { Array(own.prefix($0)) } ?? own
        }
    }
}
