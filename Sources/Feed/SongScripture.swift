//
//  SongScripture.swift
//  SolaPraise
//
//  The 「말씀」 lens's songs: every catalog song a songbook or the hymnal
//  prints a passage over, or that the catalog ties to one otherwise — an
//  index of the originals, Claude's judgement (SongCatalog.BibleLink) —
//  in the Bible's order — by book, then chapter —
//  so songs made from one passage stand together: 시편 18편's, 요한계시록
//  5장's.
//
//  WHY: many songs take their words straight from a passage — a psalm,
//  Isaiah, Philippians, Revelation — and so do many hymns; songs from one
//  passage are one kind of song, and lead into each other (user,
//  2026-11-20). The catalog already holds the passages (SongCatalog
//  .passages); this sets them out to choose from and to play along.
//
//  A passage the Bible does not have — a chapter past the book's last —
//  is left out, not shown under the wrong book: it is a misprint or a
//  misread (「고전 28:20」, 1 Corinthians having sixteen).
//
//  Foundation only: checked in Tools/check-song-catalog.swift.
//

import Foundation

struct SongScripture {
    struct Item: Identifiable {
        let song: SongCatalog.Song
        /// Every passage printed over it that the Bible has, in its order.
        let passages: [ScriptureReference.Passage]
        var id: String { song.id }
    }

    struct Book: Identifiable, Equatable {
        let code: String
        let name: String
        let songs: Int
        var id: String { code }
    }

    struct Chapter: Identifiable, Equatable {
        let number: Int
        let songs: Int
        var id: Int { number }
        /// 「18편」 for a psalm, 「5장」 for the rest.
        func title(psalm: Bool) -> String { "\(number)\(psalm ? "편" : "장")" }
    }

    /// Each song once, by its first passage in the Bible's order.
    let items: [Item]
    /// The books songs are made from, in the Bible's order.
    let books: [Book]

    init(catalog: SongCatalog) {
        var items: [Item] = []
        for song in catalog.songs where song.scripture?.isEmpty == false || song.bible?.isEmpty == false {
            let passages = catalog.passages(song).filter(Self.exists).sorted(by: Self.before)
            if !passages.isEmpty { items.append(Item(song: song, passages: passages)) }
        }
        items.sort { a, b in
            let x = a.passages[0], y = b.passages[0]
            if x != y { return Self.before(x, y) }
            return a.song.title < b.song.title
        }
        self.items = items
        var counts: [String: Int] = [:]
        for item in items {
            for code in Set(item.passages.compactMap(\.bookCode)) { counts[code, default: 0] += 1 }
        }
        books = ScriptureReference.canonicalCodes.compactMap { code in
            guard let count = counts[code], let name = ScriptureReference.koreanName(code) else { return nil }
            return Book(code: code, name: name, songs: count)
        }
    }

    /// The chapters of one book songs are made from, in order.
    func chapters(of code: String) -> [Chapter] {
        var counts: [Int: Int] = [:]
        for item in items {
            for chapter in Set(item.passages.filter { $0.bookCode == code }.map(\.chapter)) {
                counts[chapter, default: 0] += 1
            }
        }
        return counts.keys.sorted().map { Chapter(number: $0, songs: counts[$0] ?? 0) }
    }

    /// The songs of a book, or of one chapter of it; all of them for no
    /// book. Each with the passage it is shown under — the one asked for.
    func songs(book code: String?, chapter: Int?) -> [(item: Item, passage: ScriptureReference.Passage)] {
        guard let code else { return items.map { ($0, $0.passages[0]) } }
        let found: [(item: Item, passage: ScriptureReference.Passage)] = items.compactMap { item in
            item.passages.first { $0.bookCode == code && (chapter == nil || $0.chapter == chapter) }
                .map { (item, $0) }
        }
        return found.sorted { a, b in
            a.passage != b.passage ? Self.before(a.passage, b.passage) : a.item.song.title < b.item.song.title
        }
    }

    // MARK: - Order

    /// A passage the Bible has: a book it knows, a chapter it reaches.
    static func exists(_ passage: ScriptureReference.Passage) -> Bool {
        guard let code = passage.bookCode, let last = ScriptureReference.chapterCounts[code] else { return false }
        return (1...last).contains(passage.chapter)
    }

    /// In the Bible's order: book, chapter, then first verse — a whole
    /// chapter before its verses.
    static func before(_ a: ScriptureReference.Passage, _ b: ScriptureReference.Passage) -> Bool {
        let order = ScriptureReference.canonicalCodes
        let x = a.bookCode.flatMap { order.firstIndex(of: $0) } ?? .max
        let y = b.bookCode.flatMap { order.firstIndex(of: $0) } ?? .max
        if x != y { return x < y }
        if a.chapter != b.chapter { return a.chapter < b.chapter }
        return (a.verseRange?.lowerBound ?? 0) < (b.verseRange?.lowerBound ?? 0)
    }

    // MARK: - Short names

    /// 「시 18:1」「계 5:12」「요일 4:8」 — the book as songbooks print it
    /// short, for a narrow column; the full name where there is none.
    static func short(_ passage: ScriptureReference.Passage) -> String {
        let book = passage.bookCode.flatMap { shortNames[$0] } ?? passage.koreanBook
        let place = passage.verses.map { "\(passage.chapter):\($0)" }
            ?? "\(passage.chapter)\(passage.isPsalms ? "편" : "장")"
        return book + " " + place
    }

    private static let shortNames: [String: String] = [
        "GEN":"창","EXO":"출","LEV":"레","NUM":"민","DEU":"신","JOS":"수","JDG":"삿","RUT":"룻",
        "1SA":"삼상","2SA":"삼하","1KI":"왕상","2KI":"왕하","1CH":"대상","2CH":"대하","EZR":"스",
        "NEH":"느","EST":"에","JOB":"욥","PSA":"시","PRO":"잠","ECC":"전","SNG":"아","ISA":"사",
        "JER":"렘","LAM":"애","EZK":"겔","DAN":"단","HOS":"호","JOL":"욜","AMO":"암","OBA":"옵",
        "JON":"욘","MIC":"미","NAM":"나","HAB":"합","ZEP":"습","HAG":"학","ZEC":"슥","MAL":"말",
        "MAT":"마","MRK":"막","LUK":"눅","JHN":"요","ACT":"행","ROM":"롬","1CO":"고전","2CO":"고후",
        "GAL":"갈","EPH":"엡","PHP":"빌","COL":"골","1TH":"살전","2TH":"살후","1TI":"딤전",
        "2TI":"딤후","TIT":"딛","PHM":"몬","HEB":"히","JAS":"약","1PE":"벧전","2PE":"벧후",
        "1JN":"요일","2JN":"요이","3JN":"요삼","JUD":"유","REV":"계"
    ]
}
