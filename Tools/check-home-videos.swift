//
//  check-home-videos.swift
//  SolaPraise
//
//  Checks HomeVideos: what the home screen asks of the store.
//
//  WHY THIS EXISTS: the home screen no longer reads every cached video
//  and picks its channels' out; it asks the store by channel, keeps the
//  answer, and after a save asks only which rows a channel has. Each part
//  fails silently when wrong — a card that shows yesterday's episode
//  because a new row was never noticed looks like a channel that has not
//  uploaded — and one fails loudly: a kept row the store has dropped
//  stops the app when it is read. So a store on disk is filled with
//  made-up rows, and every question is put to it beside the plain
//  reading: all rows, each asked in Swift.
//
//  The two models the schema names besides (HomeCard, SavedSong) stand in
//  here as empty ones: theirs are views' and 작업실's, and not this check's.
//
//  Run:
//      swiftc -O -o /tmp/homevideos \
//          Sources/Models/Models.swift Sources/API/YouTubeDTOs.swift Sources/API/YouTubeID.swift \
//          Sources/Chords/WorshipSetParser.swift \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Home/HomeVideos.swift \
//          Tools/check-home-videos.swift
//      /tmp/homevideos
//

import Combine
import Foundation
import SwiftData

@Model final class HomeCard { var name = ""; init() {} }
@Model final class SavedSong { var name = ""; init() {} }

