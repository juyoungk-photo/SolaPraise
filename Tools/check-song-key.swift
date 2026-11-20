//
//  check-song-key.swift
//  SolaPraise
//
//  Checks keys as the app groups and compares them — F♯ is G♭, Em is not
//  E — 빠르기 read from what people write, and a key found inside a line:
//  「(G)」「Key of E」「A키」, but not the G in 「Gospel」.
//
//  WHY THIS EXISTS: each of these fails by saying nothing. A key not read
//  is a song with no key; a letter in a word read as one is a song filed
//  under a key it is not in.
//
//  Run:
//      swiftc -O -o /tmp/songkey \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/SongKey.swift \
//          Tools/check-song-key.swift
//      /tmp/songkey
//

import Foundation

@main
struct CheckSongKey {
    static var failures = 0

    static func expect<T: Equatable>(_ got: T, _ want: T, _ what: String) {
        if got != want { failures += 1; print("FAIL: \(what)\n  got:  \(got)\n  want: \(want)") }
    }

    static func main() {
        keys()
        inLines()
        if failures == 0 { print("check-song-key: all passed") }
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

    static func inLines() {
        for (line, key) in [("주의 이름 (G)", "G"), ("[A key] 새벽", "A"), ("Key of E — 들의 꽃", "E"),
                            ("A키 찬양", "A"), ("E♭ key", "E♭"), ("10. 은혜 E단조", "Em"), ("  Bm  ", "Bm"),
                            ("★ D ★", "D")] {
            expect(SongKey.found(in: line)?.key.name, key, "「\(line)」 names \(key)")
        }
        for line in ["Amazing Grace", "나의 Gospel", "Beautiful Saviour", "주 은혜"] {
            expect(SongKey.found(in: line)?.key, nil, "「\(line)」 names no key")
        }
    }
}
