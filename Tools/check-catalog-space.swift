//
//  check-catalog-space.swift
//  SolaPraise
//
//  Checks the 카탈로그 lens's space (CatalogSpace): songs are placed on an
//  axis only from what is known of them, 익숙함 goes by rank, and the flow
//  from a point follows the knobs — with every knob off it is just the
//  nearest songs, with 주제 up a song of the same theme beats a nearer one.
//  Titles are made up.
//
//  WHY THIS EXISTS: a flow that ignores its knobs looks like any list of
//  songs; nothing on screen would say the knobs do nothing.
//
//  Run:
//      swiftc -O -o /tmp/catalogspace \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Feed/SongKey.swift Sources/Feed/SongNote.swift \
//          Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
//          Sources/Feed/SongFlowMap.swift Sources/Feed/PassageThemes.swift \
//          Sources/Chords/WorshipSetParser.swift Sources/Feed/CatalogSpace.swift \
//          Tools/check-catalog-space.swift
//      /tmp/catalogspace
//

import Foundation

@main
enum CheckCatalogSpace {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if condition { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
    }

    static func song(_ id: String, year: Int? = nil, sources: Int = 1, themes: [String] = [],
                     chords: Int? = nil, key: String? = nil, people: [String] = []) -> CatalogSpace.Song {
        var s = CatalogSpace.Song(id: id, title: id)
        s.year = year; s.sources = sources; s.themes = themes; s.chords = chords
        s.key = key.flatMap(SongKey.init); s.people = people
        return s
    }

