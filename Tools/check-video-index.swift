//
//  check-video-index.swift
//  SolaPraise
//
//  Checks the catalog's videos (VideoIndex.swift) and how their songs join
//  a device's own (VideoIndexSongs.swift): they are found in a catalog's
//  file — from its end, or by reading all of it — and read to videos and
//  songs, a day to a date, a row that is not a video skipped without
//  losing the rest or moving a song onto the wrong video; a song the
//  device has gains the catalog's videos, a song it has not is added,
//  whatever channels the device has. The channels and titles here are
//  made up.
//
//  WHY THIS EXISTS: all of it fails quietly. Videos not found in the
//  catalog are a build made without them — the tab looks as it did before.
//  A day read wrong puts every one of them in the wrong year of 「듣기」.
//  A song joined to the wrong entry is one song on a shelf twice, or two
//  songs' videos under one title. And videos that follow the device's
//  channels again would thin every shelf to what someone happens to follow
//  (user, 2026-11-26: shown whatever the channels).
//
//  Run:
//      swiftc -O -o /tmp/video-index-check \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Feed/SongKey.swift Sources/Feed/SongNote.swift \
//          Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
//          Sources/Feed/SongFlowMap.swift Sources/Feed/PassageThemes.swift \
//          Sources/Chords/WorshipSetParser.swift \
//          Sources/Feed/VideoIndex.swift Sources/Feed/VideoIndexSongs.swift \
//          Tools/check-video-index.swift
//      /tmp/video-index-check
//

import Foundation

@main
enum CheckVideoIndex {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    static func index(_ json: String) -> VideoIndex? {
        try? VideoIndex(data: Data(json.utf8))
    }

