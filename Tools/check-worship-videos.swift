//
//  check-worship-videos.swift
//  SolaPraise
//
//  Checks WorshipVideos: what the 찬양 tab asks of the store.
//
//  WHY THIS EXISTS: the tab no longer reads every cached video and picks
//  its own; the store is asked, by predicate and a page at a time. A
//  predicate that leaves a row out fails silently — the list is simply
//  shorter, and looks like a quiet week — and one the store cannot turn
//  into a query stops the app. So a store on disk is filled with made-up
//  rows, and every question is put to it beside the plain reading: all
//  rows, each asked in Swift.
//
//  The two models the schema names besides (HomeCard, SavedSong) stand in
//  here as empty ones: theirs are views' and 작업실's, and not this check's.
//
//  Run:
//      swiftc -O -o /tmp/worshipvideos \
//          Sources/Models/Models.swift Sources/API/YouTubeDTOs.swift Sources/API/YouTubeID.swift \
//          Sources/Chords/WorshipSetParser.swift \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Player/FeedFilter.swift Sources/Feed/WorshipVideos.swift \
//          Tools/check-worship-videos.swift
//      /tmp/worshipvideos
//

import Foundation
import SwiftData

@Model final class HomeCard { var name = ""; init() {} }
@Model final class SavedSong { var name = ""; init() {} }

