//
//  check-today-songs.swift
//  SolaPraise
//
//  Checks which songs the 오늘 screen puts under the day's readings
//  (TodaySongs): a psalm read whole takes every song of that psalm; a
//  reading of verses takes the songs of those verses first — and a song
//  printed over the whole chapter — then the chapter's other songs,
//  marked; a song of another chapter or book never; a song under two
//  readings is listed once. Titles and references here are made up.
//
//  WHY THIS EXISTS: all of it fails quietly. A song under the wrong
//  reading is a line on the first screen saying 「오늘 말씀의 찬양」 of a
//  song that is not; a rule too strict is an empty step that looks like
//  a day with no songs.
//
//  With a catalog it says how many of the 150 psalms have a song, and a
//  song with a video — how often the step has something to play:
//      /tmp/todaysongs Resources/song-catalog.json
//
//  Run:
//      swiftc -O -o /tmp/todaysongs \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Bible/ScriptureReference.swift \
//          Sources/Feed/SongCatalog.swift Sources/Feed/SongScripture.swift \
//          Sources/Home/TodaySongs.swift \
//          Tools/check-today-songs.swift
//      /tmp/todaysongs
//

import Foundation

/// What ScriptureReference needs of the Bible's models, as
/// check-scripture-reference.swift stands it in.
enum Psalms { static let chapterCount = 150 }

