//
//  check-catalog-space.swift
//  SolaPraise
//
//  Checks the 카탈로그 lens's space (CatalogSpace): songs are placed on an
//  axis only from what is known of them, 익숙함 goes by rank, and the flow
//  from a point follows the knobs — with every knob off it is just the
//  nearest songs, with 주제 up a song of the same theme beats a nearer one.
//  A flow with somewhere to go walks there; a flow that turns from one
//  theme to another turns on a song that carries both; and 많이 부름
//  makes a song nobody sings less likely, never impossible.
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
               "a song with nothing to go by has no 시대 or 고백·선포")
        expect(space.values[unknown][.familiar] != nil, "every song has a 익숙함")
        expect(space.values[grace][.harmony] == nil, "no chart, no 화성")
        expect(space.placed(x: .era, y: .harmony).sorted() == [old, dawn].sorted(), "placed only with both values")
        expect(space.together[old]?[grace] == 2, "sung together both ways counts twice")
        expect(space.together[old]?.count == 1, "a pair with an unknown song is dropped")

        // Key reasons.
        let gc = space.reasons(old, dawn).first { $0.link == .key }
        expect(gc?.text == "G→C 4도 위", "a key reason says the step: \(gc?.text ?? "nil")")

        // Flow: knobs off → nearest first.
        // 시대 is an order: oldest at the left, newest at the right, the
        // pad filled evenly however the years bunch up.
        let years = CatalogSpace(songs: (1...300).map { song("찬송 \($0)", year: 1900) }
            + (1...100).map { song("책 \($0)", year: 2000) } + [song("새 곡", year: 2024), song("해 모름")])
        let eras = years.songs.indices.compactMap { years.values[$0][.era] }
        expect(eras.count == 401 && years.values[401][.era] == nil, "a song with no year has no 시대")
        expect(Set(eras).count == eras.count, "300 songs of one year: 300 places, not one line")
        expect(years.songs.indices.prefix(300).allSatisfy { years.values[$0][.era]! < years.values[300][.era]! },
               "every older song left of every newer one")
        expect(years.values[400][.era]! > 0.99, "the newest at the right")
        expect(abs(years.values[0..<300].compactMap { $0[.era] }.max()! - 0.75) < 0.01,
               "300 hymns of 401 songs take three quarters of the width")
        let ranks = years.songs.indices.compactMap { years.values[$0][.familiar] }
        expect(Set(ranks).count == ranks.count, "equal 익숙함 shares its ranks, not one value")

        // Other axes: songs sharing a value are spread around it.
        let chords = CatalogSpace(songs: (1...400).map { song("같은 코드 \($0)", chords: 8) } + [song("혼자", chords: 4)])
        let harmony = chords.songs.indices.compactMap { chords.values[$0][.harmony] }
        expect(Set(harmony).count == harmony.count, "400 songs of 8 chords: 400 places")
        expect(harmony.dropLast().allSatisfy { abs($0 - 0.5) <= CatalogSpace.spread + 1e-9 }, "…all within the spread of their value")
        expect(abs(chords.values[400][.harmony]! - 2.0 / 12) < 1e-9, "a song alone keeps its own value")

        // Songs sharing a value on both axes are a cloud, not a diagonal:
        // ids alike but for a last digit must not keep one order on both.
        let pair = CatalogSpace(songs: (100...299).map { song("cm-\($0)", themes: ["감사"], chords: 6) })
        let xs = pair.songs.indices.map { pair.values[$0][.harmony]! }, ys = pair.songs.indices.map { pair.values[$0][.mood]! }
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
        let start = flatSpace.position(0, x: .era, y: .familiar)!
        let off = flatSpace.flow(x: .era, y: .familiar, at: start, weights: [:], length: 3)
        expect(off.map { flatSpace.songs[$0.song].id } == ["가", "나", "다"], "knobs off: the nearest songs in order — \(off.map { flatSpace.songs[$0.song].id })")
        expect(off.allSatisfy { $0.reasons.isEmpty }, "knobs off: no reasons said")

        let themed = flatSpace.flow(x: .era, y: .familiar, at: start, weights: [.theme: 1], length: 3)
        expect(themed.map { flatSpace.songs[$0.song].id } == ["가", "다", "라"],
               "주제 up: 감사 follows 감사 over a nearer 회개 — \(themed.map { flatSpace.songs[$0.song].id })")
        expect(themed.dropFirst().first?.reasons.first?.link == .theme, "the join says 주제")

        // A crowd at the point does not keep the flow to itself: a song a
        // little way off that the knobs join better is still in reach.
        func placed(_ id: String, _ place: Double, themes: [String]) -> CatalogSpace.Song {
            var s = song(id, themes: themes, chords: 6); s.place = place; return s
        }
        let crowd = CatalogSpace(songs: [placed("시작", 0.5, themes: ["감사"])]
            + (1...70).map { placed("무리 \($0)", 0.5, themes: ["회개"]) }
            + [placed("건너편", 0.58, themes: ["감사"])])
        let across = crowd.flow(x: .place, y: .harmony, at: crowd.position(0, x: .place, y: .harmony)!,
                                weights: [.theme: 1], length: 2, anchor: 0)
        expect(across.last.map { crowd.songs[$0.song].id } == "건너편",
               "주제 reaches past the crowd at the point — \(across.map { crowd.songs[$0.song].id })")

        let anchored = flatSpace.flow(x: .era, y: .familiar, at: (0, 0), weights: [:], length: 2, anchor: flatSpace.index(of: "라"))
        expect(anchored.first.map { flatSpace.songs[$0.song].id } == "라", "an anchor starts the flow")
        let other = flatSpace.flow(x: .era, y: .familiar, at: start, weights: [:], length: 2,
                                   avoiding: [flatSpace.index(of: "가")!])
        expect(!other.contains { flatSpace.songs[$0.song].id == "가" }, "「다른 흐름」 passes over the songs shown")

        // 많이 부름: how much a song is sung, and what the knob does with it.
        func sung(_ id: String, place: Double, by teams: Int = 0, team: Int = 0, themes: [String] = []) -> CatalogSpace.Song {
            var s = song(id, themes: themes, chords: 6); s.place = place; s.sungBy = teams; s.teamSung = team; return s
        }
        let used = CatalogSpace(songs: [sung("아무도", place: 0.50), sung("여러 팀", place: 0.52, by: 6),
                                        sung("우리 팀", place: 0.54, team: 3), sung("한 팀", place: 0.56, by: 1)])
        let u = used.usage
        expect(u[0] == 0 && u[1] > u[3] && u[3] > 0, "a song no team sings is 0, six teams more than one — \(u.map { String(format: "%.2f", $0) })")
        expect(u[2] == u[1], "the team's own singing counts double: three times is six teams'")
        expect(u.allSatisfy { $0 <= 1 }, "…and never more than 1")
        let spot = used.position(0, x: .place, y: .harmony)!
        func ids(_ space: CatalogSpace, _ steps: [CatalogSpace.Step]) -> [String] { steps.map { space.songs[$0.song].id } }
        let plain = used.flow(x: .place, y: .harmony, at: spot, weights: [:], length: 2)
        expect(ids(used, plain).first == "아무도", "knob off: the nearest, sung or not — \(ids(used, plain))")
        let weighed = used.flow(x: .place, y: .harmony, at: spot, weights: [:], use: 1, length: 4)
        expect(ids(used, weighed).first != "아무도", "많이 부름 up: a sung song a little off comes before an unsung one at the point — \(ids(used, weighed))")
        expect(ids(used, weighed).contains("아무도"), "…which is less likely, not shut out")

        // A flow with somewhere to go: each song near its own place on the way.
        let line = CatalogSpace(songs: (0..<40).map { sung("길 \($0)", place: Double($0) / 39) })
        let y = line.position(0, x: .place, y: .harmony)!.y
        let walk = line.flow(x: .place, y: .harmony, at: (0.05, y), to: (0.95, y), weights: [:], length: 6, reach: 0.08, fewest: 3)
        let way = walk.map { line.position($0.song, x: .place, y: .harmony)!.x }
        expect(walk.count == 6 && zip(way, way.dropFirst()).allSatisfy { $0 < $1 }, "a way from left to right is walked in order — \(way.map { String(format: "%.2f", $0) })")
        expect(way.first! < 0.2 && way.last! > 0.8, "…from the start to the end")
        let stay = line.flow(x: .place, y: .harmony, at: (0.05, y), weights: [:], length: 6, reach: 0.08, fewest: 3)
        expect(stay.allSatisfy { line.position($0.song, x: .place, y: .harmony)!.x < 0.3 }, "with nowhere to go it stays by the point")
        let still = line.flow(x: .place, y: .harmony, at: (0.05, y), to: (0.05, y), weights: [:], length: 6, reach: 0.08, fewest: 3)
        expect(still == stay, "an end at the start is no way at all")

        // A turn of theme: three of the first, three of the second, and
        // the song before the turn carries both.
        let turning = CatalogSpace(songs:
            (0..<8).map { sung("경배 \($0)", place: 0.5, themes: ["경배"]) }
            + (0..<8).map { sung("성령 \($0)", place: 0.5, themes: ["성령"]) }
            + [sung("다리", place: 0.5, themes: ["경배", "성령"])]
            + (0..<8).map { sung("회개 \($0)", place: 0.5, themes: ["회개"]) })
        let middle = turning.position(0, x: .place, y: .harmony)!
        let turned = turning.flow(x: .place, y: .harmony, at: middle, weights: [.theme: 0.6],
                                  turn: .init(from: "경배", to: "성령"))
        let themes = turned.map { turning.songs[$0.song].themes }
        expect(turned.count == 6 && themes.prefix(3).allSatisfy { $0.contains("경배") } && themes.suffix(3).allSatisfy { $0.contains("성령") },
               "경배 → 성령: three of 경배, then three of 성령 — \(ids(turning, turned))")
        expect(turning.songs[turned[CatalogSpace.turning(6) - 1].song].id == "다리", "the song before the turn carries both themes")
        expect(Set(turned.map(\.song)).count == 6, "no song twice")
        let whole = turning.flow(x: .place, y: .harmony, at: middle, weights: [:], turn: .init(from: "회개"))
        expect(whole.allSatisfy { turning.songs[$0.song].themes.contains("회개") }, "one theme asked: the whole flow is of it")
        let later = turning.flow(x: .place, y: .harmony, at: middle, weights: [:], turn: .init(to: "회개"))
        expect(later.suffix(3).allSatisfy { turning.songs[$0.song].themes.contains("회개") }, "only the second theme asked: the second half is of it")
        let held = turning.flow(x: .place, y: .harmony, at: middle, weights: [:], turn: .init(from: "경배", to: "성령"),
                                anchor: turning.index(of: "회개 3"))
        expect(ids(turning, held).first == "회개 3" && turning.songs[held[2].song].id == "다리", "an anchor still starts a flow that turns")

        // A song filed under many themes is of its first few: one with
        // the theme asked for last of six gives way to one that leads with it.
        let many = CatalogSpace(songs: [sung("열 가지", place: 0.5, by: 8, themes: ["성탄", "부활", "영광", "기쁨", "회개", "성령"]),
                                        sung("성령의 곡", place: 0.5, themes: ["성령"]),
                                        sung("다른 곡", place: 0.5, by: 8, themes: ["감사"])])
        let asked = many.flow(x: .place, y: .harmony, at: many.position(0, x: .place, y: .harmony)!, weights: [:], use: 1,
                              turn: .init(from: "성령"), length: 2)
        expect(ids(many, asked) == ["성령의 곡", "열 가지"],
               "asked for 성령: the song that leads with it first, the one with it last of six after — \(ids(many, asked))")

        // A theme asked for is in reach wherever its songs stand.
        let apart = CatalogSpace(songs: (0..<70).map { sung("가까이 \($0)", place: 0.1, themes: ["감사"]) }
            + (0..<4).map { sung("멀리 \($0)", place: 0.9, themes: ["부활"]) })
        let near = apart.position(0, x: .place, y: .harmony)!
        let reached = apart.flow(x: .place, y: .harmony, at: near, weights: [:], turn: .init(from: "감사", to: "부활"))
        expect(reached.suffix(3).allSatisfy { apart.songs[$0.song].themes.contains("부활") },
               "a theme's songs across the pad are still chosen — \(ids(apart, reached))")
        expect(apart.flow(x: .place, y: .harmony, at: near, weights: [:]).allSatisfy { apart.songs[$0.song].themes.contains("감사") },
               "…and without the turn the flow keeps to the point")

        print(failures == 0 ? "\nall passed" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