@main
struct CheckWorshipVideos {
    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok {
            failures += 1
            let text = detail()
            if !text.isEmpty { print("       \(text)") }
        }
    }

    /// The same numbers on every run.
    struct Dice {
        var state: UInt64 = 20261127
        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(sides))
        }
    }

    static func main() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("check-worship-videos-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: url.path + suffix)
            }
        }
        // Before the first save: the tab keeps its list until a save is heard.
        WorshipVideos.watchSaves()
        let heard = WorshipVideos.saves
        let container = try ModelContainer(for: CachedVideo.self, configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)

        // 1,500 rows: three channels of the tab's, two of another tab's,
        // topic-search results with no channel, rows with neither. Each a
        // song, a Short, a set, a stream to come, one live, a notice, or
        // of a length not yet asked — and no two published at once, so
        // the order has one answer.
        let tab: Set<String> = ["UC-dawn", "UC-river", "UC-hill"]
        let others = ["UC-sermon", "UC-fellow"]
        let words = ["새벽의 노래", "강가에서", "푸른 언덕", "함께 걷는 길", "Morning Field", "작은 등불"]
        var dice = Dice()
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var shortIds: [String] = []
        for n in 0..<1500 {
            let id = "v\(n)"
            let pick = dice.roll(10)
            let channel: String? = pick < 6 ? tab.sorted()[pick % 3] : pick < 8 ? others[pick % 2] : nil
            let source: CachedVideo.Source = (channel == nil && dice.roll(2) == 0) ? .topicSearch : .rss
            var title = "\(words[dice.roll(words.count)]) \(n)"
            var seconds: Int? = 180 + dice.roll(240)
            var broadcast: String?
            switch dice.roll(20) {
            case 0, 1: seconds = 20 + dice.roll(35); shortIds.append(id)
            case 2: title += " #shorts"
            case 3, 4: seconds = 1800 + dice.roll(9000)
            case 5: seconds = nil; broadcast = "upcoming"
            case 6: seconds = 2400; broadcast = "live"
            case 7: title = "집회 안내 \(n)"
            case 8: seconds = nil
            default: break
            }
            let video = CachedVideo(videoId: id, title: title, channelId: channel, channelTitle: channel,
                                    publishedAt: start.addingTimeInterval(Double(-n) * 3600 - Double(dice.roll(3000))),
                                    durationSeconds: seconds, source: source)
            video.broadcastRaw = broadcast
            video.isPinned = dice.roll(60) == 0
            context.insert(video)
        }
        try context.save()

        check("a save is heard", WorshipVideos.saves > heard, "\(heard) before, \(WorshipVideos.saves) after")

        let every = try context.fetch(FetchDescriptor<CachedVideo>(
            sortBy: [SortDescriptor(\CachedVideo.publishedAt, order: .reverse)]))
        func inTab(_ video: CachedVideo) -> Bool {
            video.sourceRaw == CachedVideo.Source.topicSearch.rawValue
                || (video.channelId.map(tab.contains) ?? false)
        }
        func ids(_ videos: [CachedVideo]) -> [String] { videos.map(\.videoId) }

        check("the store counts every row", WorshipVideos.count(in: context) == 1500)

        // The tab's videos.
        let own = every.filter(inTab)
        check("the fixture has the tab's rows, others' and topic results",
              own.count > 600 && own.count < 1300 && own.contains { $0.channelId == nil })
        check("all: the tab's channels and its topic results, newest first",
              ids(WorshipVideos.all(channels: tab, in: context)) == ids(own))
        check("all, limited: the newest 500 of them",
              ids(WorshipVideos.all(channels: tab, limit: 500, in: context)) == Array(ids(own).prefix(500)))
        check("all, no channels: the topic results alone",
              ids(WorshipVideos.all(channels: [], in: context))
                == ids(every.filter { $0.sourceRaw == CachedVideo.Source.topicSearch.rawValue }))
        let titles = WorshipVideos.titles(channels: tab, in: context)
        check("titles: the same rows, as id and title",
              titles.map(\.id) == ids(own) && titles.map(\.title) == own.map(\.title))

        // By id, in the order asked — not the store's.
        let asked = ["v900", "v3", "gone", "v417", "v3"]
        check("videos(ids:): in the order asked, a missing one left out",
              ids(WorshipVideos.videos(ids: asked, in: context)) == ["v900", "v3", "v417", "v3"])
        check("videos(ids:): none asked, none read", WorshipVideos.videos(ids: [], in: context).isEmpty)

        // The browse feed, beside the plain reading, scope by scope.
        var scopes: [(String, WorshipVideos.Browse, Int)] = []
        for length in WorshipLength.allCases {
            let cap = length == .news ? 800 : 120
            scopes.append(("\(length.rawValue)", .init(channels: tab, length: length), cap))
            scopes.append(("\(length.rawValue), one channel",
                           .init(channels: tab, channel: "UC-river", length: length), cap))
            scopes.append(("\(length.rawValue), a topic",
                           .init(channels: tab, topic: "morning", length: length), cap))
        }
        scopes.append(("song, notices kept", .init(channels: tab, length: .song, skipsNotices: false), 120))
        scopes.append(("song, clips standing for songs",
                       .init(channels: tab, length: .song, standIns: Set(shortIds.prefix(40))), 120))
        scopes.append(("song, a channel of another tab's", .init(channels: tab, channel: "UC-sermon", length: .song), 120))
        scopes.append(("song, no channels", .init(channels: [], length: .song), 120))
        scopes.append(("all, more than there are", .init(channels: tab, length: .all), 5000))
        for (name, scope, cap) in scopes {
            let plain = ids(WorshipVideos.browsePlainly(scope, cap: cap, in: context))
            let paged = ids(WorshipVideos.browse(scope, cap: cap, in: context))
            check("browse — \(name): as the plain reading (\(plain.count))", paged == plain,
                  "plain \(plain.prefix(6))… paged \(paged.prefix(6))… of \(paged.count)")
            // From a page of 7, asked again four times as deep until it holds.
            let small = ids(WorshipVideos.browse(scope, cap: cap, firstPage: 7, in: context))
            check("browse — \(name): the same from a small first page", small == plain,
                  "plain \(plain.count), paged \(small.count)")
        }

        // The fixture asks something of each rule: a scope that shows
        // nothing, or everything, would agree with any reading.
        let song = WorshipVideos.Browse(channels: tab, length: .song)
        let shown = WorshipVideos.browsePlainly(song, cap: 5000, in: context)
        check("the fixture's songs are some of the tab's rows, not all",
              shown.count > 200 && shown.count < own.count - 100)
        check("no pinned, upcoming, live, short or notice among the songs", !shown.contains {
            $0.isPinned || $0.isUpcoming || $0.broadcastRaw == "live" || ($0.durationSeconds ?? 100) <= 61
                || $0.title.contains("#shorts") || $0.title.contains("안내")
        })
        let standing = WorshipVideos.Browse(channels: tab, length: .song, standIns: Set(shortIds.prefix(40)))
        check("a clip standing for a song is shown among the songs",
              WorshipVideos.browsePlainly(standing, cap: 5000, in: context).count > shown.count)
        let sets = WorshipVideos.browse(.init(channels: tab, length: .set), cap: 120, in: context)
        check("긴 묶음: sets only, and some", !sets.isEmpty && sets.allSatisfy { ($0.durationSeconds ?? 0) > 1200 })

        // A row saved after the first asking is in the next.
        let late = CachedVideo(videoId: "late", title: "늦게 온 노래", channelId: "UC-hill",
                               publishedAt: start.addingTimeInterval(60), durationSeconds: 240, source: .rss)
        context.insert(late)
        let before = WorshipVideos.saves
        check("a row not yet saved is in the list already, and in the count",
              WorshipVideos.browse(song, cap: 120, in: context).first?.videoId == "late"
                && WorshipVideos.count(in: context) == 1501)
        try context.save()
        check("and its save is heard", WorshipVideos.saves > before)
        check("a row saved since is the newest of the next asking",
              WorshipVideos.browse(song, cap: 120, in: context).first?.videoId == "late"
                && WorshipVideos.count(in: context) == 1501)

        print(failures == 0 ? "all worship video checks passed" : "\(failures) worship video check(s) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
