//
//  check-song-catalog.swift
//  SolaPraise
//
//  Checks how the song catalog (SongCatalog) joins a title to a song:
//  spacing and punctuation do not matter, a second title or an English one
//  joins, a title in parentheses or beside its English half joins — and a
//  title one letter off, or one two songs share, joins nothing. Also the
//  scripture lines songbooks print, and the songs the catalog connects.
//  Titles, names and references here are made up.
//
//  WHY THIS EXISTS: every one of these fails quietly. A near title joined
//  lends a song another song's 원키; an English title two songs share
//  joins a video to the wrong one; a scripture line misread is a song
//  missing under its psalm. None of it raises an error — the song just
//  says something untrue.
//
//  With a catalog and a list of titles (one a line), it also says how many
//  of the titles the catalog has, and how — the titles themselves stay
//  out of the output unless --list is given:
//      /tmp/songcatalog Resources/song-catalog.json titles.txt [--list]
//
//  Run:
//      swiftc -O -o /tmp/songcatalog \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Bible/ScriptureReference.swift \
//          Sources/Feed/SongCatalog.swift Sources/Feed/SongScripture.swift \
//          Tools/check-song-catalog.swift
//      /tmp/songcatalog
//

import Foundation

/// What ScriptureReference needs of the Bible's models, as
/// check-scripture-reference.swift stands it in: the rest of BibleModels
/// needs the reading settings and the app.
enum Psalms { static let chapterCount = 150 }

