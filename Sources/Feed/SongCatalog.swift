//
//  SongCatalog.swift
//  SolaPraise
//
//  The songs gathered to teach the chord reader — chart lists and
//  songbooks — the albums of the worship channels the team follows, the
//  hymnal, and a chart publisher's set of translated songs, as one
//  catalog: each song once, with its other titles, its English title, who
//  wrote and who translated it, the keys its charts are in, where a
//  songbook or the hymnal numbers it, the scripture printed over it, the
//  themes it is filed under, its CCLI number, and which teams sang it on
//  which album.
//
//  WHY: a team's 순서 knows a few hundred songs by the name the leader
//  typed. The same song turns up as a video under its second title, or
//  its English one, and nothing joined them. The pages collected for the
//  chord reader already named some 1,100 songs in every spelling, with a
//  원키 and a composer; read as one, they say "this is also called …",
//  "these two share a composer", "these were sung as one medley".
//
//  THE DATA IS NOT IN THE REPOSITORY. The repository is public, and song
//  titles, songbook and blog names and score content may not be in it. So
//  the catalog is Resources/song-catalog.json — gitignored, made on the
//  developer's Mac by Tools/build-song-catalog.sh from pages kept outside
//  the repository, and bundled into the app when it is there (decided with
//  the user, 2026-11-19: in the build, not fetched from Drive, so it works
//  signed out and offline, on iPhone and iPad alike). A build without the
//  file has no catalog, and everything that asks gets nothing.
//
//  Foundation only: Tools/check-song-catalog.swift runs it.
//

import Foundation

struct SongCatalog {

    // MARK: - The file

    struct Source: Decodable, Equatable {
        let id: String
        /// 「blog」, 「book」, 「channel」 — a worship team's YouTube
        /// channel —, 「hymnal」 — numbered by 장; 「hymnal-old」 the one
        /// it replaced, whose numbers older charts still give — or
        /// 「publisher」, a chart publisher whose set gave facts only: no
        /// chart of it is here.
        let kind: String
        let name: String
        /// A songbook's short name, for 「노래책1 12」.
        let short: String?
        /// A blog post's address, with 「{post}」 for its number; a
        /// hymnal's or a publisher's page of one song, the same way.
        let postURL: String?
        /// About when a songbook's songs were sung — 1990 for one of the
        /// 80–90s 복음성가, 1900 for the hymnal — the 카탈로그 lens's 시대
        /// (CatalogSpace). Set in the sources config, not guessed here.
        let year: Int?
        /// What the source is, said plainly — so the catalog's reach can
        /// be shown, not guessed at (user, 2026-11-23: 「사용자들이 이
        /// 카탈로그의 범위를 이해할 수 있으면 좋겠어」). Who put the book
        /// or album out, which edition, its numbers as printed
        /// (「1001–6112」), how many songs its own list has, and where
        /// that list was read — a publisher's page, a bookseller's, a
        /// shared list. None of these is required.
        let publisher: String?
        let edition: String?
        let numbers: String?
        let count: Int?
        let from: [String]?
        /// 「book」 sources: a songbook is a lens on songs sung in its day,
        /// and the way to their charts — not where a song came from. A
        /// 「discography」 source — a worship team's own albums — is.
        let note: String?

        var isBook: Bool { kind == "book" }
        var isDiscography: Bool { kind == "discography" || kind == "channel" }
        var isHymnal: Bool { kind.hasPrefix("hymnal") }
        var isOlderHymnal: Bool { kind == "hymnal-old" }
    }

    /// 「작사」 and 「작곡」 as a hymnal prints them.
    struct Credit: Decodable, Equatable {
        let words: String?
        let music: String?
    }

    /// A page outside about the song: a publisher's page of it, or the
    /// hymnal's page of the hymn (its score and accompaniment).
    struct Ref: Decodable, Equatable {
        let src: String
        let id: Int
    }

    struct BookPlace: Decodable, Equatable {
        let book: String
        /// The song's number in the book, where the book numbers it.
        let no: Int?
    }

    /// One chart of the song among the pages collected.
    struct Chart: Decodable, Equatable {
        let src: String
        let post: Int?
        let no: Int?
        /// The keys this chart is printed in.
        let keys: [String]?
        /// The key the chart marks as the song's own.
        let orig: String?
        /// Part of a medley's chart.
        let medley: Bool?
    }

    /// A song on a team's album — a playlist the channel keeps as one.
    struct AlbumPlace: Decodable, Equatable {
        let ch: String
        /// The playlist: what makes two songs one album's.
        let list: String
        let title: String
        let year: Int?
        let track: Int?
        let video: String
        /// The track's video is a backing track (MR, 연주): an album of
        /// them. Said by the build, where the videos' titles are.
        let backing: Bool?
    }

    /// A team that sang it: its newest video of the song.
    struct Sung: Decodable, Equatable {
        let ch: String
        let video: String
        let year: Int?
    }

