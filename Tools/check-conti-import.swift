//
//  check-conti-import.swift
//  SolaPraise
//
//  Checks how a 콘티 PDF someone else made is read back into songs
//  (ContiImport): a page names its song by its title, a page with the
//  same title or none is the song before's next page, and a song found
//  only by a line further down — a lyric that happens to be a title — is
//  not sure. Titles here are made up.
//
//  WHY THIS EXISTS: a wrong split fails quietly — a song missing from the
//  순서, or one song's chart under another's name — and looks like a 콘티
//  that was simply read.
//
//  Run:
//      swiftc -O -o /tmp/contiimport \
//          Sources/Team/ContiImport.swift Tools/check-conti-import.swift
//      /tmp/contiimport
//

import Foundation

@main
enum CheckContiImport {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition {
            failures += 1
            print("FAIL: \(what)")
        }
    }

    static func main() {
        let known: [String: ContiImport.Known] = [
            "새벽의 노래": .init(title: "새벽의 노래", catalogID: "c01"),
            "dawn song": .init(title: "Dawn Song", catalogID: "c01b"),
            "푸른 언덕": .init(title: "푸른 언덕", catalogID: "c02"),
            "바람의 기도": .init(title: "바람의 기도", catalogID: "c03"),
        ]
        func identify(_ line: String) -> ContiImport.Known? { known[line.lowercased()] }

        // Four pages: a titled song, a scan with title and lyrics, its
        // second page with no title, and a lyric sheet whose title is
        // only a sung line.
        let songs = ContiImport.songs(pages: [
            .init(lines: ["DAWN SONG", "Korean Translation: someone", "verse 1"]),
            .init(lines: ["새벽의 노래", "가사 한 줄", "바람 부는 날"]),
            .init(lines: ["둘째 쪽 가사", "또 한 줄"]),
            .init(lines: ["All the hills", "We sing again", "Under the sky", "바람의 기도"]),
            .init(lines: ["푸른 언덕", "작곡 누구"]),
            .init(lines: ["푸른 언덕", "2"]),
        ], identify: identify)
        expect(songs.map(\.title) == ["Dawn Song", "새벽의 노래", "바람의 기도", "푸른 언덕"],
               "songs in order, by the catalog's names: \(songs.map(\.title))")
        expect(songs.map(\.pages) == [[0], [1, 2], [3], [4, 5]], "each song's pages: \(songs.map(\.pages))")
        expect(songs[0].sure && songs[3].sure, "a title-sized line names a song for sure")
        expect(!songs[1].sure && songs[1].doubt?.contains("3쪽") == true,
               "a page with no title joins the song before, to be checked: \(songs[1].doubt ?? "-")")
        expect(!songs[2].sure && songs[2].read == "바람의 기도",
               "a song found by a line further down is not sure")
        expect(songs[3].sure, "the same title printed again is the song's next page, still sure")
        expect(songs[0].catalogID == "c01b" && songs[1].catalogID == "c01",
               "two names of a song are two entries only if the catalog says so")

        // A first page naming nothing.
        let unknown = ContiImport.songs(pages: [.init(lines: ["어떤 가사"]), .init(lines: ["푸른 언덕"])],
                                        identify: identify)
        expect(unknown.count == 2 && unknown[0].title == "1쪽 곡" && !unknown[0].sure,
               "a first page naming nothing is a song to name: \(unknown.map(\.title))")
        expect(ContiImport.songs(pages: [], identify: identify).isEmpty, "no pages, no songs")

        // The PDF's own text.
        expect(ContiImport.textTitleLines("MORNING\n\n  First Line Here \nG C G\nmore\nand more")
               == ["MORNING", "First Line Here", "G C G"], "the first lines with letters")
        expect(ContiImport.tidied("DAWN SONG") == "Dawn Song" && ContiImport.tidied("Dawn of Day") == "Dawn of Day",
               "capitals written as a title")

        // The 확인 중 mark in a Notes cell.
        expect(ToConfirm.adding(to: nil) == "확인 중" && ToConfirm.adding(to: "헌신찬양") == "확인 중 · 헌신찬양",
               "the mark first, the rest kept")
        expect(ToConfirm.adding(to: "확인 중 · 헌신찬양") == "확인 중 · 헌신찬양", "said once")
        expect(ToConfirm.isMarked("헌신찬양 · 확인중") && !ToConfirm.isMarked("헌신찬양") && !ToConfirm.isMarked(nil),
               "marked, however spaced")
        expect(ToConfirm.without("확인 중 · 헌신찬양 · 진행: V C") == "헌신찬양 · 진행: V C"
               && ToConfirm.without("확인 중") == nil && ToConfirm.without(nil) == nil,
               "confirming takes the mark off and leaves the rest")

        // A 콘티 arriving while the 순서 is half made: two of its songs are
        // there (one under its other name), one is new, and the 순서 has a
        // song the 콘티 does not.
        let found = [
            ContiImport.Song(title: "푸른 언덕", catalogID: "c02", read: nil, pages: [0], sure: true, doubt: nil),
            ContiImport.Song(title: "바람의 기도", catalogID: "c03", read: nil, pages: [1], sure: true, doubt: nil),
            ContiImport.Song(title: "Dawn Song", catalogID: "c01", read: nil, pages: [2], sure: true, doubt: nil),
        ]
        let existing = [
            ContiImport.Existing(title: "새벽의 노래", catalogID: "c01"),
            ContiImport.Existing(title: "저녁 노래", catalogID: nil),
            ContiImport.Existing(title: "푸른 언덕 (G)", catalogID: nil),
        ]
        let merged = ContiImport.merge(found: found, existing: existing) { a, b in
            a.replacingOccurrences(of: " (G)", with: "") == b.replacingOccurrences(of: " (G)", with: "")
        }
        expect(merged.pairs == [2, nil, 0], "paired by title and by the catalog: \(merged.pairs)")
        expect(merged.absent == [1], "the 순서's song the 콘티 lacks: \(merged.absent)")
        let twice = ContiImport.merge(found: [found[0], found[0]], existing: existing) { a, b in
            b.hasPrefix(a)
        }
        expect(twice.pairs == [2, nil], "a song of the 순서 is paired once: \(twice.pairs)")

        // The order offered. 순서: 0 새벽 · 1 기도 · 2 저녁 · 3 푸른 언덕, then
        // the new 4 바람 at the end; the 콘티 reads 푸른 언덕, 바람, 새벽.
        expect(ContiImport.arranged(count: 5, order: [3, 4, 0], added: [4]) == [3, 4, 1, 2, 0],
               "the 콘티's songs in its order, in the places they held; the rest stays")
        // A new song opening the 콘티 goes before its first song.
        expect(ContiImport.arranged(count: 3, order: [2, 0, 1], added: [2]) == [2, 0, 1],
               "a new first song before the first")
        // Nothing there before: the file's order as appended.
        expect(ContiImport.arranged(count: 2, order: [0, 1], added: [0, 1]) == [0, 1],
               "an empty 순서 takes the file as it comes")
        // A prayer between songs keeps its place.
        expect(ContiImport.arranged(count: 3, order: [2, 0], added: []) == [2, 1, 0],
               "a prayer between two songs stays between them")

        if failures == 0 { print("ok — conti import: songs, pages, doubts, merge, order") } else { print("\(failures) failed"); exit(1) }
    }
}