@main
enum CheckTodaySongs {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition {
            failures += 1
            print("FAIL: \(what)")
        }
    }

    static let fixture = #"""
    {"version":1,"made":"2026-01-01","sources":[{"id":"b","kind":"blog","name":"블로그"}],
     "songs":[
      {"id":"t01","title":"목자의 노래","charts":[],"videos":["v01"],
       "bible":[{"b":"PSA","c":23,"v":"1","how":"quote","from":"index"}]},
      {"id":"t02","title":"푸른 풀밭","charts":[],
       "bible":[{"b":"PSA","c":23,"v":"2-3","how":"printed","from":"chart"}]},
      {"id":"t03","title":"시편 스물셋","charts":[],"videos":["v03"],
       "bible":[{"b":"PSA","c":23,"how":"motif","from":"index"}]},
      {"id":"t04","title":"다른 시편","charts":[],"videos":["v04"],
       "bible":[{"b":"PSA","c":24,"v":"7","how":"quote","from":"index"}]},
      {"id":"t05","title":"거룩 거룩","charts":[],"videos":["v05"],
       "bible":[{"b":"ISA","c":6,"v":"3","how":"quote","from":"index"},
                {"b":"REV","c":4,"v":"8","how":"quote","from":"index"}]},
      {"id":"t06","title":"나를 보내소서","charts":[],"videos":["v06"],
       "bible":[{"b":"ISA","c":6,"v":"8","how":"quote","from":"index"}]},
      {"id":"t07","title":"성전에 가득한","charts":[],
       "bible":[{"b":"ISA","c":6,"v":"1-4","how":"motif","from":"index"}]},
      {"id":"t08","title":"이사야 육장","charts":[],"videos":["v08"],
       "bible":[{"b":"ISA","c":6,"how":"motif","from":"index"}]},
      {"id":"t09","title":"절 둘의 노래","charts":[],"videos":["v09"],
       "bible":[{"b":"ISA","c":6,"v":"5,8","how":"quote","from":"index"}]},
      {"id":"t10","title":"추정뿐인 노래","charts":[],"videos":["v10"],
       "bible":[{"b":"PSA","c":23,"v":"4","how":"motif","from":"claude","medium":true}]},
      {"id":"t11","title":"두 말씀의 노래","charts":[],"videos":["v11"],
       "bible":[{"b":"PSA","c":23,"v":"6","how":"quote","from":"index"},
                {"b":"ISA","c":6,"v":"3","how":"quote","from":"index"}]}
     ]}
    """#

    static func passage(_ code: String, _ chapter: Int, _ verses: String? = nil) -> ScriptureReference.Passage {
        ScriptureReference.passage(code: code, chapter: chapter, verses: verses)!
    }

    static func main() {
        let args = CommandLine.arguments.dropFirst()
        if let path = args.first {
            report(catalogPath: path)
            return
        }

        let catalog = try! SongCatalog(data: Data(fixture.utf8))
        let scripture = SongScripture(catalog: catalog)
        func rows(_ readings: [ScriptureReference.Passage]) -> [TodaySongs.Row] {
            TodaySongs.rows(readings: readings, scripture: scripture, video: catalog.video)
        }

        // A psalm read whole: every song of it, in the Bible's order — the
        // whole psalm's before its verses — and nothing of the next psalm.
        let psalm = rows([passage("PSA", 23)])
        expect(psalm.map(\.id) == ["t03", "t01", "t02", "t11"],
               "a psalm read whole takes every song of that psalm, in order: \(psalm.map(\.id))")
        expect(psalm.allSatisfy(\.exact), "every song of a psalm read whole is of the reading")
        expect(psalm.first?.reading == "시편 23편" && psalm.first { $0.id == "t01" }?.place == "시 23:1",
               "a row says its reading and its own verse: \(psalm.map { $0.reading + " / " + $0.place })")
        expect(psalm.first { $0.id == "t02" }?.video == nil && psalm.first { $0.id == "t01" }?.video == "v01",
               "a song's video, where it has one")
        expect(!psalm.contains { $0.id == "t10" },
               "a passage that is only Claude's guess files a song under nothing")

        // Verses read: those verses' songs and the whole chapter's first,
        // then the chapter's others, marked.
        let verses = rows([passage("ISA", 6, "1-4")])
        expect(verses.filter(\.exact).map(\.id) == ["t08", "t07", "t05", "t11"],
               "verses read take their songs and the whole chapter's: \(verses.filter(\.exact).map(\.id))")
        expect(verses.filter { !$0.exact }.map(\.id) == ["t09", "t06"],
               "the chapter's other verses come after, marked: \(verses.filter { !$0.exact }.map(\.id))")
        expect(verses.first { $0.id == "t05" }?.place == "사 6:3",
               "a song of two books is shown under the verse read: \(verses.first { $0.id == "t05" }?.place ?? "-")")
        expect(rows([passage("ISA", 6, "8-13")]).filter(\.exact).map(\.id) == ["t08", "t09", "t06"],
               "「5,8」 meets a reading of verse 8: \(rows([passage("ISA", 6, "8-13")]).filter(\.exact).map(\.id))")

        // Another chapter, another book: nothing.
        expect(rows([passage("PSA", 25)]).isEmpty, "a psalm no song is made from has none")
        expect(rows([passage("ISA", 7, "3")]).isEmpty, "the next chapter's verse 3 is not this one's")

        // Two readings: the first's songs, then the second's; one song once.
        let both = rows([passage("PSA", 23), passage("ISA", 6, "1-4")])
        expect(both.prefix(4).map(\.id) == ["t03", "t01", "t02", "t11"]
                   && both.dropFirst(4).map(\.id) == ["t08", "t07", "t05", "t09", "t06"],
               "two readings in their order, a song of both listed once: \(both.map(\.id))")
        expect(both.first { $0.id == "t11" }?.reading == "시편 23편", "…under the first reading it meets")

        // A psalm with no song: the book's songs from there on, and round.
        let book = TodaySongs.bookRows(code: "PSA", from: 24, scripture: scripture, video: catalog.video)
        expect(book.map(\.id) == ["t04", "t03", "t01", "t02", "t11"],
               "a book's songs from a chapter on, then the ones before: \(book.map(\.id))")
        expect(book.allSatisfy { !$0.exact && $0.reading == "시편" }, "…none of them the day's reading")

        // 오늘의 찬양: one song, the nearest to what is read, and another
        // each day where a reading has several.
        func today(_ readings: [ScriptureReference.Passage], day: Int) -> [String] {
            guard let chosen = TodaySongs.today(rows(readings), day: day) else { return [] }
            return [chosen.one.id] + chosen.others.map(\.id)
        }
        let qtThenPsalm = [passage("ISA", 6, "1-4"), passage("PSA", 23)]
        expect(today(qtThenPsalm, day: 0) == ["t08", "t05", "t11", "t03", "t01", "t09", "t06"],
               "the passage's verses first, then the psalm, the chapter's others last; none without a video: "
                   + "\(today(qtThenPsalm, day: 0))")
        expect(today(qtThenPsalm, day: 1).first == "t05" && today(qtThenPsalm, day: 2).first == "t11"
                   && today(qtThenPsalm, day: 3).first == "t08",
               "another of the passage's each day, and round: "
                   + "\((0...3).map { today(qtThenPsalm, day: $0).first ?? "-" })")
        expect(today(qtThenPsalm, day: 1) == ["t05", "t11", "t08", "t03", "t01", "t09", "t06"],
               "the others follow from the one chosen: \(today(qtThenPsalm, day: 1))")
        expect(today([passage("ISA", 7, "1-9"), passage("PSA", 23)], day: 0).first == "t03",
               "a passage with no song: the psalm's: \(today([passage("ISA", 7, "1-9"), passage("PSA", 23)], day: 0))")
        let later = today([passage("ISA", 6, "9-13"), passage("PSA", 25)], day: 0)
        expect(later.first == "t08" && Set(later.dropFirst()) == ["t05", "t06", "t09", "t11"]
                   && today([passage("ISA", 6, "9-13"), passage("PSA", 25)], day: 1).first == "t08",
               "the whole chapter's song is of the passage, every day; the other verses' only follow: \(later)")
        expect(today([passage("ISA", 7, "1-9"), passage("PSA", 25)], day: 0).isEmpty, "nothing to play is no song")
        expect(rows([passage("PSA", 23)]).first { $0.id == "t01" }?.from == "시편 23:1"
                   && rows([passage("PSA", 23)]).first { $0.id == "t03" }?.from == "시편 23편",
               "a song's passage in full: \(rows([passage("PSA", 23)]).map(\.from))")

        expect(TodaySongs.verses("1-3,5") == [1, 2, 3, 5] && TodaySongs.verses("가") == [],
               "verses as numbers; none for what is not a number")

        if failures == 0 {
            print("ok — today's songs: a psalm whole, verses first, the chapter's others marked, nothing of another")
        }
        exit(failures == 0 ? 0 : 1)
    }

    /// How often the step has something: of the 150 psalms, those with a
    /// song, and with one to play.
    static func report(catalogPath: String) {
        guard let data = FileManager.default.contents(atPath: catalogPath),
              let catalog = try? SongCatalog(data: data) else {
            print("cannot read \(catalogPath)")
            exit(2)
        }
        let scripture = SongScripture(catalog: catalog)
        var withSong = 0, withVideo = 0, songs = 0
        for chapter in 1...Psalms.chapterCount {
            let rows = TodaySongs.rows(readings: [passage("PSA", chapter)], scripture: scripture, video: catalog.video)
            if !rows.isEmpty { withSong += 1 }
            if rows.contains(where: { $0.video != nil }) { withVideo += 1 }
            songs += rows.count
        }
        print("psalms with a song: \(withSong)/150, with a song to play: \(withVideo)/150, \(songs) songs in all")
        var chapters = 0, chaptersWithVideo = 0
        for (code, last) in ScriptureReference.chapterCounts where code != "PSA" {
            for chapter in 1...last {
                chapters += 1
                let rows = TodaySongs.rows(readings: [passage(code, chapter)], scripture: scripture, video: catalog.video)
                if rows.contains(where: { $0.video != nil }) { chaptersWithVideo += 1 }
            }
        }
        print("other chapters with a song to play: \(chaptersWithVideo)/\(chapters)")
    }
}