    /// What the song's chords are like, in its own key: each degree's share
    /// (「I」「IV」「vi」…), flavours (「sus」「maj7」「slash」「borrowed」) and
    /// how many different chords — read from the chord drafts, so a guide.
    struct Harmony: Decodable, Equatable {
        let degrees: [String: Double]
        let flavours: [String]
        let distinct: Int
        /// 「easy」「medium」「rich」.
        let level: String
    }

    /// A passage a song is built on, and how that is known
    /// (build-song-catalog.py apply_bible; every one is a passage the
    /// bundled 개역한글 has).
    struct BibleLink: Decodable, Equatable {
        /// The book's code: 「PSA」.
        let b: String
        let c: Int
        /// 「1-6」「11,14」; nil for the whole chapter.
        let v: String?
        /// 「printed」 over the song, 「quote」 — its words take the verse's
        /// — or 「motif」, written around it.
        let how: String
        /// 「chart」 (a page printed it), 「index」 (an index of the
        /// originals), 「claude」 (Claude's judgement of the song).
        let from: String
        /// A quote of Claude's whose words the verse has.
        let sure: Bool?
        /// Claude was fairly sure, not sure.
        let medium: Bool?

        var passage: ScriptureReference.Passage? {
            ScriptureReference.passage(code: b, chapter: c, verses: v)
        }

        /// A judgement Claude was only fairly sure of, its words not found
        /// in the verse: said on the song's page, marked 「추정」, but not
        /// enough to file the song under the passage or join it to others.
        var isGuess: Bool { from == "claude" && medium == true && sure != true }

        /// What the song page says beside the passage; nil for one printed
        /// over the song, said as it always was.
        var label: String? {
            switch (from, how) {
            case ("chart", _): return nil
            case ("index", _): return "원곡"
            case (_, "quote"): return sure == true ? "가사" : "가사 · 추정"
            default: return "모티브 · 추정"
            }
        }
    }

    /// A track of a worship team's album, or of a classic's release —
    /// where a song was recorded, which is where it comes from (a songbook
    /// only gathered it later). `kind` is 「album」, 「live」, 「single」,
    /// 「compilation」…; a compilation is never an origin.
    struct Release: Decodable, Equatable {
        let src: String
        let album: String
        let year: Int?
        let no: Int?
        let kind: String?
        let url: String?
    }

    /// Where the song first appeared, as far as the sources say: the
    /// earliest release that is not a compilation, or the hymnal's or a
    /// publisher's credit year.
    struct Origin: Decodable, Equatable {
        let year: Int?
        let artist: String?
        let album: String?
    }

    /// The themes a song was read to be about on the developer's Mac
    /// (Tools/judge-song-themes.py), of the app's own themes, with how the
    /// reading came about: nothing here is the hymnal's word or a
    /// leader's, and it says so.
    struct Read: Decodable, Equatable {
        let themes: [String]
        /// 「lyrics」: from the lyric lines under `video`. 「known」: no
        /// lyrics were given; the model knows the song.
        let how: String
        /// Fairly sure, not sure.
        let medium: Bool?
        /// The video whose description the lyrics were read from — or
        /// the chart page they are printed on.
        let video: String?
        let chart: String?
        /// What the song says, in a few words of the reader's own.
        let note: String?
        /// The day it was read, and by what.
        let at: String?
        let by: String?
    }

    struct Song: Decodable, Identifiable, Equatable {
        let id: String
        let title: String
        let releases: [Release]?
        let origin: Origin?
        let variants: [String]?
        let english: [String]?
        /// Composers and lyricists.
        let by: [String]?
        /// Whose recording a translated song is known by, as its
        /// publisher lists it: 「Awesome Is…」 is four writers' and one
        /// singer's. A recording, not surely the first.
        let knownBy: String?
        let translated: [String]?
        /// Teams whose arrangement a chart follows.
        let artists: [String]?
        /// A hymn's number; 0 for a hymn whose number no source gave.
        let hymn: Int?
        /// Every key a chart is in, the most charted first.
        let keys: [String]?
        let originalKey: String?
        let books: [BookPlace]?
        /// Printed lines, as catalogs before `bible` carried them.
        let scripture: [String]?
        let bible: [BibleLink]?
        let charts: [Chart]
        let harmony: Harmony?
        /// Songs a chart or a video joined to this one as a medley.
        let medley: [String]?
        let albums: [AlbumPlace]?
        let sung: [Sung]?
        /// Every video of it the app's worship channels have uploaded, by
        /// id: the sung ones newest first, then its backing tracks (MR,
        /// 연주) — what each is (whose, when) is in the
        /// catalog's videos (VideoIndex). Attached by the song's name,
        /// never a reason two songs are one (build-song-catalog.py
        /// attach_videos).
        let videos: [String]?
        /// Channels (by id) on which this title is another song's: two
        /// songs go by one title, and everything here joins a video to a
        /// song by its title alone. Judged one by one, where the catalog
        /// is built (build-song-catalog.py apply_apart) — nothing in a
        /// title tells a cover from a namesake. See `isAnother`.
        let apart: [String]?
        /// The CCLI song number: one original, whatever it is called here.
        let ccli: Int?
        /// What the hymnal or a publisher files it under: 「송영」「Easter」.
        let themes: [String]?
        /// What it was read to be about, and how that came to be said.
        let read: Read?
        /// The hymnal's time signature: 「4/4」.
        let time: String?
        /// The hymnal's credit lines as printed — a tune's source where no
        /// one is named, arrangers with the composer.
        let credit: Credit?
        let refs: [Ref]?
        /// The team's 곡 정보 folded in (SongInfoTab): its 빠르기 and tags.
        let tempo: String?
        let tags: [String]?

