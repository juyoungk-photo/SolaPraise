//
//  ContiImport.swift
//  SolaPraise
//
//  A 콘티 someone else made — another 부서 sends the week's songs as one
//  PDF — read back into a 순서: which songs, in what order, and which
//  pages are each one's chart. Nothing here is taken as settled: every
//  song comes out 「확인 중」 until the leader confirms it, because the
//  leader did not choose these songs one by one (user, 2026-11-22: 「내가
//  하나하나씩 곡을 찾고 콘티를 만든 경우가 아니야」).
//
//  Each page offers the lines that could be its title — the PDF's own
//  text first, where it has any, then what Vision reads at the top, the
//  largest type first (ContiImportReader). The first line that names a
//  known song — the catalog's or the team's — names the page. A page
//  whose title is the song before's is that song's next page; a page that
//  names nothing is too, and is marked to be checked: a chart's second
//  page usually has no title, and neither does a page cut from a lyric
//  sheet.
//
//  A song is 「sure」 only when one of the page's two largest lines named
//  it: a name found further down may be a lyric that happens to be a
//  title (「Holy evermore」 sung in a chorus).
//
//  Foundation only: checked in Tools/check-conti-import.swift.
//

import Foundation

enum ContiImport {
    /// One page's candidate titles, the likeliest first.
    struct Page {
        let lines: [String]
    }

    /// A known song a line names: the title to show, and what it is.
    struct Known: Equatable {
        let title: String
        /// The catalog's id, when it is the catalog's.
        let catalogID: String?
    }

    struct Song: Equatable {
        var title: String
        var catalogID: String?
        /// The line it was found by, as printed.
        var read: String?
        /// Its pages, from 0.
        var pages: [Int]
        /// Named by a title-sized line on its first page, and every later
        /// page either repeats it or has no title of its own.
        var sure: Bool
        /// Why it is not sure, said to the leader.
        var doubt: String?
    }

    /// How many lines of a page are tried, the likeliest first.
    static let tried = 16
    /// How many of the largest lines may name a song for it to be sure.
    static let titleSized = 2

    /// The songs of a file's pages, in order.
    static func songs(pages: [Page], identify: (String) -> Known?) -> [Song] {
        var out: [Song] = []
        for (index, page) in pages.enumerated() {
            var found: (known: Known, line: String, at: Int)?
            for (at, line) in page.lines.prefix(tried).enumerated() {
                if let known = identify(line) { found = (known, line, at); break }
            }
            if let found, var last = out.last, same(last, found.known) {
                // The same song's next page, its title printed again.
                last.pages.append(index)
                out[out.count - 1] = last
            } else if let found {
                let sure = found.at < titleSized
                out.append(Song(title: found.known.title, catalogID: found.known.catalogID, read: found.line,
                                pages: [index], sure: sure,
                                doubt: sure ? nil : "제목이 아닌 줄(「\(found.line)」)로 찾은 곡"))
            } else if var last = out.last {
                // No title: the song before's next page, as far as can be told.
                last.pages.append(index)
                last.sure = false
                last.doubt = last.doubt ?? "\(index + 1)쪽에 제목이 없어 앞 곡에 붙임"
                out[out.count - 1] = last
            } else {
                out.append(Song(title: "\(index + 1)쪽 곡", catalogID: nil, read: page.lines.first,
                                pages: [index], sure: false, doubt: "알아보지 못한 곡"))
            }
        }
        return out
    }

    // MARK: - Into a 순서 already begun

    /// A song already in the 순서, as the file is set against it.
    struct Existing: Equatable {
        let title: String
        let catalogID: String?
    }

    /// The file's songs set against the 순서's: which song of the 순서 each
    /// one is, and which songs of the 순서 the file does not have.
    struct Merge: Equatable {
        /// For each song of the file, the song of the 순서 it is (an index
        /// into `existing`), or nil: a song the 순서 does not have yet.
        var pairs: [Int?]
        /// The 순서's songs no song of the file is, in their order.
        var absent: [Int]
    }