    /// The index's songs joined to what a device built from its own videos.
    static func joiningSongs() {
        // The device read two uploads itself: one song the index also has,
        // under a longer title, and one the index does not.
        let own = [
            SongIndex.Video(videoId: "d-star", title: "새벽 별의 노래 | 새벽워십", channel: "새벽워십", channelId: "UCaaa"),
            SongIndex.Video(videoId: "d-own", title: "골짜기의 샘 | 새벽워십", channel: "새벽워십", channelId: "UCaaa"),
        ]
        let device = SongIndex.build(services: [], videos: own)
        let star = SongIndex.identity("새벽 별의 노래"), lamp = SongIndex.identity("등불을 들고서")
        expect(device.entries.map(\.id).sorted() == [SongIndex.identity("골짜기의 샘"), star].sorted(),
               "the device's own songs: \(device.entries.map(\.title))")

        let file = """
        {"version":1,"made":"2026-11-24",
         "channels":[["UCaaa","새벽워십"],["UCbbb","등불 찬양"],["UCccc","내린 채널"]],
         "videos":[
          ["d-star","새벽 별의 노래 | 새벽워십",0,"2026-11-20",312],
          ["i-star","새벽 별의 노래 Morning Star Song | 등불 찬양",1,"2022-05-01",300],
          ["i-lamp","등불을 들고서 (Live)",1,"2019-03-01",287],
          ["i-lamp2","등불을 들고서 | 새벽워십",0,"2018-03-01",290],
          ["i-gone","강가에서 | 내린 채널",2,"2020-01-01",250],
          ["i-star3","새벽 별의 노래 | 내린 채널",2,"2021-01-01",250]
         ],
         "songs":[
          ["\(star)morningstarsong","새벽 별의 노래 Morning Star Song",0,"A",[],[0,1,5],"c0001"],
          ["\(lamp)","등불을 들고서",288,"G",["빛"],[2,3],""],
          ["강가에서","강가에서",0,"",[],[4]]
         ]}
        """
        guard let index = index(file) else { expect(false, "the songs' index is read"); return }
        expect(index.songs.count == 3, "three songs in it")
        expect(index.songs.map(\.catalog) == ["c0001", nil, nil],
               "the catalog song a row names; none where it names none, or was written before it could: \(index.songs.map(\.catalog))")

        // The device has 새벽워십 and 등불 찬양; 「내린 채널」 it took off,
        // or never had. The catalog's videos join all the same.
        var joined = device
        joined.add(index, besides: ["d-star", "d-own"])
        expect(joined.entries.count == 4, "two songs added to the device's two: \(joined.entries.map(\.title))")
        let starEntry = joined.entry(star)
        expect(starEntry?.videos == ["d-star", "i-star", "i-star3"],
               "a song the device has gains the catalog's videos — under the device's title, each once, a channel it does not have too: \(starEntry?.videos ?? [])")
        expect(starEntry?.title == "새벽 별의 노래", "its title stays the device's")
        expect(starEntry?.otherKeys[.video] == SongKey("A"), "and takes the key the index's title states")
        let lampEntry = joined.entry(lamp)
        expect(lampEntry?.videos == ["i-lamp", "i-lamp2"], "a song the device has not is added with its videos: \(lampEntry?.videos ?? [])")
        expect(lampEntry?.title == "등불을 들고서" && lampEntry?.hymn == 288 && lampEntry?.otherKeys[.video] == SongKey("G")
               && lampEntry?.suggestedThemes == ["빛"], "with its number, key and themes")
        expect(joined.entry("강가에서")?.videos == ["i-gone"], "a song only a channel the device does not have sings is added too")
        expect(joined.positions[lamp].map { joined.entries[$0].id } == lamp, "the added song is found by its id")
        expect(joined.entries.first?.id == device.entries.first?.id, "the device's songs stay first, in their order")

        // Joined again — an index rebuilt from the same inputs — nothing doubles.
        var twice = joined
        twice.add(index, besides: ["d-star", "d-own"])
        expect(twice.entries == joined.entries, "joining twice changes nothing")

        // A device that has read nothing — signed out, no channel yet —
        // has the catalog's songs all the same.
        var bare = SongIndex.Built.empty
        bare.add(index, besides: [])
        expect(bare.entries.map(\.videos) == [["d-star", "i-star", "i-star3"], ["i-lamp", "i-lamp2"], ["i-gone"]],
               "a device with no videos of its own gets every song and video: \(bare.entries.map(\.videos))")

        // Short titles are not joined by how they begin: 「주님」 is not
        // 「주님의 은혜」. Five letters is short (SongIndex.build's rule).
        let short = SongIndex.build(services: [], videos: [
            SongIndex.Video(videoId: "d-short", title: "등불을 들고 | 새벽워십", channel: "새벽워십", channelId: "UCaaa"),
        ])
        var kept = short
        kept.add(index, besides: [])
        expect(kept.entries.count == 4 && kept.entries[0].videos == ["d-short"],
               "a five-letter title is its own song: \(kept.entries.map { ($0.title, $0.videos) })")

        // A shorter id the device's longer one begins with joins too.
        let long = SongIndex.build(services: [], videos: [
            SongIndex.Video(videoId: "d-long", title: "등불을 들고서 걸어가리 | 새벽워십", channel: "새벽워십", channelId: "UCaaa"),
        ])
        if long.entries.first?.id.hasPrefix(lamp) == true, long.entries.first?.id != lamp {
            var other = long
            other.add(index, besides: [])
            expect(other.entries.count == 3 && other.entries[0].videos == ["d-long", "i-lamp", "i-lamp2"]
                   && other.entries[1].videos == ["d-star", "i-star", "i-star3"],
                   "a song whose id begins with the index's is that song: \(other.entries.map { ($0.title, $0.videos) })")
        } else {
            expect(false, "the fixture's longer title was not read as expected: \(long.entries.map(\.title))")
        }

        // But not two songs the catalog has apart: the device's longer
        // title and the index's shorter one are each their own, and the
        // other way about — the index's songs are no longer joined on the
        // device to a song they were read apart from on the Mac.
        SongSearchSuggestions.isKnownSong = {
            [lamp, SongIndex.identity("등불을 들고서 걸어가리")].contains(SongSearchSuggestions.normalised($0))
        }
        var apart = long
        apart.add(index, besides: [])
        expect(apart.entries.count == 4 && apart.entries[0].videos == ["d-long"]
               && apart.entries.contains { $0.id == lamp && $0.videos == ["i-lamp", "i-lamp2"] },
               "two songs the catalog has apart stay apart: \(apart.entries.map { ($0.title, $0.videos) })")
        let shorter = SongIndex.build(services: [], videos: [
            SongIndex.Video(videoId: "d-lamp", title: "등불을 들고서 | 새벽워십", channel: "새벽워십", channelId: "UCaaa"),
        ])
        let longer = Self.index(#"{"version":1,"made":"2026-11-25","channels":[["UCbbb","들판워십"]],"videos":[["i-walk","등불을 들고서 걸어가리 | 들판워십",0,"2026-11-20",240]],"songs":[["\#(SongIndex.identity("등불을 들고서 걸어가리"))","등불을 들고서 걸어가리",0,"",[],[0]]]}"#)
        if let longer {
            var both = shorter
            both.add(longer, besides: [])
            expect(both.entries.count == 2 && both.entries[0].videos == ["d-lamp"] && both.entries[1].videos == ["i-walk"],
                   "the index's longer song is not the device's shorter one: \(both.entries.map { ($0.title, $0.videos) })")
        } else {
            expect(false, "the longer song's index did not read")
        }
        SongSearchSuggestions.isKnownSong = nil
    }

    /// The videos inside a catalog's file, as the builder writes them and
    /// as it might not.
    static func inACatalog(_ videos: String, _ read: VideoIndex) {
        // The builder's way (build-song-catalog.py attach_videos): no
        // spacing, the videos last. A song's own 「videos」 is a list of
        // ids, and a title may say anything.
        let compact = String(data: try! JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: Data(videos.utf8)),
                                                               options: [.sortedKeys]), encoding: .utf8)!
        let songs = #"[{"id":"c0001","title":"새벽 별 노래","charts":[],"videos":["v-new"]},"#
            + #"{"id":"c0002","title":"이름이 \",\"videos\":{ 인 곡 }","charts":[]}]"#
        let written = #"{"version":1,"made":"2026-11-24","sources":[],"songs":"# + songs + #","aliases":{"c0009":"c0001"},"videos":"# + compact + "}"
        let found = VideoIndex.section(ofCatalog: Data(written.utf8))
        expect(found?.atEnd == true, "the videos are found from the end of the catalog's file")
        let fromEnd = try? VideoIndex(catalog: Data(written.utf8))
        expect(fromEnd?.videos == read.videos && fromEnd?.songs == read.songs,
               "and are the videos written: \(fromEnd?.videos.count ?? -1) videos, \(fromEnd?.songs.count ?? -1) songs")
        expect((try? VideoIndex(catalog: Data((written + "\n").utf8)))?.videos == read.videos, "a line's end after the file is nothing")

