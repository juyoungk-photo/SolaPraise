//
//  ThemeWheel.swift
//  SolaPraise
//
//  The catalog laid out as a wheel of themes — the 「흐름」's other map,
//  beside the pad between two axes.
//
//  WHY: two axes are too simple a space for every song there is (user,
//  2026-11-29: 「원형 팔레트처럼 만들고, 주제별로 섹션을… 그 안에서 주제의
//  흐름이 잡히지 않을까?」). On the pad a theme is nowhere: 경배 and 성령
//  are menus beside it, and a flow that turns from one to the other turns
//  where nothing shows it. Here each theme is a slice, and a flow that
//  crosses from one slice to the next has changed its theme where the eye
//  can follow.
//
//  How the songs are laid out:
//
//    - A slice for each theme that enough songs are led by. A song is of
//      its first few themes only (`CatalogSpace.leadingThemes`); its
//      slice is the first of them that has one.
//    - The slices stand in the order that puts themes sharing many songs
//      side by side — worked out from the songs, not written down — so a
//      song of two themes has a border to stand at.
//    - Around the wheel a song of two neighbouring themes stands at their
//      border, a little over it: the borders are soft, and that is where
//      a flow finds the song that carries it across.
//    - From the centre out: how much a song is sung (the centre is what
//      every congregation knows), or its age (the centre is the oldest).
//      By order, not by measure, as the pad's 시대 and 익숙함 are: most of
//      a songbook is sung by no one, and by measure it would all lie on
//      the rim.
//
//  A song with no theme has no place here — most of the catalog; the
//  wheel says how many it holds. The key is not a place either: the
//  angle is the theme's, and the key stays a knob.
//
//  Every place is in the unit square, the wheel inscribed in it, so a
//  flow runs over it as it does over the pad (`CatalogSpace.flow(positions:)`).
//
//  Foundation only: Tools/check-theme-wheel.swift.
//

import Foundation

struct ThemeWheel {

    /// What stands at the centre.
    enum Centre: String, CaseIterable, Identifiable {
        case use, era
        var id: String { rawValue }

        var centre: String { self == .use ? "많이 부른 곡" : "고전" }
        var rim: String { self == .use ? "드물게 부르는 곡" : "모던" }
    }

    struct Sector: Equatable {
        let theme: String
        /// Where it starts and ends, in turns: 0 at the top, clockwise, to 1.
        let from: Double
        let to: Double
        let songs: Int
        var mid: Double { (from + to) / 2 }
    }

    let centre: Centre
    /// Clockwise from the top, the largest first.
    let sectors: [Sector]
    /// One place a song of the space, nil for a song the wheel does not hold.
    let positions: [(x: Double, y: Double)?]
    let placed: Int

    /// A theme has a slice when it leads this many songs.
    static let fewest = 12
    /// The least of the wheel a slice takes, however few its songs: room
    /// for its name.
    static let narrowest = 0.03
    /// Nothing stands nearer the centre than this, where every slice is
    /// a point.
    static let hole = 0.1
    /// How far over a border a song of both themes may stand, and how
    /// much of a slice from its border they keep to — of the slice's width.
    static let bleed = 0.06
    static let edge = 0.3
    /// The outermost songs stand just inside the rim.
    static let rim = 0.97

