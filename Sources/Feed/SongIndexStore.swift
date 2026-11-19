//
//  SongIndexStore.swift
//  SolaPraise
//
//  The song index (SongIndex) as the 찬양 tab holds it: built from the feed's
//  videos, the 곡 목록 and the team's 순서, off the main thread, again only
//  when one of them has changed.
//
//  And 콘티 후보 — the songs gathered while looking, in the order they
//  were picked, to see as a flow before any of them goes into a service.
//  Kept on this device only: a list of titles, nothing written anywhere.
//

import Foundation
import SwiftUI

@MainActor
final class SongIndexStore: ObservableObject {

    static let shared = SongIndexStore()

    @Published private(set) var built: SongIndex.Built = .empty
    @Published private(set) var isBuilding = false

    /// What a card needs of a video, by id: drawn and played without
    /// going back to SwiftData.
    struct VideoFacts {
        let title: String
        let channel: String?
        let thumbnail: URL?
        let seconds: Int?
        let published: Date?
    }
    private(set) var videos: [String: VideoFacts] = [:]

    private var builtFrom: Int?
    private var building: Task<Void, Never>?

    /// Rebuilds when what it is built from has changed.
    func update(videos cached: [CachedVideo], library: [SongLibrary.Song], team: TeamStore) {
        var hasher = Hasher()
        hasher.combine(cached.count)
        hasher.combine(cached.first?.videoId)
        hasher.combine(cached.filter { $0.descriptionText != nil }.count)
        for song in library {
            hasher.combine(song.title); hasher.combine(song.key); hasher.combine(song.tempo); hasher.combine(song.tags)
        }
        hasher.combine(team.services.count)
        hasher.combine(team.songs.count)
        for service in team.services { hasher.combine(team.plan(for: service).count) }
        let fingerprint = hasher.finalize()
        guard fingerprint != builtFrom else { return }
        builtFrom = fingerprint

        var facts: [String: VideoFacts] = [:]
        let inputs: [SongIndex.Video] = cached.map { video in
            facts[video.videoId] = VideoFacts(title: video.title, channel: video.channelTitle,
                                              thumbnail: video.thumbnailURLString.flatMap(URL.init(string:)),
                                              seconds: video.durationSeconds, published: video.publishedAt)
            return SongIndex.Video(videoId: video.videoId, title: video.title, channel: video.channelTitle,
                                   channelId: video.channelId, description: video.descriptionText,
                                   published: video.publishedAt,
                                   chosenTitle: SongTitleChoices.title(for: video.videoId))
        }
        let services = Self.services(team)
        building?.cancel()
        isBuilding = true
        building = Task {
            let built = await Task.detached(priority: .utility) {
                SongIndex.build(library: library, services: services, videos: inputs)
            }.value
            guard !Task.isCancelled else { return }
            self.videos = facts
            self.built = built
            self.isBuilding = false
            #if DEBUG
            if DebugHarness.args.contains("-dumpSongIndex") {
                print("[SongIndex] \(built.entries.count) songs, \(built.entries.filter { !$0.themes.isEmpty }.count) with themes")
                for entry in built.entries where !entry.themes.isEmpty {
                    print("[SongIndex] \(entry.title) — \(entry.confirmedThemes) \(entry.suggestedThemes) key=\(entry.key?.name ?? "-")")
                }
            }
            #endif
        }
    }

    /// Every service's songs — the Plan tab's 순서 where the team keeps one,
    /// else the Songs tab's — and the Songs tab's days with no service.
    /// Rehearsals sing the Sunday's songs again and are left out.
    static func services(_ team: TeamStore) -> [SongIndex.Service] {
        var out: [SongIndex.Service] = []
        var days = Set<Date>()
        for service in team.services where !service.isRehearsal {
            let songs = team.plan(for: service).filter { $0.kind == .song }.map { item in
                SongIndex.Sung(title: item.title, key: item.key,
                               slot: slot(SongRole.of(notes: item.notes, orderLabel: item.orderLabel)))
            }
            guard !songs.isEmpty else { continue }
            days.insert(Calendar.current.startOfDay(for: service.date))
            out.append(.init(date: service.date, songs: songs))
        }
        for (day, list) in team.songs where !days.contains(Calendar.current.startOfDay(for: day)) {
            let songs = list.sorted { $0.order < $1.order }.map { song in
                SongIndex.Sung(title: song.title, key: song.key, slot: slot(SongRole.of(notes: song.notes)))
            }
            out.append(.init(date: day, songs: songs))
        }
        return out
    }

    private static func slot(_ role: SongRole) -> SongIndex.Slot? {
        switch role {
        case .plain: return nil
        case .offering: return .offering
        case .dedication: return .dedication
        }
    }

    // MARK: - Playing

    func playable(_ videoId: String, title: String) -> PlayableVideo {
        let facts = videos[videoId]
        return PlayableVideo(id: videoId, title: facts?.title ?? title, channelTitle: facts?.channel,
                             durationSeconds: facts?.seconds, publishedAt: facts?.published)
    }

    /// Each entry's newest video, in the entries' order; songs with none
    /// are skipped.
    func queue(_ entries: [SongIndex.Entry]) -> [PlayableVideo] {
        entries.compactMap { entry in entry.videos.first.map { playable($0, title: entry.title) } }
    }

    func thumbnail(_ entry: SongIndex.Entry) -> URL? {
        for id in entry.videos {
            if let url = videos[id]?.thumbnail { return url }
        }
        return entry.videos.first.flatMap { URL(string: "https://i.ytimg.com/vi/\($0)/mqdefault.jpg") }
    }
}

/// 콘티 후보: songs picked while looking, to see as a flow. By title, so a
/// rebuilt index finds them again.
@MainActor
final class SongDraft: ObservableObject {
    static let shared = SongDraft()
    private static let key = "songs.draft"

    @Published private(set) var titles: [String] = UserDefaults.standard.stringArray(forKey: SongDraft.key) ?? []

    func contains(_ title: String) -> Bool {
        titles.contains { PlanSongTitle.sameSong($0, title) }
    }

    func toggle(_ title: String) {
        if let index = titles.firstIndex(where: { PlanSongTitle.sameSong($0, title) }) {
            titles.remove(at: index)
        } else {
            titles.append(title)
        }
        save()
    }

    func insert(_ title: String, at index: Int) {
        guard !contains(title) else { return }
        titles.insert(title, at: min(max(index, 0), titles.count))
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        titles.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func remove(at offsets: IndexSet) {
        titles.remove(atOffsets: offsets)
        save()
    }

    func clear() {
        titles = []
        save()
    }

    private func save() {
        UserDefaults.standard.set(titles, forKey: Self.key)
    }

    /// The draft as entries; a title the index no longer has stands alone.
    func entries(in built: SongIndex.Built) -> [SongIndex.Entry] {
        titles.map { title in
            built.entry(titled: title) ?? SongIndex.Entry(id: SongIndex.identity(title), title: title)
        }
    }
}