@main
struct CheckHomeVideos {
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
            .appendingPathComponent("check-home-videos-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: url.path + suffix)
            }
        }
        let container = try ModelContainer(for: CachedVideo.self, configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        context.autosaveEnabled = false

        check("an empty store has none", HomeVideos.none(in: context))

        // Listening before the first save, as the screen is.
        var heard = 0
        let listening = HomeVideos.saved.sink { heard += 1 }
        defer { listening.cancel() }

        // 5,000 rows, as a device's: three channels the home screen reads
        // (a psalm reader's thousand, a daily reading's, a morning
        // service's), the 찬양 tab's many, and rows of no channel. No two
        // published at once, so the order has one answer.
        let home = ["UC-psalm", "UC-daily", "UC-morning"]
        let others = (0..<27).map { "UC-praise-\($0)" }
        var dice = Dice()
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        for index in 0..<5_000 {
            let roll = dice.roll(100)
            let channel: String? = roll < 20 ? home[0] : roll < 26 ? home[1] : roll < 30 ? home[2]
                : roll < 97 ? others[dice.roll(others.count)] : nil
            context.insert(CachedVideo(
                videoId: "v\(index)", title: "영상 \(index)", channelId: channel,
                channelTitle: channel, publishedAt: start.addingTimeInterval(Double(index) * 61),
                source: channel == nil ? .topicSearch : .rss))
        }
        try context.save()
        check("a filled store has some", !HomeVideos.none(in: context))

        func plainly(_ channel: String) -> [String] {
            let every = (try? context.fetch(FetchDescriptor<CachedVideo>(
                sortBy: [SortDescriptor(\CachedVideo.publishedAt, order: .reverse)]))) ?? []
            return every.filter { $0.channelId == channel }.map(\.videoId)
        }

        // 1. A channel's videos are the ones the plain reading picks, in
        //    its order.
        for channel in home + ["UC-praise-3", "UC-nobody"] {
            let asked = HomeVideos.videos(ofChannel: channel, in: context).map(\.videoId)
            let plain = plainly(channel)
            check("\(channel): \(plain.count) videos, as read plainly, newest first", asked == plain,
                  "asked \(asked.count), plainly \(plain.count)")
        }
        check("the psalm reader has its hundreds", plainly(home[0]).count > 800)

        // 2. Which rows a channel has, without reading them, names the
        //    same rows.
        for channel in home {
            let rows = HomeVideos.rows(ofChannel: channel, in: context)
            let read = Set(HomeVideos.videos(ofChannel: channel, in: context).map(\.persistentModelID))
            check("\(channel): its rows named are its rows read", rows == read)
        }

        // 3. What is kept stands while its channels' rows do.
        let kept = HomeVideos.Kept()
        for channel in home { _ = kept.videos(ofChannel: channel, in: context) }
        check("kept: the channels asked for", kept.channels == Set(home))
        check("nothing saved: nothing let go", !kept.letGoOfChanged(in: context))

        // A save of another tab's videos — a feed coming in — lets go of
        // nothing.
        for index in 0..<200 {
            context.insert(CachedVideo(
                videoId: "n\(index)", title: "새 영상 \(index)", channelId: others[index % others.count],
                publishedAt: start.addingTimeInterval(400_000 + Double(index)), source: .rss))
        }
        try context.save()
        check("200 of the 찬양 tab's saved: nothing let go", !kept.letGoOfChanged(in: context))
        let sameObjects = kept.videos(ofChannel: home[1], in: context)
        check("and the kept videos are the very ones", sameObjects.map(\.videoId) == plainly(home[1]))

        // A title changed is the same row: nothing let go, and the kept
        // row says the new title itself.
        let renamed = kept.videos(ofChannel: home[2], in: context)[0]
        renamed.title = "고쳐 쓴 제목"
        try context.save()
        check("a title changed: nothing let go", !kept.letGoOfChanged(in: context))
        check("and the kept row has the new title",
              kept.videos(ofChannel: home[2], in: context)[0].title == "고쳐 쓴 제목")

        // 4. A video come to one of its channels lets go of that channel,
        //    and the next ask has it first.
        context.insert(CachedVideo(
            videoId: "today", title: "오늘의 말씀", channelId: home[1],
            publishedAt: start.addingTimeInterval(900_000), source: .rss))
        try context.save()
        check("a video come: let go", kept.letGoOfChanged(in: context))
        check("only its channel was let go", kept.channels == Set([home[0], home[2]]))
        check("asked again, the new video is first",
              kept.videos(ofChannel: home[1], in: context).first?.videoId == "today")
        check("and then nothing more to let go", !kept.letGoOfChanged(in: context))

        // 5. A video gone: between its save and the question after it, the
        //    kept list leaves it out without reading it; the question lets
        //    the channel go.
        let before = kept.videos(ofChannel: home[0], in: context)
        let gone = before[3]
        let goneId = gone.videoId
        context.delete(gone)
        try context.save()
        check("a dropped row belongs to no context", gone.modelContext == nil)
        let between = kept.videos(ofChannel: home[0], in: context)
        check("kept, before asking again: the dropped row is left out",
              between.count == before.count - 1 && !between.contains { $0 === gone })
        check("the rest can all be read", between.allSatisfy { !$0.title.isEmpty })
        check("a video gone: let go", kept.letGoOfChanged(in: context))
        let after = kept.videos(ofChannel: home[0], in: context).map(\.videoId)
        check("asked again, as read plainly", after == plainly(home[0]) && !after.contains(goneId))

        // One come and one gone in the same save — the count is the same,
        // the rows are not.
        let swapped = kept.videos(ofChannel: home[2], in: context)
        context.delete(swapped[swapped.count - 1])
        context.insert(CachedVideo(
            videoId: "swap", title: "주일 예배", channelId: home[2],
            publishedAt: start.addingTimeInterval(950_000), source: .rss))
        try context.save()
        check("one come, one gone, the same count: let go", kept.letGoOfChanged(in: context))
        check("asked again, as read plainly",
              kept.videos(ofChannel: home[2], in: context).map(\.videoId) == plainly(home[2]))

        // 6. A video not yet saved is seen by an ask, and the save after
        //    costs one more ask, not a wrong list.
        context.insert(CachedVideo(
            videoId: "unsaved", title: "저장 전", channelId: home[1],
            publishedAt: start.addingTimeInterval(990_000), source: .rss))
        check("not yet saved: let go all the same", kept.letGoOfChanged(in: context))
        check("and seen", kept.videos(ofChannel: home[1], in: context).first?.videoId == "unsaved")
        try context.save()
        _ = kept.letGoOfChanged(in: context)
        check("after its save, as read plainly",
              kept.videos(ofChannel: home[1], in: context).map(\.videoId) == plainly(home[1]))
        check("and then nothing more to let go", !kept.letGoOfChanged(in: context))

        // 7. The question after a save is a small one: all three channels
        //    asked a hundred times.
        let clock = ContinuousClock()
        let took = clock.measure {
            for _ in 0..<100 { _ = kept.letGoOfChanged(in: context) }
        }
        let each = Double(took.components.attoseconds) / 1e15 / 100 + Double(took.components.seconds) * 10
        print("     asking after a save: \(String(format: "%.2f", each)) ms for three channels of 5,200 rows")
        check("asking after a save is under 10 ms", each < 10, "\(each) ms")

        // 8. The saves were heard — at most twice a second, so the ten
        //    above are a few — and one more is heard on its own.
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        check("saves were heard", heard > 0, "heard \(heard)")
        check("and not once a save", heard < 6, "heard \(heard)")
        let had = heard
        context.insert(CachedVideo(videoId: "last", title: "마지막", channelId: others[0], source: .rss))
        try context.save()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        check("one more save, heard", heard > had, "heard \(heard), had \(had)")

        print(failures == 0 ? "all home-videos checks passed" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }
}
