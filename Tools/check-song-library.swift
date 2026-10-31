//
//  check-song-library.swift
//  SolaPraise
//
//  Checks the 찬양 곡 목록: reading its sheet by header, keys grouped as
//  keys (F♯ is G♭, Em is not E), songs out of a pasted list, and adding
//  without writing over what a person wrote.
//
//  WHY THIS EXISTS: each of these fails by saying nothing. A header not
//  found is an empty list; a key not read files a song under 원키 모름; a
//  pasted line misread is a song called 「G키 찬양 모음」; a merge that
//  overwrites is somebody's correction gone. The sample lists below are
//  made up for this check — no one's post is copied.
//
//  Run:
//      swiftc -O -o /tmp/songlibrary \
//          Sources/Team/TeamSheet.swift Sources/Team/SheetTidy.swift \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Team/SongLibrary.swift Sources/Team/SongListText.swift \
//          Tools/check-song-library.swift
//      /tmp/songlibrary
//

import Foundation

@main
struct CheckSongLibrary {
    static var failures = 0

    static func expect<T: Equatable>(_ got: T, _ want: T, _ what: String) {
        if got != want { failures += 1; print("FAIL: \(what)\n  got:  \(got)\n  want: \(want)") }
    }

    static func main() {
        keys()
        sheet()
        pasted()
        merging()
        if failures == 0 { print("check-song-library: all passed") }
        exit(failures == 0 ? 0 : 1)
    }

    static func keys() {
        let g = SongKey(root: 7, minor: false)
        for raw in ["G", "G키", "G key", "Key of G", "key: G", "(G)", "[G]", "G장조", "g", "G major", "원키 G"] {
            expect(SongKey(raw), g, "「\(raw)」 is G")
        }
        expect(SongKey("F#"), SongKey("G♭"), "F# and G♭ are one key")
        expect(SongKey("Bb")?.name, "B♭", "Bb is written B♭")
        expect(SongKey("A#")?.name, "B♭", "A# groups with B♭")
        expect(SongKey("Em"), SongKey(root: 4, minor: true), "Em is minor")
        expect(SongKey("E minor"), SongKey(root: 4, minor: true), "E minor")
        expect(SongKey("E단조"), SongKey(root: 4, minor: true), "E단조")
        expect(SongKey("F#m")?.name, "F♯m", "F#m")
        expect(SongKey("C#m")?.name, "C♯m", "a minor key keeps its sharp")
        expect(SongKey("Ebm키")?.name, "E♭m", "E♭m키")
        expect(SongKey("E") == SongKey("Em"), false, "E is not Em")
        for raw in ["", "Gm7", "주님", "H", "Gsus", "G/B", "Amazing"] {
            expect(SongKey(raw), nil, "「\(raw)」 is not a key")
        }
        expect(SongKey.all.sorted().first?.name, "C", "C first")
        expect(SongKey("B")! < SongKey("Cm")!, true, "major before minor")
        expect(Tempo("빠름"), .fast, "빠름")
        expect(Tempo("slow"), .slow, "slow")
        expect(Tempo("ballad"), .slow, "a ballad is slow")
        expect(Tempo("?"), nil, "unknown tempo")
    }

