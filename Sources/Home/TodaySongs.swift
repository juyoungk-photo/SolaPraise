//
//  TodaySongs.swift
//  SolaPraise
//
//  The songs made from the day's readings — 오늘의 시편 and the 매일성경
//  passage: what the 오늘 screen leads to after the Word (user,
//  2026-11-28: the first screen was cards in a row, and led nowhere).
//
//  A reading and a song meet as the 「말씀」 lens files them
//  (SongScripture): by the passage printed over the song, or one the
//  catalog ties it to. A whole chapter read — a psalm — takes every song
//  of that chapter. A reading of verses takes the songs of those verses
//  first, and a song printed over the whole chapter with them: it covers
//  what was read. Songs of the chapter's other verses come after, marked
//  (`exact` false) and each under its own verses, so nothing is shown as
//  the day's passage that is not — a chapter is a big unit (user,
//  2026-11-21, of themes; PassageThemes).
//
//  Foundation only: checked in Tools/check-today-songs.swift.
//

import Foundation

enum TodaySongs {
    struct Row: Identifiable, Equatable {
        /// The catalog's id of the song.
        let id: String
        let title: String
        /// The song's own passage, short: 「시 23:1」.
        let place: String
        /// The reading it stands under: 「시편 23편」.
        let reading: String
        /// Its verses are among the ones read; false for a song of the
        /// same chapter's other verses.
        let exact: Bool
        /// A video of it to play, where there is one.
        let video: String?
    }

    /// The songs of the readings, in the readings' order: for each, the
    /// songs of its verses and then the chapter's others, each in the
    /// Bible's order. A song is listed once, under the first reading it
    /// meets.
    static func rows(readings: [ScriptureReference.Passage], scripture: SongScripture,
                     video: (SongCatalog.Song) -> String?) -> [Row] {
        var seen: Set<String> = []
        var out: [Row] = []
        for reading in readings {
            guard let code = reading.bookCode else { continue }
            let read = reading.verses.map(verses)
            var exact: [(row: Row, at: ScriptureReference.Passage)] = []
            var near: [(row: Row, at: ScriptureReference.Passage)] = []
            for item in scripture.items where !seen.contains(item.song.id) {
                let here = item.passages.filter { $0.bookCode == code && $0.chapter == reading.chapter }
                guard let first = here.first else { continue }
                let meeting = here.first { meets(read: read, song: $0) }
                let shown = meeting ?? first
                let row = Row(id: item.song.id, title: item.song.title, place: SongScripture.short(shown),
                              reading: name(of: reading), exact: meeting != nil, video: video(item.song))
                if meeting != nil { exact.append((row, shown)) } else { near.append((row, shown)) }
            }
            for part in [exact, near] {
                let ordered = part.sorted { a, b in
                    a.at != b.at ? SongScripture.before(a.at, b.at) : a.row.title < b.row.title
                }
                for found in ordered where seen.insert(found.row.id).inserted { out.append(found.row) }
            }
        }
        return out
    }

    /// Every song of one book, from a chapter on and round to the ones
    /// before it: what a psalm no song is made from leads to instead —
    /// the psalms' songs, the nearest first. 72 of the 150 psalms have a
    /// song to play (check-today-songs with the catalog, 2026-11-28), so
    /// on the other days the step would end the screen at the Word.
    /// None is `exact`: none is the day's reading.
    static func bookRows(code: String, from chapter: Int, scripture: SongScripture,
                         video: (SongCatalog.Song) -> String?) -> [Row] {
        guard let book = ScriptureReference.koreanName(code) else { return [] }
        let found = scripture.songs(book: code, chapter: nil).map { pair in
            (chapter: pair.passage.chapter,
             row: Row(id: pair.item.song.id, title: pair.item.song.title, place: SongScripture.short(pair.passage),
                      reading: book, exact: false, video: video(pair.item.song)))
        }
        return (found.filter { $0.chapter >= chapter } + found.filter { $0.chapter < chapter }).map(\.row)
    }

    /// 「시편 23편」「이사야 6:1-4」: a reading as the screen names it — a
    /// psalm by 편, which Passage.display does not.
    static func name(of reading: ScriptureReference.Passage) -> String {
        reading.verses == nil && reading.isPsalms ? "\(reading.koreanBook) \(reading.chapter)편" : reading.display
    }

    /// Whether a song's passage is among the verses read. Everything of a
    /// chapter read whole is; so is a song over the whole chapter.
    static func meets(read: Set<Int>?, song: ScriptureReference.Passage) -> Bool {
        guard let read, let sung = song.verses.map(verses) else { return true }
        return !read.isDisjoint(with: sung)
    }

    /// 「1-6」「11,14」「1-3,5」 as verse numbers; empty for one not read,
    /// which meets nothing. As PassageThemes.verses reads them — kept
    /// here too so this file stands without the theme tables.
    static func verses(_ text: String) -> Set<Int> {
        var out: Set<Int> = []
        for part in text.split(separator: ",") {
            let ends = part.split(whereSeparator: { "-–~".contains($0) })
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let first = ends.first, let last = ends.last, first <= last, last - first < 200 else { return [] }
            out.formUnion(first...last)
        }
        return out
    }
}
