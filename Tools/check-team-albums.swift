//
//  check-team-albums.swift
//  SolaPraise
//
//  Checks the 워십팀 lens's teams, songs and albums (TeamAlbums): a team known
//  only by its discography is there; a channel and the discography that
//  is the same team are one team; a playlist and a release of nearly the
//  same songs are one album, a few songs in common are not; singles are
//  one card; and every track has a video where the catalog has any.
//  Teams, albums and titles are made up.
//
//  WHY THIS EXISTS: the lens showed ten teams of some forty and nothing
//  said thirty were missing — it read one of the two ways the catalog
//  knows an album. And two albums joined as one, or one team shown as
//  two, looks like any other list of albums.
//
//  Run:
//      swiftc -O -o /tmp/teamalbums \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Bible/ScriptureReference.swift \
//          Sources/Feed/SongCatalog.swift Sources/Feed/SongScripture.swift \
//          Sources/Feed/VideoIndex.swift Sources/Feed/TeamAlbums.swift Tools/check-team-albums.swift
//      /tmp/teamalbums
//

import Foundation

/// What ScriptureReference needs of the Bible's models, as
/// check-song-catalog.swift stands it in.
enum Psalms { static let chapterCount = 150 }

@main
enum CheckTeamAlbums {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if condition { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
    }