    static func sheet() {
        // Columns moved and one added by hand: still read by name.
        let rows = [
            ["메모", "곡", "키", "빠르기", "태그", "영상", "추가 열"],
            ["", "주의 이름 높이며", "G", "빠름", "#찬양, 입례", "https://youtu.be/abcdefghijk", "x"],
            ["", "", "A", "", "", "", ""],
            ["인트로 길게", "나 같은 죄인", "F#", "느림", "", "", ""],
            ["", "모르는 키", "H", "", "", "", ""],
            ["", "키 없음", "", "", "", "", ""]
        ]
        let songs = SongLibrary.parse(rows)
        expect(songs.map(\.title), ["주의 이름 높이며", "나 같은 죄인", "모르는 키", "키 없음"], "titles, blank row skipped")
        expect(songs.map(\.row), [2, 4, 5, 6], "sheet rows")
        expect(songs[0].tags, ["찬양", "입례"], "tags")
        expect(songs[0].videoId, "abcdefghijk", "video id from a link")
        expect(songs[1].memo, "인트로 길게", "memo by its column")
        expect(songs[1].songKey?.name, "F♯", "key read")
        expect(SongLibrary.parse([["제목만 있는 열이 없음"], ["x"]]), [], "no song column, no songs")

        let groups = SongLibrary.group(songs)
        expect(groups.map { $0.key?.name ?? "?" }, ["F♯", "G", "?"], "groups in key order, unknown last")
        expect(groups.last?.songs.map(\.title), ["모르는 키", "키 없음"], "unreadable and empty keys are 원키 모름")
        expect(SongLibrary.problems(songs), ["「모르는 키」 원키 「H」를 읽지 못함 (5행)"], "unreadable key reported")

        let twice = SongLibrary.parse([["곡", "원키"], ["은혜", "A"], ["은혜 ", "A"], ["다른 곡", "D"]])
        expect(SongLibrary.problems(twice).count, 1, "a song on two rows is one problem")

        let header = ["곡", "원키", "빠르기", "태그", "아티스트", "영상", "메모", "넣은 사람", "넣은 때"]
        let row = SongLibrary.row(.init(title: "새 곡", key: "D", artist: "팀"), by: "민수", at: "2026-10-30", header: header)
        expect(row, ["새 곡", "D", "", "", "팀", "", "", "민수", "2026-10-30"], "new row by header")
        var edited = songs[0]
        edited.tempo = "보통"
        edited.tags = ["입례"]
        let over = SongLibrary.row(edited, over: rows[1], header: rows[0])
        expect(over, ["", "주의 이름 높이며", "G", "보통", "입례", "https://youtu.be/abcdefghijk", "x"],
               "an edit keeps the cells it did not touch")
    }

    static func pasted() {
        let post = """
        2026.10.12 키별 찬양 정리했어요
        https://blog.example.com/post/1

        ★ G키 찬양 모음 ★
        1. 주님의 빛 - 예시밴드
        2) 새벽 이슬 같은
        3. Morning Light (Example Worship)
        4. 다시 부르는 노래 (A)

        <D코드 찬양>
        • 들의 꽃 / 예시싱어
        - 언덕 위의 집

        Key: E♭
        ▶ 고요한 물가

        [Em]
        주의 바람 ✨
        좋은 곡들이 많네요 다음에 더 올릴게요
        #찬양 #키별
        """
        let entries = SongListText.parse(post)
        expect(entries.map(\.title), ["주님의 빛", "새벽 이슬 같은", "Morning Light", "다시 부르는 노래",
                                      "들의 꽃", "언덕 위의 집", "고요한 물가", "주의 바람"], "titles")
        expect(entries.map(\.key), ["G", "G", "G", "A", "D", "D", "E♭", "Em"], "keys from headings and lines")
        expect(entries.map(\.artist), ["예시밴드", "", "Example Worship", "", "예시싱어", "", "", ""], "artists")

        expect(SongListText.parse("A key\n주 은혜\nB key\n주 사랑").map(\.key), ["A", "B"], "「A key」 headings")
        expect(SongListText.parse("G\n주 은혜\n주 사랑").map(\.key), ["G", "G"], "a bare key line is a heading")
        expect(SongListText.parse("Amazing Grace\n나의 Gospel").map(\.key), ["", ""], "letters in words are not keys")
        expect(SongListText.parse("10. 은혜 E단조").first?.key, "Em", "단조 on the line")
        expect(SongListText.parse("").isEmpty, true, "nothing pasted")
    }

    static func merging() {
        let existing = SongLibrary.parse([
            ["곡", "원키", "아티스트", "영상"],
            ["주님의 빛", "", "", ""],
            ["새벽 이슬 같은", "A", "누군가", ""],
            ["들의 꽃", "D", "", ""]
        ])
        let plan = SongLibrary.merge(existing: existing, incoming: [
            .init(title: "주님의 빛", key: "G", artist: "예시밴드"),
            .init(title: "새벽 이슬 같은", key: "G", artist: "다른 사람"),
            .init(title: "들의 꽃 ", key: "D"),
            .init(title: "완전히 새 곡", key: "C"),
            .init(title: "완전히 새 곡", key: "D")
        ])
        expect(plan.adds.map(\.title), ["완전히 새 곡"], "only the new song is added, once")
        expect(plan.adds.first?.key, "C", "the first of a song twice is kept")
        expect(plan.fills.map(\.row), [2], "empty cells of an existing song filled")
        expect(plan.fills.first?.values.map(\.text), ["G", "예시밴드"], "key and artist filled")
        expect(plan.same.sorted(), ["들의 꽃", "새벽 이슬 같은"], "a person's key and artist are not overwritten")
    }
}
