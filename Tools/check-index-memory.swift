//
//  check-index-memory.swift
//  SolaPraise
//
//  Checks that reading thousands of video titles to songs, and matching
//  them to the catalog, does not pile memory up: what building a song
//  index holds at its most must stay within a few kilobytes a title, and
//  must not grow with every title read. The titles, teams and songs here
//  are made up.
//
//  WHY THIS EXISTS: it failed with nothing to see. Each title read made
//  thousands of short-lived Foundation objects — a regular expression
//  compiled for every rule, its matches, bridged strings — autoreleased
//  in one loop, on a task that let nothing go until the whole index was
//  built. One index of a device's 4,400 videos held 0.8 GB while it was
//  built, and a dozen were built at once while a feed came in: 10 GB, and
//  the user had to quit the app (2026-11-27). The index it made was right,
//  so every other check passed.
//
//  WHAT IT MEASURES: the process's footprint (MemoryFootprint) at its
//  highest while SongIndex.build reads the titles and the catalog is
//  asked about each song — the two things done once for every video or
//  song — over what was held before. A command-line tool never drains
//  its autorelease pool, so anything left to the pool is counted, as it
//  is on a device's task.
//
//  Run:
//      swiftc -O -o /tmp/index-memory-check \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Feed/SongKey.swift Sources/Feed/SongNote.swift \
//          Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
//          Sources/Feed/SongFlowMap.swift Sources/Feed/PassageThemes.swift \
//          Sources/Chords/WorshipSetParser.swift Sources/Player/FeedFilter.swift \
//          Sources/Bible/ScriptureReference.swift Sources/Feed/SongCatalog.swift \
//          Sources/Feed/SongScripture.swift Sources/Feed/VideoIndex.swift \
//          Sources/Feed/VideoIndexSongs.swift Sources/Feed/SongIndexJoin.swift \
//          Sources/MemoryFootprint.swift \
//          Tools/check-index-memory.swift
//      /tmp/index-memory-check
//

import Foundation

/// SongCatalog reads psalms by number; the app's own table is not needed here.
enum Psalms { static let chapterCount = 150 }

@main
enum CheckIndexMemory {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    static let first = ["새벽", "등불", "골짜기", "푸른", "강가", "바람", "작은", "높은", "깊은", "오랜", "맑은", "먼", "첫", "밝은", "고운", "너른"]
    static let second = ["별의", "샘의", "들판의", "언덕의", "빛의", "길의", "숲의", "바다의", "하늘의", "마을의", "창가의", "봄날의"]
    static let third = ["노래", "기도", "고백", "약속", "기쁨", "쉼", "걸음", "아침", "소망", "자리", "이야기"]
    static let teams = ["새벽워십", "등불 찬양", "골짜기 미니스트리", "푸른들 WORSHIP", "강가 예배팀"]
    static let english = ["Morning Star Song", "Song Of The Valley", "Green Fields", "By The River", "A Little Light"]

    /// A song's title, one of a couple of thousand.
    static func song(_ n: Int) -> String {
        "\(first[n % first.count]) \(second[(n / first.count) % second.count]) \(third[(n / (first.count * second.count)) % third.count])"
    }

