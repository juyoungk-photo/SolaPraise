//
//  check-theme-wheel.swift
//  SolaPraise
//
//  Checks the 흐름's wheel of themes (ThemeWheel): a theme has a slice
//  only when enough songs are led by it; themes sharing songs stand side
//  by side; a song of two neighbouring themes stands at their border and
//  a song of one inside its slice; the most sung is nearest the centre;
//  a song with no theme has no place; the wheel is the same every time it
//  is built; and a flow runs over it — from a slice, songs of that slice's
//  theme; from one slice to another, from the one theme to the other.
//  Themes and titles are made up.
//
//  WHY THIS EXISTS: a wheel whose slices are in any order, or whose songs
//  stand in the wrong slice, is still a round picture full of dots, and a
//  flow drawn over it still looks like a flow.
//
//  Run:
//      swiftc -O -o /tmp/themewheel \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Feed/SongKey.swift Sources/Feed/SongNote.swift \
//          Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
//          Sources/Feed/SongFlowMap.swift Sources/Feed/PassageThemes.swift \
//          Sources/Chords/WorshipSetParser.swift Sources/Feed/CatalogSpace.swift \
//          Sources/Feed/ThemeWheel.swift Tools/check-theme-wheel.swift
//      /tmp/themewheel
//

import Foundation

@main
enum CheckThemeWheel {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if condition { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
    }

    static func song(_ id: String, _ themes: [String], sung: Int = 0, year: Int? = nil) -> CatalogSpace.Song {
        var s = CatalogSpace.Song(id: id, title: id)
        s.themes = themes; s.teamSung = sung; s.year = year
        return s
    }

    /// A place's turn round the wheel, 0 at the top, and how far out it is.
    static func turn(_ p: (x: Double, y: Double)) -> Double {
        let t = atan2(p.x - 0.5, p.y - 0.5) / (2 * Double.pi)
        return t < 0 ? t + 1 : t
    }
    static func out(_ p: (x: Double, y: Double)) -> Double { hypot(p.x - 0.5, p.y - 0.5) / 0.5 }
    /// How far apart two turns are, the short way round.
    static func apart(_ a: Double, _ b: Double) -> Double { let d = abs(a - b); return min(d, 1 - d) }