    /// A 콘티 often arrives finished while the leader is still putting the
    /// 순서 together (user, 2026-11-22): some of its songs are there
    /// already, with their keys and charts, some are new, and some of the
    /// 순서's are not in it. A song of the file is a song of the 순서 when
    /// the catalog says they are one song, or their titles do; each song
    /// of the 순서 is paired once, the earliest first.
    static func merge(found: [Song], existing: [Existing], same: (String, String) -> Bool) -> Merge {
        var taken = Set<Int>()
        var pairs: [Int?] = []
        for song in found {
            let at = existing.indices.first { index in
                guard !taken.contains(index) else { return false }
                if let a = song.catalogID, let b = existing[index].catalogID, a == b { return true }
                return same(song.title, existing[index].title)
            }
            if let at { taken.insert(at) }
            pairs.append(at)
        }
        return Merge(pairs: pairs, absent: existing.indices.filter { !taken.contains($0) })
    }

    /// The 순서 in the file's order, as offered to the leader before it is
    /// saved. `plan` is the 순서 with the new songs already at its end (as
    /// the sheet takes them); `order` the file's songs as indices into it,
    /// in the file's order; `added` which of those are new.
    ///
    /// The songs that were there take, in the file's order, the places they
    /// held, so a 순서 with prayers and readings between its songs keeps its
    /// shape; a new song goes straight after the file's song before it
    /// (before the first, when it opens the file). Everything else — the
    /// songs the file does not have, the lines that are not songs — stays
    /// where it was.
    static func arranged(count: Int, order: [Int], added: Set<Int>) -> [Int] {
        let kept = order.filter { !added.contains($0) }
        var out = Array(0..<count).filter { !added.contains($0) }
        let places = kept.compactMap { out.firstIndex(of: $0) }.sorted()
        for (place, index) in zip(places, kept) { out[place] = index }
        for (position, index) in order.enumerated() where added.contains(index) {
            if let before = order[..<position].last, let at = out.firstIndex(of: before) {
                out.insert(index, at: at + 1)
            } else if let first = kept.first, let at = out.firstIndex(of: first) {
                out.insert(index, at: at)
            } else {
                out.append(index)
            }
        }
        // Anything not placed — none, unless `order` named an index twice.
        for index in 0..<count where !out.contains(index) { out.append(index) }
        return out
    }

    private static func same(_ song: Song, _ known: Known) -> Bool {
        if let a = song.catalogID, let b = known.catalogID { return a == b }
        return song.title == known.title
    }

    /// The lines a PDF page's own text offers as its title: its first few
    /// lines with letters in them, as written — before a chord line or a
    /// section name. Nil-free and short: a scan has none.
    static func textTitleLines(_ text: String, limit: Int = 3) -> [String] {
        var out: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.filter(\.isLetter).count >= 2 else { continue }
            out.append(line)
            if out.count == limit { break }
        }
        return out
    }

    /// A title printed in capitals — 「MORNING LIGHT」 — as one would
    /// write it: 「Morning Light」 is still better shown as the catalog
    /// has it, so this is only for a song the catalog does not know.
    static func tidied(_ line: String) -> String {
        let letters = line.filter(\.isLetter)
        guard !letters.isEmpty, letters.allSatisfy({ $0.isUppercase }) else { return line }
        return line.lowercased().capitalized
    }
}

/// 확인 중: a song of the 순서 taken from a 콘티 someone else made, not yet
/// confirmed by the leader (ContiImport) — written as a mark in its Notes
/// cell, as 헌신찬양 is, so the team sees it on the sheet and in the app and
/// no column is added. Confirming takes the mark off and leaves the rest.
enum ToConfirm {
    static let marker = "확인 중"

    static func isMarked(_ notes: String?) -> Bool {
        notes.map { $0.replacingOccurrences(of: " ", with: "").contains("확인중") } ?? false
    }

    /// The notes with the mark first, said once.
    static func adding(to notes: String?) -> String {
        [marker, without(notes)].compactMap { $0 }.joined(separator: " · ")
    }

    /// The notes less the mark; nil when that was all they held.
    static func without(_ notes: String?) -> String? {
        guard let notes else { return nil }
        let rest = notes.replacingOccurrences(of: #"확인\s*중"#, with: "", options: .regularExpression)
            .split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .joined(separator: " · ")
        return rest.isEmpty ? nil : rest
    }
}