        /// Every name the song goes by, its title first.
        var names: [String] { [title] + (variants ?? []) + (english ?? []) }
    }

    private struct File: Decodable {
        let version: Int
        let made: String
        let sources: [Source]
        let songs: [Song]
        /// An id a song had before it merged into another → that song's.
        /// Ids are kept outside the catalog (the team's 곡정보 rows, a
        /// chart's PDF stamp), so an old one still finds its song.
        let aliases: [String: String]?
    }

    // MARK: - Reading it

    let made: String
    let sources: [String: Source]
    let songs: [Song]
    private let aliases: [String: String]
    private let index: [String: Int]
    /// Normalised title or second title → songs.
    private let byTitle: [String: [Int]]
    /// Normalised English title of two words or more → songs. One word —
    /// 「Morning」「Light」 — names too many songs to join any by.
    private let byEnglish: [String: [Int]]
    /// Each song's names, normalised, its title first — for search.
    private let searchKeys: [[String]]
    /// Who the catalog names, normalised: its sources — the teams — and
    /// everyone credited with a song. A title that is one of these is a
    /// person's name on a video, not a song (knows).
    private let people: Set<String>
    /// A channel's id → the titles, normalised, that on that channel are
    /// another song than the catalog's (Song.apart). A handful.
    private let apart: [String: Set<String>]