    init(space: CatalogSpace, centre: Centre = .use, fewest: Int = ThemeWheel.fewest) {
        self.centre = centre
        let songs = space.songs
        let leading = songs.map { Array($0.themes.prefix(CatalogSpace.leadingThemes)) }

        // The themes with a slice: those that lead enough songs, the
        // one leading most first.
        var led: [String: Int] = [:]
        for themes in leading { if let first = themes.first { led[first, default: 0] += 1 } }
        let names = led.filter { $0.value >= fewest }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        let n = names.count
        guard n > 0 else {
            sectors = []; positions = Array(repeating: nil, count: songs.count); placed = 0
            return
        }
        let index = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })

        // Each song's slice, and the other theme it is of.
        var own = [Int?](repeating: nil, count: songs.count)
        var second = [Int?](repeating: nil, count: songs.count)
        var counts = [Int](repeating: 0, count: n)
        var shared = [[Int]](repeating: [Int](repeating: 0, count: n), count: n)
        for i in songs.indices {
            var mine: [Int] = []
            for theme in leading[i] { if let k = index[theme], !mine.contains(k) { mine.append(k) } }
            guard let first = mine.first else { continue }
            own[i] = first
            second[i] = mine.dropFirst().first
            counts[first] += 1
            for a in mine.indices { for b in mine.indices where a < b {
                shared[mine[a]][mine[b]] += 1
                shared[mine[b]][mine[a]] += 1
            } }
        }

        let order = Self.ring(n, shared)
        var slot = [Int](repeating: 0, count: n)
        for (at, k) in order.enumerated() { slot[k] = at }

        // A slice as wide as its songs are many, and never too thin to name.
        let total = max(counts.reduce(0, +), 1)
        let raw = counts.map { max(Double($0) / Double(total), Self.narrowest) }
        let whole = raw.reduce(0, +)
        var made: [Sector] = []
        var from = 0.0
        for k in order {
            let to = from + raw[k] / whole
            made.append(Sector(theme: names[k], from: from, to: to, songs: counts[k]))
            from = to
        }
        sectors = made

        // From the centre out, by order.
        func value(_ i: Int) -> Double? {
            switch centre {
            case .use: return -space.usage[i]
            case .era: return space.values[i][.era]
            }
        }
        let ranked = songs.indices.compactMap { i -> (i: Int, v: Double, tie: UInt64)? in
            guard own[i] != nil, let v = value(i) else { return nil }
            return (i, v, CatalogSpace.mix("wheel-r" + songs[i].id))
        }.sorted { a, b in a.v != b.v ? a.v < b.v : (a.tie != b.tie ? a.tie < b.tie : a.i < b.i) }

        var out = [(x: Double, y: Double)?](repeating: nil, count: songs.count)
        for (rank, item) in ranked.enumerated() {
            let i = item.i
            guard let k = own[i] else { continue }
            let part = (Double(rank) + 0.5) / Double(ranked.count)
            let r = (Self.hole * Self.hole + (1 - Self.hole * Self.hole) * part).squareRoot() * Self.rim
            let h = Double(CatalogSpace.mix("wheel-a" + songs[i].id) % 100_000) / 100_000
            let before = order[(slot[k] + n - 1) % n], after = order[(slot[k] + 1) % n]
            // Across the slice; at a border when its other theme is the
            // neighbour's. With two slices each is the other's neighbour
            // on both sides: the song takes either.
            var u = 0.12 + 0.76 * h
            if n > 1, let other = second[i] {
                let low = other == before && (other != after || CatalogSpace.mix("wheel-s" + songs[i].id) % 2 == 0)
                if low { u = -Self.bleed + Self.edge * h } else if other == after { u = 1 + Self.bleed - Self.edge * h }
            }
            let sector = made[slot[k]]
            let turn = sector.from + u * (sector.to - sector.from)
            let angle = 2 * Double.pi * turn
            out[i] = (0.5 + 0.5 * r * sin(angle), 0.5 + 0.5 * r * cos(angle))
        }
        positions = out
        placed = ranked.count
    }

    /// The order round the wheel that puts themes sharing most songs side
    /// by side: a chain grown from the pair sharing most, then bettered by
    /// turning a stretch round or moving one theme until neither helps.
    /// The first theme stays at the top and the way round is always the
    /// same, so the wheel does not spin between two builds.
    static func ring(_ n: Int, _ shared: [[Int]]) -> [Int] {
        guard n > 3 else { return Array(0..<n) }
        func score(_ order: [Int]) -> Int {
            var sum = 0
            for at in 0..<n { sum += shared[order[at]][order[(at + 1) % n]] }
            return sum
        }
        var start = (a: 0, b: 1)
        for a in 0..<n { for b in (a + 1)..<n where shared[a][b] > shared[start.a][start.b] { start = (a, b) } }
        var chain = [start.a, start.b]
        var left = Set(0..<n).subtracting(chain)
        while !left.isEmpty {
            var best: (k: Int, w: Int, tail: Bool)?
            for k in left.sorted() {
                for (end, tail) in [(chain[chain.count - 1], true), (chain[0], false)] {
                    let w = shared[end][k]
                    if best == nil || w > best!.w { best = (k, w, tail) }
                }
            }
            guard let best else { break }
            if best.tail { chain.append(best.k) } else { chain.insert(best.k, at: 0) }
            left.remove(best.k)
        }
        var order = chain, most = score(chain)
        var better = true
        while better {
            better = false
            for i in 0..<n { for j in (i + 1)..<n {
                var tried = order
                tried[i...j].reverse()
                let s = score(tried)
                if s > most { order = tried; most = s; better = true }
            } }
            for i in 0..<n { for j in 0..<n where j != i {
                var tried = order
                let moved = tried.remove(at: i)
                tried.insert(moved, at: j)
                let s = score(tried)
                if s > most { order = tried; most = s; better = true }
            } }
        }
        // The first theme at the top; of the two ways round, the one
        // whose next theme is the larger.
        if let at = order.firstIndex(of: 0) { order = Array(order[at...] + order[..<at]) }
        if order[1] > order[n - 1] { order = [order[0]] + order.dropFirst().reversed() }
        return order
    }

    /// Which slice a place is in.
    func sector(at point: (x: Double, y: Double)) -> Sector? {
        var turn = atan2(point.x - 0.5, point.y - 0.5) / (2 * Double.pi)
        if turn < 0 { turn += 1 }
        return sectors.first { turn >= $0.from && turn < $0.to } ?? sectors.last
    }

    /// A place brought inside the wheel.
    static func inside(_ point: (x: Double, y: Double)) -> (x: Double, y: Double) {
        let dx = point.x - 0.5, dy = point.y - 0.5
        let d = hypot(dx, dy)
        guard d > 0.5 else { return point }
        return (0.5 + dx / d * 0.5, 0.5 + dy / d * 0.5)
    }
}