    /// Titles as channels write them: the song with its team, a live
    /// version, a lyric video, a medley of two, a Korean and an English
    /// title, a notice that is no song.
    static func videos(_ count: Int) -> [SongIndex.Video] {
        (0..<count).map { i in
            let a = song(i * 7), b = song(i * 7 + 3), team = teams[i % teams.count]
            let title: String
            switch i % 7 {
            case 0: title = "\(a) | \(team)"
            case 1: title = "\(team) - \(a) (Live)"
            case 2: title = "[\(team)] \(a) (Official Lyric Video)"
            case 3: title = "\(a) + \(b) | \(team) 예배 실황"
            case 4: title = "\(a) \(english[i % english.count]) | \(team)"
            case 5: title = "\(a) (\(b)) - \(team) 정기예배"
            default: title = "\(team) 겨울 집회 안내"
            }
            let lyrics = i % 3 == 0 ? "\(a)\n\(first[i % first.count]) 길을 걸어가네\n주의 사랑 노래하리\n원키 G" : nil
            return SongIndex.Video(videoId: "v\(i)", title: title, channel: team, channelId: "UC\(i % teams.count)",
                                   description: lyrics, published: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 86_400),
                                   isSong: true, isClip: false)
        }
    }

    /// A catalog of the first few hundred of those songs.
    static func catalog(_ count: Int) -> SongCatalog {
        let songs = (0..<count).map { i in
            // One in twenty a namesake on one channel (Song.apart): asked
            // of every title that channel has (SongCatalog.isAnother).
            #"{"id":"c\#(i)","title":"\#(song(i * 7))","english":["\#(english[i % english.count]) \#(i)"],"#
                + (i % 20 == 0 ? #""apart":["UC0"],"# : "") + #""charts":[]}"#
        }.joined(separator: ",")
        let file = #"{"version":1,"made":"2026-01-01","sources":[],"songs":["# + songs + "]}"
        return try! SongCatalog(data: Data(file.utf8))
    }

    /// The catalog's videos as a device is given them: `count` songs, each
    /// with one video, every other one under its title and an English one.
    static func joined(_ count: Int) -> VideoIndex {
        let videos = (0..<count).map { i in #"["j\#(i)","\#(song(i * 7)) | \#(teams[i % teams.count])",0,"2026-01-01",240]"# }
        let songs = (0..<count).map { i -> String in
            let title = i % 2 == 0 ? song(i * 7) : "\(song(i * 7)) \(english[i % english.count])"
            return #"["\#(SongIndex.identity(title))","\#(title)",0,"",[],[\#(i)]]"#
        }
        let file = #"{"version":1,"made":"2026-01-01","channels":[["UCj","들판워십"]],"videos":["#
            + videos.joined(separator: ",") + #"],"songs":["# + songs.joined(separator: ",") + "]}"
        return try! VideoIndex(data: Data(file.utf8))
    }

    /// What reading `count` titles holds at its most, in megabytes.
    static func growth(reading count: Int, with catalog: SongCatalog) -> (megabytes: Double, songs: Int) {
        let inputs = videos(count)
        // Made before the gauge: a device is handed the catalog's videos
        // already read; what is measured is joining them.
        let others = joined(count / 2)
        let gauge = MemoryFootprint.Peak(every: 0.01)
        var built = SongIndex.build(services: [], videos: inputs, isKnownSong: { catalog.knowsClip($0) },
                                    isAnother: { catalog.isAnother(title: $0, channel: $1) })
        // As a device joins the catalog's videos to its own songs
        // (SongIndex.Built.add): a row for every song, half of them under
        // a longer title — the ones asked whether the catalog has them
        // apart (SongIndex.ownStart).
        built.add(others, besides: [])
        // As SongIndex.Built.lend asks, once a song — and joins the
        // entries that are one catalog song (SongIndexJoin).
        let matches = built.entries.map { catalog.match($0.title) }
        let known = matches.filter { $0 != nil }.count
        built.join(same: matches.map { $0.flatMap { $0.how == .part ? nil : $0.song.id } },
                   isOwnTitle: { matches[$0]?.how == .title })
        built.entries.removeAll(keepingCapacity: false)
        return (gauge.stop(), known)
    }

    static func main() {
        guard MemoryFootprint.bytes != nil else {
            print("FAIL: the footprint is not read at all")
            exit(1)
        }
        let catalog = catalog(400)
        SongSearchSuggestions.isKnownSong = { catalog.knows($0) }

        // The gauge itself: memory taken and held is seen, to the megabyte.
        let gauge = MemoryFootprint.Peak(every: 0.01)
        var held = [UInt8](repeating: 1, count: 64 << 20)
        held[held.count - 1] = 2
        let seen = gauge.stop()
        expect(seen > 56 && seen < 96, "64 MB taken is 64 MB seen: \(Int(seen)) MB")
        expect(held.last == 2, "and was held while it was measured")
        held = []

        // Warm: what is loaded once — the first regular expressions, the
        // tables — is not what a title costs.
        _ = growth(reading: 200, with: catalog)

        let small = growth(reading: 1_000, with: catalog)
        let large = growth(reading: 5_000, with: catalog)
        expect(small.songs > 100 && large.songs > 100, "the titles are read to songs the catalog knows: \(small.songs), \(large.songs)")
        let each = (large.megabytes - small.megabytes) * 1_024 / 4_000
        print("1,000 titles +\(Int(small.megabytes)) MB, 5,000 titles +\(Int(large.megabytes)) MB: \(Int(each)) KB a title")
        expect(each < perTitle, "a title read leaves nothing behind for the next: \(Int(each)) KB a title, of \(Int(perTitle)) allowed")
        expect(large.megabytes < budget, "5,000 titles are read within \(Int(budget)) MB: +\(Int(large.megabytes)) MB. "
               + "Something read for every title is piling up — it wants an autorelease pool around the work of one title "
               + "(SongIndex.songParts, SongCatalog.match), or its pattern compiled once and kept (NSRegularExpression.cached)")

        if failures == 0 {
            print("all index memory checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }

    /// Megabytes 5,000 titles may add at the most, and kilobytes each
    /// title past the first thousand may. Measured 2026-11-27 on these
    /// titles, five runs each: +175 MB and 31 KB a title as it was (real
    /// titles cost several times that — 115 KB each); +18 to +43 MB and up
    /// to 6 KB with each title read in a pool of its own; +1 MB and
    /// nothing a title once the patterns were compiled once and every
    /// video of the build had its pool (0b963c6). Set just over that:
    /// lower them when the reading gets leaner, never raise them to let a
    /// change through.
    static let budget: Double = 20
    static let perTitle: Double = 3
}
