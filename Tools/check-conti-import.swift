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

        if failures == 0 { print("ok — conti import: songs, pages, doubts") } else { print("\(failures) failed"); exit(1) }
    }
}