@main
enum CheckSongCatalog {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition {
            failures += 1
            print("FAIL: \(what)")
        }
    }

    static let bibleFixture = #"""
    {"version":1,"made":"2026-01-01","sources":[{"id":"b","kind":"blog","name":"블로그"}],
     "songs":[
      {"id":"c0101","title":"일어나 노래","scripture":["창 1:1"],"charts":[{"src":"b","post":1}],
       "bible":[{"b":"PSA","c":19,"v":"1","how":"printed","from":"chart"},
                {"b":"ISA","c":60,"v":"1-3","how":"quote","from":"claude","sure":true},
                {"b":"REV","c":4,"how":"motif","from":"index"},
                {"b":"EPH","c":2,"v":"21-22","how":"motif","from":"claude","medium":true}]},
      {"id":"c0102","title":"목자의 노래","charts":[],
       "bible":[{"b":"PSA","c":23,"v":"1","how":"quote","from":"claude"}]},
      {"id":"c0103","title":"옛 카탈로그 노래","scripture":["요 3:16"],"charts":[]}
     ]}
    """#

    static let fixture = #"""
    {"version":1,"made":"2026-01-01",
     "sources":[{"id":"b","kind":"blog","name":"블로그","postURL":"https://example.com/{post}"},
                {"id":"k","kind":"book","name":"노래책 1집","short":"노래책1"},
                {"id":"v1","kind":"channel","name":"가상 찬양팀"},
                {"id":"h","kind":"hymnal","name":"가상 찬송가","short":"찬송가","postURL":"https://example.com/hymn/{post}"},
                {"id":"o","kind":"hymnal-old","name":"옛 찬송가","short":"옛"},
                {"id":"p","kind":"publisher","name":"가상 출판사","short":"출판사","postURL":"https://example.com/song/{post}"}],
     "songs":[
      {"id":"c0001","title":"새벽 별 노래","variants":["별빛 아래 서서"],"english":["Morning Star Song"],
       "by":["홍길동"],"keys":["G","A"],"originalKey":"A","medley":["c0002"],"scripture":["시 19:1"],
       "books":[{"book":"k","no":12}],
       "charts":[{"src":"b","post":7,"keys":["G","A"],"orig":"A"},{"src":"k","no":12,"keys":["G"]}]},
      {"id":"c0002","title":"푸른 들판 지나","by":["홍길동"],"keys":["E"],"scripture":["시편 19편"],
       "medley":["c0001"],"charts":[{"src":"b","post":8,"medley":true}]},
      {"id":"c0003","title":"작은 빛 하나","english":["Morning Star Song"],"charts":[{"src":"b","post":9}],
       "videos":["up3b","up3a"]},
      {"id":"c0004","title":"승리의 깃발","charts":[{"src":"k","no":40}],"books":[{"book":"k","no":40}]},
      {"id":"c0005","title":"승리의 깃발을","charts":[{"src":"k","no":41}],"books":[{"book":"k","no":41}]},
      {"id":"c0006","title":"같은 이름","charts":[{"src":"b","post":10}]},
      {"id":"c0007","title":"다른 노래","variants":["같은 이름","둘이 함께"],"charts":[{"src":"b","post":11}]},
      {"id":"c0008","title":"세 번째 노래","variants":["둘이 함께"],"english":["Morning"],
       "by":["작자미상"],"scripture":["요일 1:5, 시 123:1","요 10:11,14"],"charts":[{"src":"b","post":12}]},
      {"id":"c0009","title":"마지막 곡","by":["작자미상"],"charts":[{"src":"b","post":13}],
       "albums":[{"ch":"v1","list":"PL1","title":"첫 앨범","year":2024,"track":1,"video":"vid1"},
                 {"ch":"v1","list":"PL2","title":"둘째 앨범","year":2025,"track":3,"video":"vid2"}],
       "sung":[{"ch":"v1","video":"vid2","year":2025}],"videos":["up9","vid2"]},
      {"id":"c0010","title":"앨범 동무","charts":[],"albums":[{"ch":"v1","list":"PL1","title":"첫 앨범","year":2024,"track":2,"video":"vid3"}],
       "sung":[{"ch":"v1","video":"vid3","year":2024}]},
      {"id":"c0011","title":"끝맺는 노래","hymn":644,"english":["Closing Song"],"books":[{"book":"h","no":644}],
       "refs":[{"src":"h","id":644}],"themes":["송영"],"time":"4/4","charts":[]},
      {"id":"c0012","title":"끝맺는 노래","hymn":645,"books":[{"book":"h","no":645},{"book":"o","no":558}],"charts":[]},
      {"id":"c0013","title":"높은 곳의 노래","hymn":8,"english":["Song of the High Place"],"originalKey":"Eb",
       "credit":{"words":"가나다","music":"《옛 노래책》(1800) 수록 선율"},
       "books":[{"book":"h","no":8},{"book":"o","no":9}],"charts":[]},
      {"id":"c0014","title":"빛의 노래","english":["Song Of Light"],"ccli":1234567,"themes":["Easter","Praise"],
       "by":["Ann Roe","Jane Doe"],"knownBy":"Jane Doe","refs":[{"src":"p","id":42}],"charts":[]},
      {"id":"c0015","title":"다른 빛 노래","english":["Light Song (Live)"],"ccli":1234567,"charts":[]},
      {"id":"c0016","title":"Evening Light","charts":[{"src":"b","post":14}]},
      {"id":"c0017","title":"먼 길","variants":["먼 길을 걸어"],"apart":["UCother"],"charts":[{"src":"b","post":15}]}
     ],
     "aliases":{"c0099":"c0013"}}
    """#

    static func main() {
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
        if args.count >= 2 {
            report(catalogPath: args[args.startIndex], titlesPath: args[args.startIndex + 1],
                   list: CommandLine.arguments.contains("--list"))
            return
        }
        guard let catalog = try? SongCatalog(data: Data(fixture.utf8)) else {
            print("FAIL: the fixture does not decode")
            exit(1)
        }
        func id(_ title: String) -> String? { catalog.match(title)?.song.id }
        let first0 = catalog.song("c0001")!
        // What a video's title is read against: a song by its own words,
        // whole — and never a name the catalog credits, though an album
        // listing once brought one in as a song.
        expect(catalog.knows(first0.title) && catalog.knows(" \(first0.title) "), "the catalog knows a song by its title")
        expect(!catalog.knows("홍길동"), "a credited name is not a song a title could be read as")
        expect(!catalog.knows("\(first0.title) (어느 팀)"), "nor a title with more beside it: the reader cuts that away first")
        func how(_ title: String) -> SongCatalog.How? { catalog.match(title)?.how }

        // Spacing, punctuation and case are not the song.
        expect(id("새벽 별 노래") == "c0001" && how("새벽 별 노래") == .title, "own title")
        expect(id("새벽별노래") == "c0001", "written solid")
        expect(id("새벽, 별 노래!") == "c0001", "punctuation")
        expect(id("  새벽 별   노래 ") == "c0001", "extra spacing")
        // A second title joins; so does an English title one song has.
        expect(id("별빛 아래 서서") == "c0001" && how("별빛 아래 서서") == .variant, "second title")
        expect(id("별빛아래서서") == "c0001", "second title solid")
        // Pieces: outside the parentheses, inside them, the Korean half.
        expect(id("새벽 별 노래 (Live)") == "c0001" && how("새벽 별 노래 (Live)") == .part, "a version in parentheses")
        expect(id("모르는 제목 (별빛 아래 서서)") == "c0001", "the second title in parentheses")
        expect(id("새벽 별 노래 [찬송가 12장]") == "c0001", "a hymn number in brackets")
        expect(id("푸른 들판 지나 Green Fields") == "c0002", "the Korean half beside an English one")
        // A Short's caption (knowsClip): with Korean in it, any match; in
        // Latin letters alone only a song's own title — a slogan in
        // English is not the Korean song that goes by those words.
        expect(catalog.knowsClip("새벽 별 노래") && catalog.knowsClip("별빛 아래 서서") && catalog.knowsClip("새벽 별 노래 (Live)"),
               "a clip's Korean caption names the song by its title, a second title or a piece")
        expect(how("SONG OF THE HIGH PLACE") == .english && !catalog.knowsClip("SONG OF THE HIGH PLACE"),
               "a clip's caption in English is not the Korean song known by that name in English")
        expect(catalog.knowsClip("Evening Light") && !catalog.knowsClip("Evening"),
               "…but is a song titled so in English")
        // A namesake: on one channel the title is another song's.
        expect(catalog.isAnother(title: "먼 길", channel: "UCother") && catalog.isAnother(title: " 먼길을 걸어 ", channel: "UCother"),
               "a title, or a second title, that on one channel is another song")
        expect(!catalog.isAnother(title: "먼 길", channel: "UCown") && !catalog.isAnother(title: "먼 길", channel: nil)
                && !catalog.isAnother(title: "새벽 별 노래", channel: "UCother") && id("먼 길") == "c0017",
               "…and on any other channel, or of any other title, is the catalog's song")
        // Search, for a person choosing: near titles welcome, best first.
        func found(_ text: String) -> [String] { catalog.search(text).map(\.id) }
        expect(found("승리의 깃발").prefix(2) == ["c0004", "c0005"], "search: the whole title, then a longer one")
        expect(Set(found("깃발")) == ["c0004", "c0005"], "search: a word inside titles")
        expect(found("별노래").first == "c0001", "search: written solid, inside a title")
        expect(found("별빛 아래").first == "c0001", "search: a second title")
        expect(found("morning").first == "c0008", "search: an English title that is the word itself first")
        expect(Set(found("morning")) == ["c0001", "c0003", "c0008"], "search: every English title starting so")
        expect(found("노").isEmpty, "search: one letter asks for nothing")
        expect(found("없는 제목").isEmpty, "search: nothing found is nothing")

        // One letter off is another song — two numbers in one songbook.
        expect(id("승리의 깃발") == "c0004", "the shorter of two near titles")
        expect(id("승리의 깃발을") == "c0005", "the longer of two near titles")
        expect(id("승리의 깃발들") == nil, "one letter off joins nothing")
        expect(id("승리의 깃") == nil, "a title cut short joins nothing")
        // A title two songs share: the one it is the title of, else neither.
        expect(id("같은 이름") == "c0006", "a title is its own song's before another's second title")
        expect(id("둘이 함께") == nil, "a second title two songs share joins neither")
        // English: two songs translated from one original share it — neither
        // is joined by it; one word joins nothing at all.
        expect(id("Morning Star Song") == nil, "an English title two songs share")
        expect(id("Morning") == nil, "a one-word English title")
        expect(id("") == nil && id("가") == nil, "nothing, or one letter")

        // The hymnal: a number names a hymn its words cannot.
        expect(id("끝맺는 노래") == nil, "a title the hymnal gives two hymns joins neither")
        expect(id("찬송가 644장 끝맺는 노래") == "c0011" && how("찬송가 644장 끝맺는 노래") == .number, "the number decides")
        expect(id("새찬송가 645장") == "c0012", "새찬송가 and a number")
        expect(id("8장 높은 곳의 노래") == "c0013", "a number before the title")
        expect(id("통일 558장") == "c0012" && id("통일찬송가 9장") == "c0013", "the older hymnal's numbers")
        expect(id("찬송가 300장") == nil && id("찬송가 999장") == nil, "a number no hymn has")
        expect(id("새벽 별 노래 (찬송가 8장)") == "c0001", "the words before the number")
        let hymn = catalog.song("c0013")!
        expect(catalog.bookLabels(hymn) == ["찬송가 8장", "옛 9장"], "hymnal places by 장: \(catalog.bookLabels(hymn))")
        expect(catalog.inHymnal(hymn) && !catalog.inHymnal(first0), "in the hymnal or not")
        expect(catalog.lentKey(hymn) == "Eb", "the hymnal's key is lent")
        expect(catalog.song("c0099")?.id == "c0013", "an id a song had before a merge still finds it")
        expect(catalog.song("c0098") == nil, "an unknown id finds nothing")
        expect(hymn.credit?.music == "《옛 노래책》(1800) 수록 선율" && hymn.credit?.words == "가나다",
               "credit lines as printed")
        let amen = catalog.song("c0011")!
        expect(catalog.refs(amen).map(\.url.absoluteString) == ["https://example.com/hymn/644"]
               && catalog.refs(amen).first?.name == "찬송가", "the hymn's page")
        expect(amen.time == "4/4" && amen.themes == ["송영"], "time and topics decode")

        // A publisher's translation: one CCLI number, one original.
        expect(id("Song Of Light") == "c0014", "its English original")
        // What it is, to someone who has only its Korean title: the
        // original and the singer it is known by — not its first writer.
        expect(catalog.originalLabel(catalog.song("c0014")!) == "Song Of Light · Jane Doe"
               && catalog.knownFor(catalog.song("c0014")!) == "Jane Doe",
               "a translation says its original and whose: \(catalog.originalLabel(catalog.song("c0014")!) ?? "nil")")
        expect(catalog.originalLabel(catalog.song("c0015")!) == "Light Song (Live)"
               && catalog.originalLabel(catalog.song("c0006")!) == nil && catalog.knownFor(catalog.song("c0001")!) == "홍길동",
               "the original alone where nobody is named; nothing for a song with neither; a writer where no singer is known")
        let light = catalog.related(to: catalog.song("c0014")!)
        expect(light.map(\.song.id) == ["c0015"] && light.first?.link == .original
               && light.first?.reason == "Light Song (Live)", "two translations of one CCLI number: \(light.map(\.song.id))")
        expect(catalog.refs(catalog.song("c0014")!).first?.store == true && catalog.refs(amen).first?.store == false,
               "a publisher's page is a store's")
        expect(catalog.refs(catalog.song("c0014")!).first?.url.absoluteString == "https://example.com/song/42",
               "the publisher's page")

        // Keys, books, charts.
        let first = first0, second = catalog.song("c0002")!
        expect(catalog.lentKey(first) == "A", "the key a chart marks as its own comes first")
        expect(catalog.lentKey(second) == "E", "else the key most charts are in")
        expect(catalog.lentKey(catalog.song("c0006")!) == nil, "no key, none lent")
        expect(catalog.bookLabels(first) == ["노래책1 12"], "a songbook by its short name and number")
        expect(catalog.chartCounts(first) == (1, 1), "one post and one book")
        expect(catalog.page(first.charts[0])?.absoluteString == "https://example.com/7", "a post's page")
        expect(catalog.page(first.charts[1]) == nil, "a book has no page")

        // Scripture as songbooks print it.
        let two = SongCatalog.passages("요일 1:5, 시 123:1")
        expect(two.map(\.koreanBook) == ["요한일서", "시편"] && two.map(\.chapter) == [1, 123],
               "two references, one in a short form the feed's reader does not take: \(two.map(\.display))")
        expect(SongCatalog.passages("요 10:11,14").map(\.display) == ["요한복음 10:11"], "a verse after a comma adds nothing")
        expect(SongCatalog.passages("시편 100편").map(\.chapter) == [100], "a psalm by number")
        expect(SongCatalog.passages("습 3:14-20").first?.verses == "14-20", "a minor prophet, verses kept")
        expect(SongCatalog.passages("Intro").isEmpty && SongCatalog.passages("").isEmpty, "not a reference")
        expect(catalog.passages(catalog.song("c0008")!).count == 3, "every line of a song's scripture")
        expect(catalog.songs(onChapter: "Psalm", 19).map(\.id) == ["c0001", "c0002"], "songs over one psalm")

        // The 「말씀」 lens: songs by passage, in the Bible's order.
        let lens = SongScripture(catalog: catalog)
        expect(lens.items.map(\.id) == ["c0002", "c0001", "c0008"],
               "by first passage — a whole psalm before its verses, then the next psalm: \(lens.items.map(\.id))")
        expect(lens.items.last?.passages.map(\.display) == ["시편 123:1", "요한복음 10:11", "요한일서 1:5"],
               "a song's passages in the Bible's order: \(lens.items.last?.passages.map(\.display) ?? [])")
        expect(lens.books.map(\.code) == ["PSA", "JHN", "1JN"] && lens.books.map(\.songs) == [3, 1, 1],
               "books in order, each song once a book: \(lens.books.map { "\($0.code) \($0.songs)" })")
        expect(lens.chapters(of: "PSA").map(\.number) == [19, 123] && lens.chapters(of: "PSA").map(\.songs) == [2, 1],
               "a book's chapters, with their songs")
        expect(lens.songs(book: "PSA", chapter: 19).map(\.item.id) == ["c0002", "c0001"], "one psalm's songs")
        let john = lens.songs(book: "JHN", chapter: nil)
        expect(john.map(\.item.id) == ["c0008"] && john.first?.passage.display == "요한복음 10:11",
               "a song under the book asked for, not its first passage")
        expect(lens.songs(book: "REV", chapter: nil).isEmpty, "a book no song sings: nothing")
        expect(lens.songs(book: nil, chapter: nil).count == 3, "no book: all of them")
        let misprint = ScriptureReference.passage(code: "1CO", chapter: 28, verses: "20")!
        expect(!SongScripture.exists(misprint), "a chapter past the book's last is not a passage")
        expect(SongScripture.exists(ScriptureReference.passage(code: "PSA", chapter: 150, verses: nil)!)
               && !SongScripture.exists(ScriptureReference.passage(code: "PSA", chapter: 151, verses: nil)!),
               "the last psalm is, the one after it is not")
        expect(lens.items.map { SongScripture.short($0.passages[0]) } == ["시 19편", "시 19:1", "시 123:1"],
               "short names: \(lens.items.map { SongScripture.short($0.passages[0]) })")
        expect(SongScripture.short(SongCatalog.passages("요일 1:5")[0]) == "요일 1:5", "a two-letter short name")

        // Passages with how they are known (`bible`), over the printed lines.
        let withBible = try! SongCatalog(data: Data(bibleFixture.utf8))
        let built = withBible.song("c0101")!
        expect(withBible.passages(built).map(\.display) == ["시편 19:1", "이사야 60:1-3", "요한계시록 4장"],
               "the bible entries, not the printed lines, and no guess: \(withBible.passages(built).map(\.display))")
        expect(withBible.passageLines(built) == ["시편 19:1", "이사야 60:1-3 · 가사", "요한계시록 4장 · 원곡", "에베소서 2:21-22 · 모티브 · 추정"],
               "each with how it is known: \(withBible.passageLines(built))")
        expect(withBible.passageLines(withBible.song("c0102")!) == ["시편 23:1 · 가사 · 추정"], "a quote not found in the words is a judgement")
        expect(withBible.songs(onChapter: "Ephesians", 2).isEmpty, "a guess files no song under its passage")
        expect(withBible.songs(onChapter: "Isaiah", 60).map(\.id) == ["c0101"], "a judged passage finds its song")
        let judgedLens = SongScripture(catalog: withBible)
        expect(judgedLens.items.map(\.id) == ["c0101", "c0102", "c0103"]
               && judgedLens.books.map(\.code) == ["PSA", "ISA", "JHN", "REV"],
               "the lens has songs with only judged passages: \(judgedLens.items.map(\.id)) \(judgedLens.books.map(\.code))")
        expect(withBible.passageLines(withBible.song("c0103")!) == ["요한복음 3:16"], "an older catalog's printed line still reads")

        // What goes with what: each song once, under its strongest link.
        let related = catalog.related(to: first)
        expect(related.map(\.song.id) == ["c0002", "c0003"], "medley, then another translation: \(related.map(\.song.id))")
        expect(related.first?.link == .medley, "a medley is the strongest link")
        expect(related.last?.link == .original && related.last?.reason == "Morning Star Song", "the original shared")
        let back = catalog.related(to: second)
        expect(back.first?.song.id == "c0001" && back.first?.link == .medley, "a medley both ways")
        let last = catalog.song("c0009")!
        let onAlbum = catalog.related(to: last)
        expect(onAlbum.map(\.song.id) == ["c0010"] && onAlbum.first?.link == .album && onAlbum.first?.reason == "첫 앨범",
               "one album's songs go together; 「작자미상」 connects no one: \(onAlbum.map(\.song.id))")
        expect(catalog.video(last) == "vid2", "the newest album's track to play — before a newer upload of it")
        let mrAlbum = #"{"version":1,"made":"2026-01-01","sources":[],"songs":["#
            + #"{"id":"c1","title":"가나다","charts":[],"videos":["sung","mr"],"#
            + #""albums":[{"ch":"v1","list":"P","title":"MR 모음","year":2025,"video":"mr","backing":true}]},"#
            + #"{"id":"c2","title":"라마바","charts":[],"albums":[{"ch":"v1","list":"P","title":"MR 모음","year":2025,"video":"mr2","backing":true}]}]}"#
        let withMR = try? SongCatalog(data: Data(mrAlbum.utf8))
        expect(withMR.flatMap { $0.song("c1").flatMap($0.video) } == "sung" && withMR.flatMap { $0.song("c2").flatMap($0.video) } == "mr2",
               "an album of MR is passed over for a sung upload, and plays where there is nothing else")
        // What a song was read to be about, and how that came to be said
        // (Tools/judge-song-themes.py): beside `themes`, never in it.
        let readFixture = #"{"version":1,"made":"2026-01-01","sources":[],"songs":["#
            + #"{"id":"c1","title":"가나다","charts":[],"themes":["인도와 보호"],"#
            + #""read":{"themes":["신뢰","위로"],"how":"lyrics","video":"vid1","note":"주만 바라봄","at":"2026-11-30","by":"m"}},"#
            + #"{"id":"c2","title":"라마바","charts":[],"read":{"themes":["헌신"],"how":"known","medium":true}},"#
            + #"{"id":"c4","title":"차카타","charts":[],"read":{"themes":["은혜"],"how":"lyrics","chart":"h-e1-img01"}},"#
            + #"{"id":"c3","title":"사아자","charts":[]}]}"#
        let withRead = try? SongCatalog(data: Data(readFixture.utf8))
        let readOne = withRead?.song("c1")?.read
        expect(readOne?.themes == ["신뢰", "위로"] && readOne?.how == "lyrics" && readOne?.video == "vid1"
               && readOne?.at == "2026-11-30" && withRead?.song("c1")?.themes == ["인도와 보호"],
               "a reading with how it came — from which video's lyrics, when — beside what the hymnal files the song under")
        expect(withRead?.song("c2")?.read?.how == "known" && withRead?.song("c2")?.read?.medium == true
               && withRead?.song("c2")?.read?.video == nil && withRead?.song("c3")?.read == nil,
               "a reading from knowing the song has no video; a song never read has none")
        expect(withRead?.song("c4")?.read?.chart == "h-e1-img01" && withRead?.song("c4")?.read?.video == nil
               && readOne?.chart == nil,
               "lyrics read off a chart page say which page, and are not a video's")
        // Every upload of the channels, attached where the catalog was
        // built (build-song-catalog.py attach_videos): newest first.
        expect(last.videos == ["up9", "vid2"] && catalog.song("c0003")?.videos == ["up3b", "up3a"] && first.videos == nil,
               "a song's own videos, as written; none for a song with none")
        expect(catalog.video(catalog.song("c0003")!) == "up3b", "with no album, the newest upload of it to play")
        expect(catalog.video(catalog.song("c0010")!) == "vid3" && catalog.video(first) == nil,
               "with no uploads read, what a team's list had; nothing where there is nothing")
        // The videos themselves are the file's last key, which VideoIndex
        // reads: a catalog with them is still a catalog.
        let withVideos = #"{"version":1,"made":"2026-01-01","sources":[],"songs":[{"id":"c1","title":"가나다","charts":[],"videos":["a"]}],"#
            + #""videos":{"version":1,"made":"2026-01-02","channels":[["UC1","하나"]],"videos":[["a","가나다",0,"2026-01-01",200]],"#
            + #""songs":[["가나다","가나다",0,"",[],[0],"c1"]]}}"#
        expect((try? SongCatalog(data: Data(withVideos.utf8)))?.songs.first?.videos == ["a"], "a catalog with its videos in it is read")
        expect(catalog.teams(last) == ["가상 찬양팀"], "the team that sang it")
        expect(catalog.albumLabels(last) == ["가상 찬양팀 · 첫 앨범 (2024)", "가상 찬양팀 · 둘째 앨범 (2025)"], "album labels")
        expect(catalog.song("c0010")!.charts.isEmpty && catalog.lentKey(catalog.song("c0010")!) == nil,
               "a song only a channel sang: no chart, no key")

        if failures == 0 {
            print("ok — song catalog: matching, keys, scripture and links")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }

    /// How many of a list of titles the catalog has, and how. Titles are
    /// printed only with --list: they are a team's, not this repository's.
    static func report(catalogPath: String, titlesPath: String, list: Bool) {
        guard let data = FileManager.default.contents(atPath: catalogPath),
              let catalog = try? SongCatalog(data: data),
              let text = try? String(contentsOfFile: titlesPath, encoding: .utf8) else {
            print("cannot read \(catalogPath) or \(titlesPath)")
            exit(2)
        }
        let titles = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var hows: [String: Int] = [:]
        var songs = Set<String>()
        var withKey = 0, withBook = 0, withEnglish = 0, withScripture = 0, withLinks = 0
        for title in titles {
            guard let found = catalog.match(title) else {
                hows["none", default: 0] += 1
                if list { print("  -  \(title)") }
                continue
            }
            hows[found.how.rawValue, default: 0] += 1
            songs.insert(found.song.id)
            if catalog.lentKey(found.song) != nil { withKey += 1 }
            if found.song.books?.isEmpty == false { withBook += 1 }
            if found.song.english?.isEmpty == false { withEnglish += 1 }
            if !catalog.passages(found.song).isEmpty { withScripture += 1 }
            if !catalog.related(to: found.song).isEmpty { withLinks += 1 }
            if list { print("  \(found.how.rawValue.prefix(1))  \(title)  →  \(found.song.title)") }
        }
        let matched = titles.count - (hows["none"] ?? 0)
        print("catalog \(catalog.songs.count) songs; titles \(titles.count); matched \(matched) (\(songs.count) songs)")
        print("by: \(hows.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        print("of the matched: key \(withKey), songbook \(withBook), English \(withEnglish), scripture \(withScripture), linked \(withLinks)")
    }
}