    static func main() {
        // Era marks.
        expect(CatalogSpace.era(1850) == 0 && CatalogSpace.era(1900) == 0, "a hymn sits at the left")
        expect(abs(CatalogSpace.era(1990) - 0.35) < 1e-9, "80–90s 복음성가 a third of the way")
        expect(CatalogSpace.era(2030) == 1, "this decade at the right")
        expect(CatalogSpace.era(2010) > CatalogSpace.era(2005), "later is further right")

        let space = CatalogSpace(songs: [
            song("옛 찬송", year: 1900, sources: 6, themes: ["회개"], chords: 4, key: "G"),
            song("새벽의 노래", year: 2020, sources: 1, themes: ["기쁨"], chords: 12, key: "C"),
            song("은혜의 강", year: 1995, sources: 3, themes: ["은혜"], key: "D"),
            song("모르는 곡"),
        ], together: [("옛 찬송", "은혜의 강"), ("은혜의 강", "옛 찬송"), ("없는 곡", "옛 찬송")])

        let old = space.index(of: "옛 찬송")!, dawn = space.index(of: "새벽의 노래")!
        let grace = space.index(of: "은혜의 강")!, unknown = space.index(of: "모르는 곡")!
        expect(space.values[old][.mood]! < space.values[dawn][.mood]!, "회개 is 임재·고백, 기쁨 선포")
        expect(space.values[old][.familiar]! < space.values[dawn][.familiar]!, "in six places is more familiar than in one")
        expect(space.values[unknown][.era] == nil && space.values[unknown][.mood] == nil,
               "a song with nothing to go by has no 시대 or 분위기")
        expect(space.values[unknown][.familiar] != nil, "every song has a 익숙함")
        expect(space.values[grace][.harmony] == nil, "no chart, no 화성")
        expect(space.placed(x: .era, y: .harmony).sorted() == [old, dawn].sorted(), "placed only with both values")
        expect(space.together[old]?[grace] == 2, "sung together both ways counts twice")
        expect(space.together[old]?.count == 1, "a pair with an unknown song is dropped")

        // Key reasons.
        let gc = space.reasons(old, dawn).first { $0.link == .key }
        expect(gc?.text == "G→C 4도 위", "a key reason says the step: \(gc?.text ?? "nil")")

        // Flow: knobs off → nearest first.
        // Songs sharing a value are spread around it, not stacked in a line.
        let shared = CatalogSpace(songs: (1...400).map { song("같은 해 \($0)", year: 2000) } + [song("혼자", year: 1990)])
        let eras = shared.songs.indices.compactMap { shared.values[$0][.era] }
        let book = CatalogSpace.era(2000)
        expect(Set(eras).count == eras.count, "400 songs of one year: 400 places, not one line")
        expect(eras.dropLast().allSatisfy { abs($0 - book) <= CatalogSpace.spread + 1e-9 }, "…all within the spread of their year")
        expect(shared.values[400][.era] == CatalogSpace.era(1990), "a song alone keeps its own value")
        let ranks = shared.songs.indices.compactMap { shared.values[$0][.familiar] }
        expect(Set(ranks).count == ranks.count, "equal 익숙함 shares its ranks, not one value")

        // Songs sharing a value on both axes are a cloud, not a diagonal:
        // ids alike but for a last digit must not keep one order on both.
        let pair = CatalogSpace(songs: (100...299).map { song("cm-\($0)", year: 1990, themes: ["감사"]) })
        let xs = pair.songs.indices.map { pair.values[$0][.era]! }, ys = pair.songs.indices.map { pair.values[$0][.mood]! }
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let cov = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let r = cov / (xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) } * ys.reduce(0) { $0 + ($1 - my) * ($1 - my) }).squareRoot()
        expect(abs(r) < 0.2, "a shared pair spreads as a cloud — correlation \(String(format: "%.2f", r))")

        // 익숙함: 다 is in fewest places, 라 in most — 가 at the point.
        let flatSpace = CatalogSpace(songs: [
            song("가", year: 1990, sources: 3, themes: ["감사"]),
            song("나", year: 1992, sources: 2, themes: ["회개"]),
            song("다", year: 2000, sources: 1, themes: ["감사"]),
            song("라", year: 2024, sources: 4, themes: ["감사"]),
        ])
        let start = (CatalogSpace.era(1990), flatSpace.values[0][.familiar]!)
        let off = flatSpace.flow(x: .era, y: .familiar, at: start, weights: [:], length: 3)
        expect(off.map { flatSpace.songs[$0.song].id } == ["가", "나", "다"], "knobs off: the nearest songs in order — \(off.map { flatSpace.songs[$0.song].id })")
        expect(off.allSatisfy { $0.reasons.isEmpty }, "knobs off: no reasons said")

        let themed = flatSpace.flow(x: .era, y: .familiar, at: start, weights: [.theme: 1], length: 3)
        expect(themed.map { flatSpace.songs[$0.song].id } == ["가", "다", "라"],
               "주제 up: 감사 follows 감사 over a nearer 회개 — \(themed.map { flatSpace.songs[$0.song].id })")
        expect(themed.dropFirst().first?.reasons.first?.link == .theme, "the join says 주제")

        // A crowd at the point does not keep the flow to itself: a song a
        // little way off that the knobs join better is still in reach.
        let crowd = CatalogSpace(songs: [song("시작", year: 1990, themes: ["감사"], chords: 6)]
            + (1...150).map { song("무리 \($0)", year: 1990, themes: ["회개"], chords: 6) }
            + [song("건너편", year: 2000, themes: ["감사"], chords: 6)])
        let across = crowd.flow(x: .era, y: .harmony, at: crowd.position(0, x: .era, y: .harmony)!,
                                weights: [.theme: 1], length: 2, anchor: 0)
        expect(across.last.map { crowd.songs[$0.song].id } == "건너편",
               "주제 reaches past the crowd at the point — \(across.map { crowd.songs[$0.song].id })")

        let anchored = flatSpace.flow(x: .era, y: .familiar, at: (0, 0), weights: [:], length: 2, anchor: flatSpace.index(of: "라"))
        expect(anchored.first.map { flatSpace.songs[$0.song].id } == "라", "an anchor starts the flow")
        let other = flatSpace.flow(x: .era, y: .familiar, at: start, weights: [:], length: 2,
                                   avoiding: [flatSpace.index(of: "가")!])
        expect(!other.contains { flatSpace.songs[$0.song].id == "가" }, "「다른 흐름」 passes over the songs shown")

        print(failures == 0 ? "\nall passed" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