    static func main() {
        var songs: [CatalogSpace.Song] = []
        // Five themes that lead enough songs: 가 10, 나 8, 다 6, 라 6, 마 5.
        for n in 1...10 { songs.append(song("가\(n)", ["가"], sung: n == 1 ? 4 : 0, year: 1900 + n)) }
        for n in 1...8 { songs.append(song("나\(n)", ["나"])) }
        for n in 1...6 { songs.append(song("다\(n)", ["다"])) }
        for n in 1...6 { songs.append(song("라\(n)", ["라"])) }
        for n in 1...5 { songs.append(song("마\(n)", ["마"])) }
        // Songs of two themes: 가 and 다, 나 and 라, 다 and 마.
        for n in 1...4 { songs.append(song("가다\(n)", ["가", "다"])) }
        for n in 1...3 { songs.append(song("나라\(n)", ["나", "라"])) }
        for n in 1...3 { songs.append(song("다마\(n)", ["다", "마"])) }
        // A theme of two songs, a song with none, and a song that has a
        // theme only as its fourth.
        songs.append(song("바1", ["바"]))
        songs.append(song("바가", ["바", "가"]))
        songs.append(song("없음", []))
        songs.append(song("넷째", ["사", "아", "자", "나"]))

        let space = CatalogSpace(songs: songs)
        let wheel = ThemeWheel(space: space, fewest: 3)
        func at(_ id: String) -> (x: Double, y: Double)? { space.index(of: id).flatMap { wheel.positions[$0] } }
        func sector(_ theme: String) -> ThemeWheel.Sector? { wheel.sectors.first { $0.theme == theme } }

        expect(Set(wheel.sectors.map(\.theme)) == ["가", "나", "다", "라", "마"],
               "a slice for each theme that leads enough songs, none for one that leads two — \(wheel.sectors.map(\.theme))")
        expect(wheel.sectors.first?.theme == "가" && wheel.sectors.first?.from == 0, "the theme of most songs first, from the top")
        var joined = true
        for (a, b) in zip(wheel.sectors, wheel.sectors.dropFirst()) where abs(a.to - b.from) > 1e-9 { joined = false }
        expect(joined && abs((wheel.sectors.last?.to ?? 0) - 1) < 1e-9, "the slices go once round, each from where the last ends")
        expect(wheel.sectors.allSatisfy { $0.to - $0.from >= ThemeWheel.narrowest * 0.8 }, "no slice too thin to name")
        expect(wheel.sectors.map(\.songs).reduce(0, +) == wheel.placed && wheel.placed == 46,
               "every song with a slice is placed, and counted in it — \(wheel.placed)")

        func neighbours(_ a: String, _ b: String) -> Bool {
            guard let i = wheel.sectors.firstIndex(where: { $0.theme == a }),
                  let j = wheel.sectors.firstIndex(where: { $0.theme == b }) else { return false }
            let d = abs(i - j)
            return d == 1 || d == wheel.sectors.count - 1
        }
        expect(neighbours("가", "다") && neighbours("나", "라") && neighbours("다", "마"),
               "themes that share songs stand side by side — \(wheel.sectors.map(\.theme))")

        // A song of one theme is inside its slice; a song of two at their border.
        var inside = true
        for theme in ["가", "나", "다", "라", "마"] {
            for n in 1...5 {
                guard let p = at("\(theme)\(n)"), let s = sector(theme) else { inside = false; continue }
                let t = turn(p)
                if !(t > s.from && t < s.to) || wheel.sector(at: p)?.theme != theme { inside = false }
            }
        }
        expect(inside, "a song of one theme stands inside its slice")
        func border(_ a: String, _ b: String) -> Double? {
            guard let x = sector(a), let y = sector(b) else { return nil }
            return apart(x.to, y.from) < 1e-9 ? x.to : x.from
        }
        var atBorder = true
        for (id, a, b) in [("가다", "가", "다"), ("나라", "나", "라"), ("다마", "다", "마")] {
            guard let edge = border(a, b), let own = sector(a) else { atBorder = false; continue }
            for n in 1...3 {
                guard let p = at("\(id)\(n)") else { atBorder = false; continue }
                if apart(turn(p), edge) > ThemeWheel.edge * (own.to - own.from) { atBorder = false }
            }
        }
        expect(atBorder, "a song of two neighbouring themes stands at their border")

        expect(at("없음") == nil && at("바1") == nil, "a song with no theme, or only one that has no slice, has no place")
        expect(at("바가").flatMap { wheel.sector(at: $0)?.theme } == "가", "a song whose first theme has no slice stands in its second's")
        expect(at("넷째") == nil, "a song is of its first few themes only")

        let all = songs.indices.compactMap { wheel.positions[$0] }
        expect(all.allSatisfy { out($0) <= ThemeWheel.rim + 1e-9 && out($0) >= ThemeWheel.hole * ThemeWheel.rim - 1e-9 },
               "every place is inside the wheel, none at its very centre")
        let most = at("가1").map(out) ?? 2
        expect(all.allSatisfy { out($0) >= most - 1e-9 }, "the song sung most is nearest the centre")

        let again = ThemeWheel(space: CatalogSpace(songs: songs), fewest: 3)
        var same = again.sectors == wheel.sectors
        for i in songs.indices {
            let a = wheel.positions[i], b = again.positions[i]
            if a?.x != b?.x || a?.y != b?.y { same = false }
        }
        expect(same, "built again, the wheel is the same")

        // By age: only songs whose age is known, the oldest nearest the centre.
        let aged = ThemeWheel(space: space, centre: .era, fewest: 3)
        func agedAt(_ id: String) -> (x: Double, y: Double)? { space.index(of: id).flatMap { aged.positions[$0] } }
        expect(aged.placed == 10 && agedAt("나1") == nil, "by age, a song whose age is not known has no place — \(aged.placed)")
        expect((agedAt("가1").map(out) ?? 2) < (agedAt("가10").map(out) ?? 0), "…and the oldest is nearest the centre")
        expect(aged.sectors == wheel.sectors, "the slices are the same whatever stands at the centre")

        // A flow over the wheel.
        func place(_ theme: String, _ r: Double) -> (x: Double, y: Double) {
            let angle = 2 * Double.pi * (sector(theme)?.mid ?? 0)
            return (0.5 + 0.5 * r * sin(angle), 0.5 + 0.5 * r * cos(angle))
        }
        let off: [CatalogSpace.Link: Double] = [:]
        let stay = space.flow(positions: wheel.positions, at: place("나", 0.7), weights: off)
        expect(stay.count == 6 && stay.filter { space.songs[$0.song].themes.contains("나") }.count >= 5,
               "from inside a slice, the flow is of that slice's theme — \(stay.map { space.songs[$0.song].title })")
        let walk = space.flow(positions: wheel.positions, at: place("가", 0.7), to: place("마", 0.7), weights: off)
        expect(walk.first.map { space.songs[$0.song].themes.contains("가") } == true
               && walk.last.map { space.songs[$0.song].themes.contains("마") } == true,
               "from one slice to another, the flow goes from the one theme to the other — \(walk.map { space.songs[$0.song].title })")
        let pad = space.flow(x: .era, y: .familiar, at: (0.5, 0.5), weights: off)
        let same2 = space.flow(positions: songs.indices.map { space.position($0, x: .era, y: .familiar) }, at: (0.5, 0.5), weights: off)
        expect(pad == same2 && !pad.isEmpty, "the pad between two axes is one such map: the same flow either way")

        // Nothing to lay out.
        let bare = CatalogSpace(songs: [song("하나", []), song("둘", ["가"])])
        let none = ThemeWheel(space: bare, fewest: 3)
        expect(none.sectors.isEmpty && none.placed == 0 && bare.flow(positions: none.positions, at: (0.5, 0.5), weights: off).isEmpty,
               "no theme leads enough songs: no slices, no flow, no crash")
        let corner = ThemeWheel.inside((1, 1))
        expect(abs(hypot(corner.x - 0.5, corner.y - 0.5) - 0.5) < 1e-9, "a place outside is brought to the rim")

        print(failures == 0 ? "\nall passed" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