    init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        made = file.made
        songs = file.songs
        sources = Dictionary(file.sources.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        aliases = file.aliases ?? [:]
        index = Dictionary(file.songs.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var titles: [String: [Int]] = [:]
        var english: [String: [Int]] = [:]
        for (i, song) in file.songs.enumerated() {
            for name in [song.title] + (song.variants ?? []) {
                let key = Self.key(name)
                guard key.count >= 2, titles[key]?.contains(i) != true else { continue }
                titles[key, default: []].append(i)
            }
            for name in song.english ?? [] where name.split(separator: " ").count >= 2 {
                let key = Self.key(name)
                guard key.count >= 6, english[key]?.contains(i) != true else { continue }
                english[key, default: []].append(i)
            }
        }
        byTitle = titles
        byEnglish = english
        searchKeys = file.songs.map { $0.names.map(Self.key) }
        var named = Set(file.sources.flatMap { [$0.name, $0.short].compactMap { $0 } }.map(Self.key))
        for song in file.songs {
            for person in (song.by ?? []) + (song.translated ?? []) { named.insert(Self.key(person)) }
        }
        people = named
        var others: [String: Set<String>] = [:]
        for song in file.songs {
            for channel in song.apart ?? [] {
                for name in [song.title] + (song.variants ?? []) { others[channel, default: []].insert(Self.key(name)) }
            }
        }
        apart = others
    }

    /// Whether a title, on this channel, is another song than the one
    /// the catalog has by it: its videos there are not this song's.
    ///
    /// A team's own song had four videos of a namesake — another writer's
    /// song of the same one word, on that writer's channel — among its
    /// versions: played from its page and in the team's 이어 듣기 (user,
    /// 2026-11-30). The catalog knows one song by the title, so the other
    /// is not read as a song at all there; its videos stay videos.
    ///
    /// Asked of every title of every video (SongIndex.build): the channel
    /// first, so that for all but a few channels nothing is read.
    func isAnother(title: String, channel: String?) -> Bool {
        guard let channel, let titles = apart[channel] else { return false }
        return titles.contains(Self.key(title))
    }

    static let resource = "song-catalog"

    /// The catalog built into this app, or nil in a build made without it.
    static let bundled: SongCatalog? = {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? SongCatalog(data: data)
    }()

    /// A song by its id — or by an id it had before it merged into another
    /// (Tools/build-song-catalog.py keeps ids stable across builds).
    func song(_ id: String) -> Song? {
        (index[id] ?? aliases[id].flatMap { index[$0] }).map { songs[$0] }
    }

    /// What two spellings of one title have in common — as the song index
    /// reads them (SongIndex.identity): no spacing, no punctuation.
    static func key(_ text: String) -> String {
        SongSearchSuggestions.normalised(text)
    }

    // MARK: - Searching by a title

    /// Songs whose title, second title or English title has what was typed
    /// — so a song no feed has uploaded is still found from the 찬양 search
    /// (audit 2026-11-20: thousands of songs were reachable by no search).
    /// Best first: the whole title, then a title's start, then anywhere in
    /// one — its own title before its other names — and among equals the
    /// more sung and charted. Unlike `match`, near titles are welcome: it
    /// is a person choosing.
    func search(_ text: String, limit: Int = 40) -> [Song] {
        let wanted = Self.key(text)
        guard wanted.count >= 2 else { return [] }
        var found: [(rank: Int, weight: Int, at: Int)] = []
        for (at, keys) in searchKeys.enumerated() {
            var rank = Int.max
            for (n, key) in keys.enumerated() {
                let base = n == 0 ? 0 : 3
                if key == wanted { rank = min(rank, base) }
                else if key.hasPrefix(wanted) { rank = min(rank, base + 1) }
                else if key.contains(wanted) { rank = min(rank, base + 2) }
            }
            guard rank != .max else { continue }
            let song = songs[at]
            found.append((rank, (song.sung?.count ?? 0) + song.charts.count + (song.books?.count ?? 0), at))
        }
        return found.sorted { a, b in
            a.rank != b.rank ? a.rank < b.rank : a.weight != b.weight ? a.weight > b.weight : a.at < b.at
        }.prefix(limit).map { songs[$0.at] }
    }

    // MARK: - Matching a title

    enum How: String {
        /// The catalog's own title.
        case title
        /// A second title — 「별빛 아래 서서」 for 「새벽 별 노래」.
        case variant
        /// Its English title.
        case english
        /// A piece of the title: what is in or outside its parentheses, or
        /// its Korean half beside an English one.
        case part
        /// The hymn number it gives — 「찬송가 8장」, 「통일 9장」 — when
        /// its words name no one song: two hymns can share a title.
        case number
    }

    struct Match: Equatable {
        let song: Song
        let how: How
    }

    /// The song a title names, if the catalog has it — one song only: a
    /// title two songs share joins neither.
    ///
    /// Exact once spacing and punctuation are gone; never one letter off.
    /// 「승리의 깃발」 and 「승리의 깃발을」 are two songs in one
    /// songbook, and a near title matched is a wrong 원키 lent.
    func match(_ title: String) -> Match? {
        // In a pool of its own: the pieces and the hymn number are read by
        // regular expressions, whose matches and strings are autoreleased
        // — and this is asked for every song of an index, in one loop, on
        // a task that lets nothing go until it ends (CLAUDE.md, Memory).
        // The patterns themselves are compiled once and kept
        // (NSRegularExpression.cached).
        autoreleasepool { matchRead(title) }
    }

    private func matchRead(_ title: String) -> Match? {
        let whole = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !whole.isEmpty else { return nil }
        if let found = lookUp(whole, how: nil) { return found }
        for piece in Self.pieces(of: whole) {
            if let found = lookUp(piece, how: .part) { return found }
        }
        if let (number, unified) = Self.hymnNumber(in: whole) {
            // The hymnal's own number first: a chart's number may be another
            // edition's.
            let printed = songs.filter { song in
                (song.books ?? []).contains { place in
                    place.no == number && sources[place.book].map { unified ? $0.isOlderHymnal : $0.isHymnal && !$0.isOlderHymnal } == true
                }
            }
            let hits = printed.isEmpty && !unified ? songs.filter { $0.hymn == number } : printed
            if hits.count == 1 { return Match(song: hits[0], how: .number) }
        }
        return nil
    }

    /// 「찬송가 8장」「새찬송가 8장」「8장 가나다」 — a 새찬송가
    /// number; 「통일 9장」「통일찬송가 9장」 — the older hymnal's.
    static func hymnNumber(in title: String) -> (Int, unified: Bool)? {
        let patterns: [(String, Bool)] = [
            (#"통일\s*(?:찬송가)?\s*(\d{1,3})\s*장?"#, true),
            (#"찬송가?\s*(\d{1,3})\s*장?"#, false),
            (#"^\s*(\d{1,3})\s*장(?!\p{L})"#, false)
        ]
        for (pattern, unified) in patterns {
            guard let regex = NSRegularExpression.cached(pattern) else { continue }
            let ns = title as NSString
            if let found = regex.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)),
               let number = Int(ns.substring(with: found.range(at: 1))), (1...700).contains(number) {
                return (number, unified)
            }
        }
        return nil
    }

    /// Whether a Short's title names one of the catalog's songs — the
    /// 「known」 of SongIndex.build's clip rule, where a clip stands for
    /// a song only when the song is known, because a clip's title is as
    /// often a caption.
    ///
    /// Any match, where the caption has Korean in it. In Latin letters
    /// alone, only the catalog's own title for the song: not a second
    /// title and not the English name of a song sung in Korean. A minute's
    /// notice of a meeting under a slogan in English was read as the song
    /// that goes by those words in English, and stood as its one video —
    /// first in a team's 이어 듣기, and all the song's page had to play
    /// (user, 2026-11-30).
    func knowsClip(_ title: String) -> Bool {
        guard let found = match(title) else { return false }
        if title.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) { return true }
        return found.how == .title
    }

    /// Whether a title is one of the catalog's songs by its own words —
    /// its title, a second title or its English one, whole. Not a piece of
    /// it and not a hymn number: for telling the song from the rest of a
    /// video's title (SongSearchSuggestions.isKnownSong), where a piece
    /// that happens to be a song's name is the mistake to avoid.
    ///
    /// And not a name the catalog knows as a person's or a team's: a few
    /// came in as songs from album listings (「김도현」, 「제이어스」), and
    /// on a video's title a name is who sings.
    func knows(_ title: String) -> Bool {
        let whole = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !people.contains(Self.key(whole)) else { return false }
        return lookUp(whole, how: nil) != nil
    }

    private func lookUp(_ text: String, how forced: How?) -> Match? {
        let key = Self.key(text)
        guard key.count >= 2 else { return nil }
        if let hits = byTitle[key] {
            // Of two songs a title names, the one it is the title of.
            let own = hits.filter { Self.key(songs[$0].title) == key }
            let pick = hits.count == 1 ? hits.first : own.count == 1 ? own.first : nil
            if let pick {
                let how: How = forced ?? (Self.key(songs[pick].title) == key ? .title : .variant)
                return Match(song: songs[pick], how: how)
            }
            return nil
        }
        if let hits = byEnglish[key], hits.count == 1 {
            return Match(song: songs[hits[0]], how: forced == .part ? .part : .english)
        }
        return nil
    }

    /// 「모르는 제목 (별빛 아래 서서)」: the title outside its
    /// parentheses, then each parenthesis; 「푸른 들판 지나 Green
    /// Fields」: the Korean half, then the English.
    static func pieces(of title: String) -> [String] {
        var out: [String] = []
        func add(_ piece: String) {
            let trimmed = piece.trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
            guard !trimmed.isEmpty, trimmed != title, !out.contains(trimmed) else { return }
            out.append(trimmed)
        }
        let bracket = #"[\(\[【「『][^\)\]】」』]*[\)\]】」』]"#
        let outside = title.replacingPattern(bracket, with: " ")
        add(outside)
        if let regex = NSRegularExpression.cached(bracket) {
            let ns = title as NSString
            for found in regex.matches(in: title, range: NSRange(location: 0, length: ns.length)) {
                add(String(ns.substring(with: found.range).dropFirst().dropLast()))
            }
        }
        for text in [outside, title] {
            let (korean, english) = scripts(text)
            if let korean { add(korean) }
            if let english { add(english) }
        }
        return out
    }

    /// The Hangul run and the Latin run of a title that has both, each of
    /// a few letters at least.
    private static func scripts(_ text: String) -> (korean: String?, english: String?) {
        let hangul = text.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count
        let latin = text.unicodeScalars.filter { $0.isASCII && CharacterSet.letters.contains($0) }.count
        guard hangul >= 2, latin >= 3 else { return (nil, nil) }
        let korean = text.replacingPattern(#"[A-Za-z][A-Za-z'’ ]*"#, with: " ")
        let english = text.replacingPattern(#"[\p{Hangul}]+"#, with: " ")
        return (korean.trimmingCharacters(in: .whitespaces), english.trimmingCharacters(in: .whitespaces))
    }

    // MARK: - What it knows of a song

    /// The key to lend a song that has none: the one a chart marks as its
    /// own, else the one most charts are in. A songbook's single key is
    /// its arranger's choice, so a lone songbook key is lent too, but only
    /// after anything the team or the leader says.
    func lentKey(_ song: Song) -> String? {
        song.originalKey ?? song.keys?.first
    }

    /// 「노래책1 12」「노래책2」「찬송가 8장」 — where the song is printed.
    func bookLabels(_ song: Song) -> [String] {
        let labels: [(name: String, no: Int?)] = (song.books ?? []).compactMap { place in
            guard let source = sources[place.book] else { return nil }
            let name = source.short ?? source.name
            let unit = source.isHymnal ? "장" : ""
            if let no = place.no { return ("\(name) \(no)\(unit)", no) }
            return (name, nil)
        }
        // 「노래책」 and 「노래책 1001」 — the book's charts and its
        // index — are one book: the number says it.
        let numbered = labels.filter { $0.no != nil }.map(\.name)
        var out: [String] = []
        for label in labels where !out.contains(label.name) {
            if label.no == nil, numbered.contains(where: { $0.hasPrefix(label.name + " ") }) { continue }
            out.append(label.name)
        }
        return out
    }

    /// How many songbooks and hymnals print it — one book's charts and its
    /// index counted once (they share a short name). A song in many is one
    /// many congregations sang.
    func bookCount(_ song: Song) -> Int {
        Set((song.books ?? []).compactMap { place in
            sources[place.book].flatMap { $0.isOlderHymnal ? nil : ($0.short ?? $0.name) }
        }).count
    }

    /// Its number in the 새찬송가, if the hymnal prints it.
    func hymnalNumber(_ song: Song) -> Int? {
        (song.books ?? []).first { sources[$0.book].map { $0.isHymnal && !$0.isOlderHymnal } == true }?.no
    }

    /// Its number in the 통일찬송가, if that one printed it.
    func unifiedNumber(_ song: Song) -> Int? {
        (song.books ?? []).first { sources[$0.book]?.isOlderHymnal == true }?.no
    }

    struct Hymn: Identifiable {
        let number: Int
        let song: Song
        var id: Int { number }
    }

    /// The 새찬송가, by number.
    var hymnal: [Hymn] {
        songs.compactMap { song in hymnalNumber(song).map { Hymn(number: $0, song: song) } }
            .sorted { $0.number < $1.number }
    }

    /// The hymnal's topics in its own order — each where its first hymn
    /// stands — with how many hymns each has.
    var hymnalTopics: [(name: String, count: Int)] {
        var first: [String: Int] = [:], count: [String: Int] = [:]
        for hymn in hymnal {
            for theme in hymn.song.themes ?? [] {
                first[theme] = min(first[theme] ?? .max, hymn.number)
                count[theme, default: 0] += 1
            }
        }
        return first.keys.sorted { first[$0]! < first[$1]! }.map { ($0, count[$0]!) }
    }

    /// Whether the hymnal itself numbers it — so 「찬송가 N장」 is not said twice.
    func inHymnal(_ song: Song) -> Bool {
        (song.books ?? []).contains { sources[$0.book]?.isHymnal == true }
    }

    /// The outside pages about the song, each with its source's name.
    func refs(_ song: Song) -> [(name: String, url: URL, store: Bool)] {
        (song.refs ?? []).compactMap { ref in
            guard let source = sources[ref.src], let pattern = source.postURL,
                  let url = URL(string: pattern.replacingOccurrences(of: "{post}", with: String(ref.id))) else { return nil }
            return (source.short ?? source.name, url, source.kind == "publisher")
        }
    }

    /// How many collected charts there are of it, by kind of source.
    func chartCounts(_ song: Song) -> (posts: Int, books: Int) {
        var posts = Set<String>(), books = Set<String>()
        for chart in song.charts {
            if sources[chart.src]?.isBook == true { books.insert(chart.src) }
            else { posts.insert("\(chart.src)/\(chart.post ?? 0)") }
        }
        return (posts.count, books.count)
    }

    /// The teams that sang it, newest first, by their channels' names.
    /// 「2004 · 가나워십 — 첫 앨범」: the song's first release, as the
    /// sources say.
    func originLine(_ song: Song) -> String? {
        guard let origin = song.origin else { return nil }
        let first = (song.releases ?? []).first { $0.kind != "compilation" && $0.year == origin.year }
        let artist = origin.artist ?? first.flatMap { sources[$0.src]?.kind == "canon" ? nil : sources[$0.src]?.name }
        let what = [artist, origin.album].compactMap { $0 }.joined(separator: " — ")
        return [origin.year.map(String.init), what.isEmpty ? nil : what].compactMap { $0 }.joined(separator: " · ")
    }

    /// 「가나워십 — 첫 앨범 (2004)」 for each team album the song is on,
    /// newest first, compilations last.
    func releaseLabels(_ song: Song) -> [String] {
        (song.releases ?? [])
            .filter { sources[$0.src]?.kind != "canon" }
            .sorted { a, b in
                (a.kind == "compilation") != (b.kind == "compilation") ? b.kind == "compilation" : (a.year ?? 0) > (b.year ?? 0)
            }
            .map { r in
                let team = sources[r.src]?.name
                return [team, r.album].compactMap { $0 }.joined(separator: " — ") + (r.year.map { " (\($0))" } ?? "")
            }
    }

    /// 「Morning Star Song · Jane Doe」: the original a translated song
    /// is, and whose it is known as — what tells a title met for the
    /// first time from the others like it (user, 2026-11-29: a flow of
    /// songs nobody here had sung, each a title and nothing else).
    func originalLabel(_ song: Song) -> String? {
        let english = song.english?.first { Self.key($0) != Self.key(song.title) }
        let line = [english, knownFor(song)].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// One name to know a song by: the singer it is known by, the artist
    /// of its first album, else its first writer.
    func knownFor(_ song: Song) -> String? {
        song.knownBy ?? song.origin?.artist ?? song.by?.first
    }

    func teams(_ song: Song) -> [String] {
        (song.sung ?? []).sorted { ($0.year ?? 0) > ($1.year ?? 0) }.compactMap { sources[$0.ch]?.name }
    }

    /// A video of the song to play: its newest album track, else the newest
    /// a team posted — of every upload read, where they were (`videos`,
    /// by the day); else of the one a team the catalog kept (`sung`, by
    /// the year: the first it met that year, not the newest).
    ///
    /// A sung one: an album of MR is passed over for an upload of the
    /// song (`videos` has the sung ones first), and stands only where
    /// there is nothing else (user, 2026-11-29).
    func video(_ song: Song) -> String? {
        let albums = song.albums ?? []
        return albums.filter { $0.backing != true }.max { ($0.year ?? 0) < ($1.year ?? 0) }?.video
            ?? song.videos?.first
            ?? albums.max { ($0.year ?? 0) < ($1.year ?? 0) }?.video
            ?? (song.sung ?? []).max { ($0.year ?? 0) < ($1.year ?? 0) }?.video
    }

    /// 「가상 찬양팀 · 첫 앨범 (2024)」 — each album the song is on.
    func albumLabels(_ song: Song) -> [String] {
        (song.albums ?? []).map { album in
            let team = sources[album.ch]?.name
            let year = album.year.map { " (\($0))" } ?? ""
            return [team, album.title + year].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// A blog chart's page, where the catalog says how to make one.
    func page(_ chart: Chart) -> URL? {
        guard let post = chart.post, let pattern = sources[chart.src]?.postURL else { return nil }
        return URL(string: pattern.replacingOccurrences(of: "{post}", with: String(post)))
    }

    // MARK: - Scripture

    /// Short book names as songbooks print them, written out before
    /// ScriptureReference reads the line — so a passage is named the same
    /// however it was printed (「시 19:1」 and 「시편 19편」 are one psalm),
    /// and the forms ScriptureReference does not take are read too. Kept
    /// here, not there: there 「요일」 would find 1 John in 「토요일 1부」.
    /// Two letters before one, so 「요일」 is not read as 「요」.
    private static let books: [(short: String, full: String)] = [
        ("요일", "요한일서"), ("요이", "요한이서"), ("요삼", "요한삼서"), ("살전", "데살로니가전서"),
        ("살후", "데살로니가후서"), ("딤전", "디모데전서"), ("딤후", "디모데후서"), ("삼상", "사무엘상"),
        ("삼하", "사무엘하"), ("왕상", "열왕기상"), ("왕하", "열왕기하"), ("대상", "역대상"), ("대하", "역대하"),
        ("고전", "고린도전서"), ("고후", "고린도후서"), ("벧전", "베드로전서"), ("벧후", "베드로후서"),
        ("창", "창세기"), ("출", "출애굽기"), ("레", "레위기"), ("민", "민수기"), ("신", "신명기"),
        ("수", "여호수아"), ("삿", "사사기"), ("룻", "룻기"), ("스", "에스라"), ("느", "느헤미야"),
        ("에", "에스더"), ("욥", "욥기"), ("시", "시편"), ("잠", "잠언"), ("전", "전도서"), ("아", "아가"),
        ("사", "이사야"), ("렘", "예레미야"), ("애", "예레미야애가"), ("겔", "에스겔"), ("단", "다니엘"),
        ("호", "호세아"), ("욜", "요엘"), ("암", "아모스"), ("옵", "오바댜"), ("욘", "요나"), ("미", "미가"),
        ("나", "나훔"), ("합", "하박국"), ("습", "스바냐"), ("학", "학개"), ("슥", "스가랴"), ("말", "말라기"),
        ("마", "마태복음"), ("막", "마가복음"), ("눅", "누가복음"), ("요", "요한복음"), ("행", "사도행전"),
        ("롬", "로마서"), ("갈", "갈라디아서"), ("엡", "에베소서"), ("빌", "빌립보서"), ("골", "골로새서"),
        ("딛", "디도서"), ("몬", "빌레몬서"), ("히", "히브리서"), ("약", "야고보서"), ("유", "유다서"),
        ("계", "요한계시록")
    ]

    /// The passages a song's scripture line names: 「요일 1:5, 시 123:1」
    /// is two. A verse after a comma with no book of its own (「요 10:11,14」)
    /// belongs to the passage before it and adds nothing.
    static func passages(_ line: String) -> [ScriptureReference.Passage] {
        var out: [ScriptureReference.Passage] = []
        for raw in line.components(separatedBy: CharacterSet(charactersIn: ",;")) {
            var segment = raw.trimmingCharacters(in: .whitespaces)
            guard segment.first.map({ !$0.isNumber }) == true else { continue }
            for book in books {
                if let range = segment.rangeOfPattern(#"^\#(book.short)\s*(?=\d)"#) {
                    segment.replaceSubrange(range, with: book.full + " ")
                    break
                }
            }
            if let passage = ScriptureReference.passage(in: segment), !out.contains(passage) {
                out.append(passage)
            }
        }
        return out
    }

    /// The passages a song is filed under — the 「말씀」 lens, 「같은
    /// 말씀」 — leaving out guesses (BibleLink.isGuess), which only its own
    /// page shows (passageLines).
    func passages(_ song: Song) -> [ScriptureReference.Passage] {
        var out: [ScriptureReference.Passage] = []
        if let bible = song.bible {
            for passage in bible.filter({ !$0.isGuess }).compactMap(\.passage) where !out.contains(passage) {
                out.append(passage)
            }
            return out
        }
        for line in song.scripture ?? [] {
            for passage in Self.passages(line) where !out.contains(passage) { out.append(passage) }
        }
        return out
    }

    /// 「시편 23:1-6 · 가사」: each passage with how it is known — nothing
    /// beside one printed over the song, 「추정」 beside Claude's judgement.
    func passageLines(_ song: Song) -> [String] {
        guard let bible = song.bible else { return passages(song).map(\.display) }
        return bible.compactMap { link in
            link.passage.map { passage in [passage.display, link.label].compactMap { $0 }.joined(separator: " · ") }
        }
    }

    /// Songs printed over a passage of this chapter.
    func songs(onChapter book: String, _ chapter: Int) -> [Song] {
        songs.filter { song in passages(song).contains { $0.englishBook == book && $0.chapter == chapter } }
    }

    // MARK: - Songs that go with it

    enum Link: String, CaseIterable, Identifiable {
        case medley = "메들리로 함께"
        case album = "같은 앨범"
        case original = "같은 원곡"
        case scripture = "같은 말씀"
        case composer = "같은 작곡가"
        var id: String { rawValue }
    }

    struct Related: Identifiable, Equatable {
        let song: Song
        let link: Link
        /// What they share, in a few words: 「Morning Star Song」「시편 23편」;
        /// nothing for a medley, which says it all.
        let reason: String
        var id: String { song.id }
    }

    /// Credits that name no one.
    private static let nobody: Set<String> = ["작자미상", "unknown", "traditional", "trad", "미상"]

    /// The songs the catalog connects to `song`, strongest first: sung as
    /// one medley, on one album (six at most — an album is long), another
    /// translation of one original, printed over the same chapter, written
    /// by the same hand. Each song once, under its strongest link.
    func related(to song: Song, limit: Int = 12) -> [Related] {
        var found: [Related] = []
        var seen: Set<String> = [song.id]
        func add(_ other: Song, _ link: Link, _ reason: String) {
            guard seen.insert(other.id).inserted else { return }
            found.append(Related(song: other, link: link, reason: reason))
        }
        for id in song.medley ?? [] {
            if let other = self.song(id) { add(other, .medley, "") }
        }
        let lists = Dictionary((song.albums ?? []).map { ($0.list, $0.title) }, uniquingKeysWith: { a, _ in a })
        if !lists.isEmpty {
            var onAlbum = 0
            for other in songs where other.id != song.id && onAlbum < 6 {
                if let shared = (other.albums ?? []).first(where: { lists[$0.list] != nil }) {
                    let before = found.count
                    add(other, .album, shared.title)
                    onAlbum += found.count - before
                }
            }
        }
        if let ccli = song.ccli {
            for other in songs where other.id != song.id && other.ccli == ccli {
                add(other, .original, other.english?.first ?? "CCLI \(ccli)")
            }
        }
        let originals = Set((song.english ?? []).filter { $0.split(separator: " ").count >= 2 }.map(Self.key))
        if !originals.isEmpty {
            for other in songs where other.id != song.id {
                if let shared = (other.english ?? []).first(where: { originals.contains(Self.key($0)) }) {
                    add(other, .original, shared)
                }
            }
        }
        let chapters = Set(passages(song).map { "\($0.englishBook) \($0.chapter)" })
        if !chapters.isEmpty {
            for other in songs where other.id != song.id {
                if let shared = passages(other).first(where: { chapters.contains("\($0.englishBook) \($0.chapter)") }) {
                    add(other, .scripture, "\(shared.koreanBook) \(shared.chapter)\(shared.isPsalms ? "편" : "장")")
                }
            }
        }
        let names = Set((song.by ?? []).map(Self.key).filter { $0.count >= 2 && !Self.nobody.contains($0) })
        if !names.isEmpty {
            for other in songs where other.id != song.id {
                if let shared = (other.by ?? []).first(where: { names.contains(Self.key($0)) }) {
                    add(other, .composer, shared)
                }
            }
        }
        return Array(found.prefix(limit))
    }
}