        // Written another way — spaced out, another key after them — they
        // are still read, by reading all of it.
        let spaced = #"{ "version": 1, "songs": "# + songs + #", "videos": "# + videos + #", "aliases": {} }"#
        let other = VideoIndex.section(ofCatalog: Data(spaced.utf8))
        expect(other != nil && other?.atEnd == false, "not at the end, the videos are found by reading the whole file")
        expect((try? VideoIndex(catalog: Data(spaced.utf8)))?.songs == read.songs, "and are the same songs")
        let behind = #"{"version":1,"songs":[],"videos":"# + compact + #","aliases":{"c0009":"c0001"}}"#
        expect((try? VideoIndex(catalog: Data(behind.utf8)))?.videos == read.videos, "a key after them does not cut them short")

        // A catalog built before any video was read, and a file that is none.
        expect(VideoIndex.section(ofCatalog: Data(#"{"version":1,"songs":"#.utf8) + Data(songs.utf8) + Data("}".utf8)) == nil,
               "a catalog without videos has none — not a song's own list, and not a title that looks like them")
        expect((try? VideoIndex(catalog: Data())) == nil && (try? VideoIndex(catalog: Data("[]".utf8))) == nil, "no catalog, no videos")
        expect((try? VideoIndex(catalog: Data(#"{"songs":[],"videos":{"version":2,"channels":[],"videos":[],"songs":[]}}"#.utf8))) == nil,
               "videos of a newer version are left unread")
    }

    static func main() {
        let file = """
        {"version":1,"made":"2026-11-24",
         "channels":[["UCaaa","새벽워십"],["UCbbb","등불 찬양"]],
         "videos":[
          ["v-new","새벽 별 노래 | 새벽워십",0,"2026-11-20",312],
          ["v-old","등불을 들고 (Live)",1,"2019-03-01",287],
          ["v-nochannel","길 잃은 줄",7,"2020-01-01",200],
          ["v-nolength","길이 없는 줄",0,"2020-01-01",0],
          ["v-short","짧은 줄",0],
          ["v-new","같은 영상 두 번",1,"2026-11-21",300],
          ["v-noday","날짜 없는 영상",1,"",240]
         ],
         "songs":[
          ["새벽별노래","새벽 별 노래",0,"",["소망"],[0,5]],
          ["등불을들고","등불을 들고",288,"G",[],[1,2,3]],
          ["날짜없는영상","날짜 없는 영상",0,"Bbm",[],[6]],
          ["영상없는곡","영상 없는 곡",0,"",[],[2,3,9]],
          ["등불을들고","같은 곡 두 번",0,"",[],[1]],
          ["짧은줄","짧은 줄",0]
         ]}
        """
        guard let read = index(file) else {
            print("FAIL: the index is not read at all")
            exit(1)
        }
        expect(read.made == "2026-11-24", "the day it was made")
        expect(read.videos.map(\.id) == ["v-new", "v-old", "v-noday"],
               "videos read, the rows that are not videos skipped: \(read.videos.map(\.id))")
        let first = read.videos[0]
        expect(first.title == "새벽 별 노래 | 새벽워십" && first.channelId == "UCaaa"
               && first.channel == "새벽워십" && first.seconds == 312, "a video's facts")
        expect(first.thumbnail?.absoluteString == "https://i.ytimg.com/vi/v-new/mqdefault.jpg", "its picture")
        expect(read.videos[2].published == nil, "no day is no date, and still a video")

        // A day is noon UTC of that day: the same day everywhere a device is.
        // 2026-11-20T12:00:00Z
        expect(VideoIndex.date("2026-11-20")?.timeIntervalSince1970 == 1_795_176_000, "a day to a date")
        // 2019-03-01T12:00:00Z — past a leap day and a year's turn.
        expect(VideoIndex.date("2019-03-01")?.timeIntervalSince1970 == 1_551_441_600, "a day in March")
        expect(VideoIndex.date("2024-02-29")?.timeIntervalSince1970 == 1_709_208_000, "a leap day")
        expect(VideoIndex.date("2021-01-01")?.timeIntervalSince1970 == 1_609_502_400, "a new year's day")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        expect(first.published.map { calendar.component(.year, from: $0) } == 2026
               && first.published.map { calendar.component(.day, from: $0) } == 20, "the same day in Seoul")
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        expect(first.published.map { calendar.component(.day, from: $0) } == 20, "and in Los Angeles")
        for bad in ["", "2026", "2026-13-01", "2026-11-00", "어제", "11/20/2026"] {
            expect(VideoIndex.date(bad) == nil, "「\(bad)」 is not a day")
        }

        // Songs: their videos by place in the file, so a row skipped
        // above must not move a song onto its neighbour.
        expect(read.songs.map(\.id) == ["새벽별노래", "등불을들고", "날짜없는영상"],
               "songs read; one with no video left, a second of the same id and a short row skipped: \(read.songs.map(\.id))")
        expect(read.songs[0].videos.map { read.videos[$0].id } == ["v-new"],
               "a song's videos, the row that repeats a video skipped")
        expect(read.songs[1].videos.map { read.videos[$0].id } == ["v-old"],
               "a song's videos, the rows that are not videos skipped")
        expect(read.songs[2].videos.map { read.videos[$0].id } == ["v-noday"], "the place after skipped rows is the right video")
        expect(read.songs[0].hymn == nil && read.songs[0].key == nil && read.songs[0].themes == ["소망"], "a song's themes")
        expect(read.songs[1].hymn == 288 && read.songs[1].key == "G", "a song's number and key")

        // What joins a device's videos.
        func joining(_ have: Set<String>) -> [String] {
            read.videos.filter { read.joins($0, besides: have) }.map(\.id)
        }
        expect(joining([]) == ["v-new", "v-old", "v-noday"], "every video, whatever channels a device has")
        expect(joining(["v-old"]) == ["v-new", "v-noday"], "a video the device has read is the device's")
        expect(read.video("v-old")?.channel == "등불 찬양" && read.video("v-nochannel") == nil && read.video("없음") == nil,
               "a video by its id: whose it is; none for a row that was not a video")

        joiningSongs()
        inACatalog(file, read)

        // Not an index.
        expect(index(#"{"version":1,"channels":[],"videos":[]}"#) == nil, "no songs key")
        expect(index("") == nil, "an empty file")
        expect(index("[]") == nil, "not an object")
        expect(index(#"{"version":2,"channels":[],"videos":[]}"#) == nil, "a newer version is left unread")
        expect(index(#"{"version":1,"channels":[]}"#) == nil, "no videos key")
        expect(index(#"{"version":1,"channels":[],"videos":[],"songs":[]}"#)?.videos.isEmpty == true, "an empty index is an index")

        if failures == 0 {
            print("all video index checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