    /// One song: where a channel's playlists have it, and which releases.
    static func song(_ n: Int, lists: [(ch: String, list: String, title: String, track: Int, year: Int)] = [],
                     releases: [(src: String, album: String, no: Int, kind: String, year: Int)] = [],
                     sung: [String] = [], videos: [String] = []) -> String {
        let albums = lists.map {
            #"{"ch":"\#($0.ch)","list":"\#($0.list)","title":"\#($0.title)","track":\#($0.track),"video":"\#($0.list)-v\#(n)","year":\#($0.year)}"#
        }
        let out = releases.map {
            #"{"src":"\#($0.src)","album":"\#($0.album)","no":\#($0.no),"kind":"\#($0.kind)","year":\#($0.year)}"#
        }
        let teams = sung.map { #"{"ch":"\#($0)","video":"\#($0)-own\#(n)","year":2020}"# }
        let uploads = videos.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"id":"c\#(n)","title":"노래 \#(n)","charts":[],"albums":[\#(albums.joined(separator: ","))],"#
            + #""releases":[\#(out.joined(separator: ","))],"sung":[\#(teams.joined(separator: ","))],"videos":[\#(uploads)]}"#
    }

    static func main() throws {
        var songs: [String] = []
        // 가 팀: channel v1 and discography d1. 첫 앨범 is both a playlist
        // (songs 1–6) and a release (songs 1–5): one album.
        for n in 1...5 {
            songs.append(song(n, lists: [("v1", "P1", "가 팀 1집 | 첫 앨범 M/V", n, 2021)],
                              releases: [("d1", "첫 앨범", 6 - n, "album", 2019)]))
        }
        songs.append(song(6, lists: [("v1", "P1", "가 팀 1집 | 첫 앨범 M/V", 6, 2021)]))
        // A playlist of other things, and a big one that happens to hold
        // all three songs of a small release: not that release.
        songs.append(song(7, lists: [("v1", "P2", "밴드 캠", 1, 2022)]))
        for n in 8...10 {
            songs.append(song(n, lists: [("v1", "P3", "가사 영상", n, 2023)], releases: [("d1", "작은 EP", n, "EP", 2020)]))
        }
        for n in 11...18 { songs.append(song(n, lists: [("v1", "P3", "가사 영상", n, 2023)])) }
        // Three singles and a live album with no playlist; the team's own
        // video of one of its songs.
        for n in 19...21 { songs.append(song(n, releases: [("d1", "싱글 \(n) - Single", 1, "single", 2000 + n)])) }
        songs.append(song(22, releases: [("d1", "실황", 1, "live", 2018)], sung: ["v1"]))
        songs.append(song(23, releases: [("d1", "실황", 2, "live", 2018)]))
        // 나 팀: a discography and nothing else.
        for n in 24...26 { songs.append(song(n, releases: [("d2", "나 팀 1집", n - 23, "album", 2010)])) }
        // 다 채널: its own playlists, two songs of 가 팀's among them — not 가 팀.
        songs.append(song(27, lists: [("v2", "Q1", "찬송가 모음", 1, 2024)]))
        songs.append(song(28, lists: [("v2", "Q1", "찬송가 모음", 2, 2024)], releases: [("d1", "실황", 3, "live", 2018)]))
        // A release of a source that is no team's discography.
        songs.append(song(29, releases: [("cl", "고전 모음", 1, "album", 1990)]))

        let json = #"{"version":1,"made":"2026-01-01","sources":["#
            + #"{"id":"v1","kind":"channel","name":"GA TEAM"},{"id":"v2","kind":"channel","name":"다 채널"},"#
            + #"{"id":"d1","kind":"discography","name":"가 팀"},{"id":"d2","kind":"discography","name":"나 팀"},"#
            + #"{"id":"cl","kind":"canon","name":"고전"}],"songs":[\#(songs.joined(separator: ","))]}"#
        let catalog = try SongCatalog(data: Data(json.utf8))
        let model = TeamAlbums(catalog: catalog)

        expect(model.teams.map(\.name) == ["가 팀", "나 팀", "다 채널"],
               "three teams, the one with most songs first; the canon is no team — \(model.teams.map(\.name))")
        guard let ga = model.teams.first(where: { $0.id == "d1" }) else { expect(false, "가 팀 is there"); exit(1) }
        expect(!model.teams.contains { $0.id == "v1" }, "its channel is not a second team")
        expect(model.teams.contains { $0.id == "d2" && $0.albums.count == 1 && $0.songs == 3 },
               "a team known only by its discography is there")
        expect(model.teams.contains { $0.id == "v2" }, "a channel sharing one song with a team is its own team")

        let first = ga.albums.first { $0.title == "첫 앨범" }
        expect(first != nil && !ga.albums.contains { $0.title.contains("M/V") }, "a playlist and a release of the same songs: one album, the release's name")
        expect(first?.kind == .album && first?.year == 2019, "…its kind and year")
        expect(first?.tracks.map(\.song.id) == ["c5", "c4", "c3", "c2", "c1", "c6"],
               "…the release's order, then the playlist's song it does not list — \(first?.tracks.map(\.song.id) ?? [])")
        expect(first?.tracks.allSatisfy { $0.video?.hasPrefix("P1-") == true } == true, "…the playlist's videos")
        expect(first?.cover == "P1-v5", "an album's picture is its first track's video")

        let lyric = ga.albums.first { $0.title == "가사 영상" }, small = ga.albums.first { $0.title == "작은 EP" }
        expect(lyric?.tracks.count == 11 && lyric?.kind == .playlist, "a big playlist stays itself")
        expect(small?.tracks.count == 3 && small?.kind == .ep, "…and the small release inside it stays its own album")
        expect(small?.tracks.first?.video == "P3-v8", "a release's track with no video of its own takes any the catalog has")

        let singles = ga.albums.filter { $0.kind == .single }
        expect(singles.count == 1 && singles.first?.tracks.map(\.lead) == ["2021", "2020", "2019"],
               "three singles: one card, newest first, each by its year — \(singles.first?.tracks.map(\.lead) ?? [])")
        expect(ga.albums.last?.kind == .single, "the singles' card comes last")
        expect(ga.albumsLabel.name == "앨범" && ga.albumsLabel.count == ga.albums.count,
               "a team with albums: 「앨범」 and how many cards — \(ga.albumsLabel)")
        var onlySingles = ga
        onlySingles.albums = singles
        expect(onlySingles.albumsLabel.name == "싱글" && onlySingles.albumsLabel.count == 3,
               "a team of singles alone: 「싱글」 and the songs released so, not 「앨범 1」 — \(onlySingles.albumsLabel)")
        let live = ga.albums.first { $0.title == "실황" }
        expect(live?.tracks.first?.video == "v1-own22", "the team's own video of a song before another's")
        expect(live?.tracks.count == 3 && live?.tracks.dropFirst().first?.video == nil, "a track with no video anywhere is still listed")
        expect(live?.playable.map(\.video) == ["v1-own22", "Q1-v28"], "an album plays the tracks that have a video")
        let years = ga.albums.dropLast().map { $0.year ?? 0 }
        expect(years == years.sorted(by: >), "albums newest first — \(years)")
        expect(ga.songs == 24, "a team counts its different songs — \(ga.songs)")
        expect(Set(ga.albums.map(\.id)).count == ga.albums.count, "every album has its own id")

        // A team's songs are more than its albums: what its channel has a
        // video of (user, 2026-11-29 — a team shown as one card of six
        // singles, its channel singing a hundred catalog songs).
        //   라 팀 (d3): one single; its channel 「RA TEAM 라온 팀」 sings that
        //     song and two more — the channel is its by name.
        //   마 워십 (d4): five songs on an album; a channel named otherwise
        //     sings all five and one more — its by the songs they share.
        //   바 채널: no team's — a team of its own, songs and no albums.
        var more: [String] = []
        more.append(song(40, releases: [("d3", "라 싱글 - Single", 1, "single", 2022)], videos: ["ra40new", "ra40old", "ba40"]))
        more.append(song(41, videos: ["ra41"]))
        more.append(song(42, videos: ["ra42"]))
        for n in 43...47 { more.append(song(n, releases: [("d4", "마 1집", n - 42, "album", 2015)], videos: ["ma\(n)"])) }
        more.append(song(48, videos: ["ma48", "ba48"]))
        more.append(song(49, releases: [("d4", "마 1집", 9, "album", 2015)]))
        let moreJSON = #"{"version":1,"made":"2026-01-01","sources":["#
            + #"{"id":"d3","kind":"discography","name":"라온 팀"},{"id":"d4","kind":"discography","name":"마 워십"}],"#
            + #""songs":[\#(more.joined(separator: ","))]}"#
        var rows: [String] = [#"["ra40new","노래 40 (라이브)",0,"2025-03-01",300]"#, #"["ra40old","노래 40",0,"2023-03-01",300]"#,
                              #"["ra41","노래 41",0,"2024-06-01",300]"#, #"["ra42","노래 42",0,"2021-06-01",300]"#,
                              #"["ba40","노래 40 커버",2,"2026-01-01",300]"#, #"["ba48","노래 48 커버",2,"2020-01-01",300]"#,
                              #"["ma48","노래 48",1,"2019-05-05",300]"#]
        for n in 43...47 { rows.append(#"["ma\#(n)","노래 \#(n)",1,"2016-01-\#(n - 30)",300]"#) }
        let videosJSON = #"{"version":1,"made":"2026-01-01","channels":[["UCra","RA TEAM 라온 팀"],["UCma","다른 이름"],["UCba","바 채널"]],"#
            + #""videos":[\#(rows.joined(separator: ","))],"songs":[]}"#
        let index = try VideoIndex(data: Data(videosJSON.utf8))
        let wider = TeamAlbums(catalog: try SongCatalog(data: Data(moreJSON.utf8)), videos: index)
        let ra = wider.teams.first { $0.id == "d3" }, ma = wider.teams.first { $0.id == "d4" }, ba = wider.teams.first { $0.id == "UCba" }
        expect(wider.teams.count == 3 && ra != nil && ma != nil && ba != nil,
               "a channel is its team's and not a second team; a channel that is no team's is one — \(wider.teams.map(\.id))")
        expect(ra?.all.map(\.song.id) == ["c40", "c41", "c42"] && ra?.songs == 3 && ra?.albums.count == 1,
               "a team's songs: what its channel sings, newest first, beside its albums — \(ra?.all.map(\.song.id) ?? [])")
        expect(ra?.all.map(\.lead) == ["2025", "2024", "2021"] && ra?.all.first?.video == "ra40new",
               "…each by the year of the team's newest video of it, and that video — \(ra?.all.map(\.lead) ?? [])")
        expect(ra?.albums.first?.tracks.first?.video == "ra40new", "an album's track plays the team's own video, not another channel's cover")
        expect(ma?.all.map(\.song.id) == ["c48", "c47", "c46", "c45", "c44", "c43", "c49"] && ma?.songs == 7,
               "a channel named otherwise is the team's by the songs they share; a song only an album has comes by the album's year — \(ma?.all.map(\.song.id) ?? [])")
        expect(ma?.all.last?.lead == "2015" && ma?.all.last?.video == nil, "…led by that year, listed without a video")
        expect(ba?.albums.isEmpty == true && ba?.all.map(\.song.id) == ["c40", "c48"] && ba?.name == "바 채널",
               "a channel with no albums is a team of songs — \(ba?.all.map(\.song.id) ?? [])")
        expect(ra?.playable.map(\.video) == ["ra40new", "ra41", "ra42"], "a team's songs play, each its own video")
        expect(ga.all.count == 24 && ga.songs == 24 && ga.all.first?.lead == "2023",
               "with no videos read a team's songs are its albums', newest first — \(ga.all.count), \(ga.all.first?.lead ?? "")")
        expect(TeamAlbums.sameName("아가파오 워십", "아가파오워십") && TeamAlbums.sameName("WECCLESIA 위클레시아", "위클레시아")
               && !TeamAlbums.sameName("가", "가 팀") && !TeamAlbums.sameName("더라이트 The Light", "더라이트워십"),
               "a channel's name is a team's when one holds the other, and never by a word of two letters")

        print(failures == 0 ? "\nall passed" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
