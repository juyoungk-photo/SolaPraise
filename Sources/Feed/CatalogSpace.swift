//
//  CatalogSpace.swift
//  SolaPraise
//
//  The 카탈로그 lens's space: every song the app knows — the catalog's,
//  sung by the team or not, and the team's own — placed on a few axes
//  (고전 ↔ 모던, 임재·고백 ↔ 선포, 익숙한 ↔ 새로운, 단순 ↔ 풍성, 여는 곡
//  ↔ 마무리 곡), and a flow drawn from a point between two of them.
//
//  WHY: Song Map drew one fixed kind of connection — songs sung one after
//  the other. The user (2026-11-23) wanted the catalog seen from several
//  angles, and connection that is not one fixed value but turned by a few
//  knobs: like a drum pad where a dot between 단순–복잡 and another axis
//  gives a different beat, a dot here gives a different flow of songs, and
//  the knobs — 주제, 말씀, 키, 같은 콘티, 작곡가·앨범 — say what joins one
//  song to the next. All to keep finding songs and to lead a 예배.
//
//  A flow may also have somewhere to go (user, 2026-11-29): the six
//  nearest one point are six songs alike, and a real set often is not —
//  two themes, 경배 and then the Spirit's presence, the old beside the
//  new. So a flow can walk from the dot to a second one, and turn from
//  one theme to another at its middle, led there by a song that carries
//  both. And a song is weighed by how much it is sung: most of a songbook
//  of two thousand is in no team's videos, and a song the congregation
//  knows is good to sing again. None of it leads a 예배 — that is the
//  Spirit's — it lays songs out for the one who is led.
//
//  Each axis is read from what the app already knows, never guessed for a
//  song with nothing to go by: a song without a value on an axis is not
//  placed on it. Foundation only: Tools/check-catalog-space.swift.
//

import Foundation

struct CatalogSpace {

    // MARK: - Axes

    enum Axis: String, CaseIterable, Identifiable {
        /// The earliest anything places the song in — the hymnal, a
        /// songbook of an era, a team's album — as an order, oldest left.
        case era
        /// Its themes' mood: 회개·위로·경배 low, 승리·기쁨 high.
        case mood
        /// How many books, teams and chart pages have it, and how often
        /// the team sang it — low is the familiar.
        case familiar
        /// How many different chords its chart has.
        case harmony
        /// Where in a set it is sung — the team's and other teams'.
        case place

        var id: String { rawValue }

        var title: String {
            switch self {
            case .era: return "시대"
            // 「분위기」 it was; the user (2026-11-29): 「이런 말은 좀 이상해」 —
            // a song has no mood to be in. The axis is named by its two ends.
            case .mood: return "고백·선포"
            case .familiar: return "익숙함"
            case .harmony: return "화성"
            case .place: return "자리"
            }
        }

        /// The axis as a menu offers it: its name and its two ends — the
        /// ends alone where the name is the ends.
        var choice: String { self == .mood ? "\(low) ↔ \(high)" : "\(title) · \(low) ↔ \(high)" }

        /// What 0 and 1 are.
        var low: String {
            switch self {
            case .era: return "고전"
            case .mood: return "임재·고백"
            case .familiar: return "익숙한"
            case .harmony: return "단순"
            case .place: return "여는 곡"
            }
        }

        var high: String {
            switch self {
            case .era: return "모던"
            case .mood: return "선포"
            case .familiar: return "새로운"
            case .harmony: return "풍성"
            case .place: return "마무리"
            }
        }

        /// Where the values come from, in a line.
        var source: String {
            switch self {
            case .era: return "찬송가, 찬양집의 시대, 팀 앨범의 해 — 오래된 순서"
            case .mood: return "곡의 주제 (회개·위로·경배 … 승리·기쁨)"
            case .familiar: return "그 곡이 실린 찬양집·팀·악보 수와 팀이 부른 횟수"
            case .harmony: return "악보에 나오는 코드 수"
            case .place: return "예배 순서와 다른 팀 세트에서의 자리"
            }
        }
    }

    // MARK: - Links: the knobs

    enum Link: String, CaseIterable, Identifiable {
        case theme, scripture, key, together, people
        var id: String { rawValue }

        /// The knob's name, and what a join by it is called.
        ///
        /// `together` was 「함께 부름」 and `people` 「같은 사람」, and neither
        /// said what it was (user, 2026-11-29: 「이게 무슨 뜻?」, 「같은 팀이
        /// 불렀다는 뜻이야?」). `together`: the two were in one 콘티 — the
        /// team's own 순서, another team's set, a medley. `people`: one
        /// person wrote both, or else both are on one album; nothing to do
        /// with who sang them.
        var title: String {
            switch self {
            case .theme: return "주제"
            case .scripture: return "말씀"
            case .key: return "키"
            case .together: return "같은 콘티"
            case .people: return "작곡가·앨범"
            }
        }

        var symbol: String {
            switch self {
            case .theme: return "tag"
            case .scripture: return "text.book.closed"
            case .key: return "music.quarternote.3"
            case .together: return "music.note.list"
            case .people: return "person.crop.square"
            }
        }
    }

    /// What a 작곡가·앨범 join says when the two share an album, not a writer.
    static let sameAlbum = "같은 앨범"
    /// …and what stands before the writer's name when they share one.
    static let sameWriter = "같은 작곡가"

    /// One reason two songs follow each other, and how strongly (0…1).
    struct Reason: Equatable {
        let link: Link
        let text: String
        let strength: Double
    }

    // MARK: - Songs

    /// What the space knows of one song. Built from the catalog and the
    /// song index in the app (CatalogSpace+Index); made up in the check.
    struct Song: Equatable {
        let id: String
        var title: String
        var catalogID: String? = nil
        var entryID: String? = nil
        /// The earliest year anything places it in.
        var year: Int? = nil
        /// Books, teams and chart pages that have it.
        var sources: Int = 0
        /// Times the team sang it.
        var teamSung: Int = 0
        /// Worship teams that have a video of it: who else sings it.
        var sungBy: Int = 0
        var themes: [String] = []
        /// Different chords on its chart.
        var chords: Int? = nil
        var key: SongKey? = nil
        var passages: [PassageThemes.Passage] = []
        var people: [String] = []
        /// Its albums, one id each: what makes two songs one album's.
        var albums: [String] = []
        /// Where in a set it is sung on average, 0 first … 1 last.
        var place: Double? = nil
        var playable: Bool = false
        /// 「찬송가 288장」, a team: said under the title.
        var label: String? = nil
    }

    let songs: [Song]
    /// For each song, its value on each axis it has one, 0…1.
    let values: [[Axis: Double]]
    /// Song → song → times sung next to each other, or joined as a medley.
    let together: [Int: [Int: Int]]
    /// How much each song is sung, 0…1: by other teams and, counting
    /// double, by this one. 0 is a song nobody is known to sing — most of
    /// a songbook; eight singings is as sung as it gets.
    let usage: [Double]
    private let byID: [String: Int]

    init(songs: [Song], together pairs: [(String, String)] = []) {
        self.songs = songs
        let byID = Dictionary(songs.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.byID = byID

        // A stable order for songs that share a value, one per axis —
        // the same each launch (hashValue is not), and not the same on
        // two axes, or a shared pair would lie on a diagonal.
        func keys(_ salt: String) -> [UInt64] { songs.map { Self.mix(salt + $0.id) } }

        // 시대 and 익숙함 by order, not by measure. Years and counts bunch
        // up — 645 hymns of one age, hundreds of songs in one book — and
        // leave the pad half empty between; the user (2026-11-23) chose
        // order over true years: 「실제 연도가 아니어도 돼」. Songs of one
        // year or one count share their ranks, spread over them; the
        // oldest is at the left, the most familiar at the bottom.
        func ranks(_ weight: (Song) -> Double?, salt: Axis) -> [Double?] {
            let tie = keys(salt.rawValue)
            let known = songs.indices.compactMap { i in weight(songs[i]).map { (i, $0) } }
            let order = known.sorted { a, b in a.1 != b.1 ? a.1 < b.1 : tie[a.0] < tie[b.0] }
            var out = [Double?](repeating: nil, count: songs.count)
            for (rank, item) in order.enumerated() { out[item.0] = (Double(rank) + 0.5) / Double(order.count) }
            return out
        }
        let era = ranks({ $0.year.map(Double.init) }, salt: .era)
        let familiar = ranks({ -Double($0.sources + 2 * $0.teamSung + ($0.playable ? 1 : 0)) }, salt: .familiar)

        var values: [[Axis: Double]] = songs.enumerated().map { i, song in
            var v: [Axis: Double] = [:]
            v[.familiar] = familiar[i]
            v[.era] = era[i]
            if let mood = SongThemes.mood(song.themes) { v[.mood] = (mood + 1) / 2 }
            if let chords = song.chords { v[.harmony] = min(max(Double(chords - 2) / 12, 0), 1) }
            if let place = song.place { v[.place] = place }
            return v
        }
        // On the other axes, too, many songs share one value — a single
        // theme's mood, one number of chords. Left as they are they stand in a line,
        // and a flow from a point near the line keeps to it (the user,
        // 2026-11-23: 「점들이 밴드처럼 나누어져 있네」). The value itself
        // is rough — a theme read from a few words — so the songs
        // sharing one are spread around it, the
        // more of them the wider, at most `spread` to a side.
        for axis in Axis.allCases where axis != .familiar && axis != .era {
            let keys = keys(axis.rawValue)
            var groups: [Double: [Int]] = [:]
            for i in values.indices { if let v = values[i][axis] { groups[v, default: []].append(i) } }
            for (value, members) in groups where members.count > 1 {
                let half = min(Self.spread, 0.006 * Double(members.count).squareRoot())
                let low = min(max(value - half, 0), 1 - 2 * half), high = low + 2 * half
                let order = members.sorted { keys[$0] != keys[$1] ? keys[$0] < keys[$1] : $0 < $1 }
                for (k, i) in order.enumerated() {
                    values[i][axis] = low + (high - low) * (Double(k) + 0.5) / Double(order.count)
                }
            }
        }
        self.values = values
        usage = songs.map { min(1, log2(1 + Double($0.sungBy + 2 * $0.teamSung)) / log2(9)) }

        var together: [Int: [Int: Int]] = [:]
        for (a, b) in pairs {
            guard let x = byID[a], let y = byID[b], x != y else { continue }
            together[x, default: [:]][y, default: 0] += 1
            together[y, default: [:]][x, default: 0] += 1
        }
        self.together = together
    }

    /// The most a shared value is spread to each side.
    static let spread = 0.12

    /// A well-stirred number for a string (FNV-1a, then SplitMix64's
    /// finish): ids that differ in a last digit — 「cm-101」, 「cm-102」 —
    /// must not keep their order on two axes, or they draw a diagonal.
    static func mix(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        h = (h ^ (h >> 30)) &* 0xbf58476d1ce4e5b9
        h = (h ^ (h >> 27)) &* 0x94d049bb133111eb
        return h ^ (h >> 31)
    }

    func index(of id: String) -> Int? { byID[id] }

    /// A song's place between two axes; nil when it has no value on one.
    func position(_ i: Int, x: Axis, y: Axis) -> (x: Double, y: Double)? {
        guard let a = values[i][x], let b = values[i][y] else { return nil }
        return (a, b)
    }

    /// The songs that have a place between two axes.
    func placed(x: Axis, y: Axis) -> [Int] {
        songs.indices.filter { values[$0][x] != nil && values[$0][y] != nil }
    }

    // MARK: - What joins two songs

    /// Why `b` may follow `a`, the strongest first; only links that hold.
    func reasons(_ a: Int, _ b: Int) -> [Reason] {
        let x = songs[a], y = songs[b]
        var out: [Reason] = []
        let shared = x.themes.filter(y.themes.contains)
        if !shared.isEmpty {
            out.append(Reason(link: .theme, text: shared.prefix(2).joined(separator: "·"),
                              strength: min(1, 0.7 + 0.15 * Double(shared.count - 1))))
        }
        if let met = x.passages.first(where: { mine in y.passages.contains(where: mine.meets) }) {
            out.append(Reason(link: .scripture, text: met.display, strength: 1))
        }
        if let move = KeyMove(from: x.key, to: y.key), move.ease > 0, let from = x.key, let to = y.key {
            out.append(Reason(link: .key, text: "\(from.name)→\(to.name) \(move.label)",
                              strength: move.ease == 2 ? 1 : 0.6))
        }
        if let times = together[a]?[b], times > 0 {
            out.append(Reason(link: .together, text: "\(times)번", strength: min(1, 0.4 + 0.2 * Double(times))))
        }
        if let person = x.people.first(where: y.people.contains) {
            out.append(Reason(link: .people, text: person, strength: 1))
        } else if x.albums.contains(where: y.albums.contains) {
            out.append(Reason(link: .people, text: Self.sameAlbum, strength: 0.7))
        }
        return out.sorted { $0.strength > $1.strength }
    }

    // MARK: - A flow

    struct Step: Equatable {
        let song: Int
        /// What joins it to the song before, by the knobs turned up.
        let reasons: [Reason]
        /// How the key moves from the song before, when both are known.
        let move: KeyMove?
    }

    /// A flow's change of theme: its first half of one, its second of
    /// another. With only `from`, the whole flow is of that theme; with
    /// only `to`, the second half is.
    struct Turn: Equatable {
        var from: String?
        var to: String?
        var isEmpty: Bool { from == nil && to == nil }
    }

    /// Where a flow of `length` turns: the first song of its second half.
    static func turning(_ length: Int) -> Int { length / 2 }

    /// A song is of its first few themes. A publisher files some songs
    /// under ten, the tenth as good as none: asked for 성령, the flow gave
    /// songs of 성탄 and 부활 that had 성령 last of ten.
    static let leadingThemes = 3
    /// The usage a song is weighed against: below it a song loses by the
    /// 많이 부름 knob, above it gains — so a song nobody sings is not shut
    /// out, only less likely.
    static let usualUsage = 0.4

    /// Songs to sing one after another from a point between two axes: the
    /// nearest song first — or `anchor` — then each time the one the knobs
    /// join best to the song before, staying near the point. With every
    /// knob off it is simply the songs nearest the point. Songs in
    /// `avoiding` are passed over (「다른 흐름」). The songs it chooses
    /// from are those within `reach` of the point — at least `fewest` —
    /// so a strong join may come from across the pad's next region,
    /// not only from the crowd nearest the point.
    ///
    /// With `to`, the flow walks: each song is sought near its own place
    /// on the way from the point to `to`. With a `turn`, the song before
    /// the turn is chosen first — one of the first theme that carries the
    /// second too, where there is one — and the rest grow out from it;
    /// songs of a theme asked for are in reach wherever they stand. `use`
    /// weighs each song by how much it is sung (`usage`).
    func flow(x: Axis, y: Axis, at point: (x: Double, y: Double), to end: (x: Double, y: Double)? = nil,
              weights: [Link: Double], use: Double = 0, turn: Turn = Turn(),
              length: Int = 6, anchor: Int? = nil, avoiding: Set<Int> = [],
              reach: Double = 0.22, fewest: Int = 60, most: Int = 500) -> [Step] {
        flow(positions: songs.indices.map { position($0, x: x, y: y) }, at: point, to: end,
             weights: weights, use: use, turn: turn, length: length, anchor: anchor, avoiding: avoiding,
             reach: reach, fewest: fewest, most: most)
    }

    /// The same flow over any laying-out of the songs — one place a song,
    /// in the unit square, nil for a song the map has no place for. Two
    /// axes are one such map; the wheel of themes (ThemeWheel) another.
    func flow(positions: [(x: Double, y: Double)?], at point: (x: Double, y: Double),
              to end: (x: Double, y: Double)? = nil,
              weights: [Link: Double], use: Double = 0, turn: Turn = Turn(),
              length: Int = 6, anchor: Int? = nil, avoiding: Set<Int> = [],
              reach: Double = 0.22, fewest: Int = 60, most: Int = 500) -> [Step] {
        guard length > 0, positions.count == songs.count else { return [] }
        let placed = songs.indices.filter { positions[$0] != nil && (!avoiding.contains($0) || $0 == anchor) }
        guard !placed.isEmpty else { return [] }
        let half = Self.turning(length)
        func wanted(_ k: Int) -> String? { k < half ? turn.from : (turn.to ?? turn.from) }

        // The songs to choose from at each step, each with how near it is
        // to that step's place on the way. One point, one theme: one pool.
        struct Pool { var order: [Int] = []; var closeness: [Int: Double] = [:]; var nearest: [(i: Int, d: Double)] = [] }
        var pools: [String: Pool] = [:]
        func pool(_ k: Int) -> Pool {
            let t = end == nil || length < 2 ? 0 : Double(k) / Double(length - 1)
            let p = end.map { (x: point.x + ($0.x - point.x) * t, y: point.y + ($0.y - point.y) * t) } ?? point
            let key = "\(end == nil ? 0 : k)|\(wanted(k) ?? "")"
            if let made = pools[key] { return made }
            var all: [(i: Int, d: Double)] = []
            for i in placed {
                guard let q = positions[i] else { continue }
                all.append((i, hypot(q.x - p.x, q.y - p.y)))
            }
            all.sort { a, b in a.d != b.d ? a.d < b.d : a.i < b.i }
            let within = all.prefix { $0.d <= reach }.count
            let count = min(max(within, fewest), most)
            var near = Array(all.prefix(count))
            let far = max(near.last?.d ?? reach, reach, 0.0001)
            if let theme = wanted(k) {
                // A theme is not a place on the pad: its songs are in
                // reach from anywhere, the nearer the better.
                near += all.dropFirst(count)
                    .filter { songs[$0.i].themes.prefix(Self.leadingThemes).contains(theme) }.prefix(fewest)
            }
            var made = Pool(order: near.map(\.i), nearest: near)
            for n in near { made.closeness[n.i] = max(1 - n.d / (far * 1.25), -0.5) }
            pools[key] = made
            return made
        }
        /// What a song is worth at a step by itself.
        func own(_ i: Int, _ k: Int, in pool: Pool) -> Double {
            var score = 0.5 * (pool.closeness[i] ?? 0) + use * (usage[i] - Self.usualUsage)
            if songs[i].playable { score += 0.05 }
            return score
        }
        /// The songs a step chooses from: of the theme asked for, while
        /// there is one not yet taken — a theme asked for is kept, not
        /// traded for a better key or a better-known song (on the real
        /// catalog a bonus alone lost to the other knobs, and a turn to
        /// 성령 had one song of it); else every song in reach.
        func candidates(_ k: Int, in pool: Pool, used: Set<Int>) -> [Int] {
            let free = pool.order.filter { !used.contains($0) }
            guard let theme = wanted(k) else { return free }
            let leading = free.filter { songs[$0].themes.prefix(Self.leadingThemes).contains(theme) }
            if !leading.isEmpty { return leading }
            let themed = free.filter { songs[$0].themes.contains(theme) }
            return themed.isEmpty ? free : themed
        }
        func joined(_ before: Int, _ after: Int) -> (score: Double, reasons: [Reason]) {
            let reasons = self.reasons(before, after).filter { (weights[$0.link] ?? 0) > 0 }
            return (reasons.reduce(0) { $0 + (weights[$1.link] ?? 0) * $1.strength }, reasons)
        }

        var chosen = [Int?](repeating: nil, count: length)
        var used: Set<Int> = []
        func take(_ i: Int, _ k: Int) { chosen[k] = i; used.insert(i) }

        // The start: the anchor, else the nearest — a song there is
        // something to play of before one there is not, when as near.
        // Asked for a theme or weighed by use, the best at the start.
        let turns = turn.from != nil && turn.to != nil && turn.from != turn.to && half > 0 && half < length
        if let anchor {
            take(anchor, 0)
        } else if !turns {
            let first = pool(0)
            if use == 0 && wanted(0) == nil {
                let start = first.nearest.min { a, b in
                    let x = a.d - (songs[a.i].playable ? 0.02 : 0), y = b.d - (songs[b.i].playable ? 0.02 : 0)
                    return x != y ? x < y : a.i < b.i
                }
                if let start { take(start.i, 0) }
            } else if let start = candidates(0, in: first, used: used).max(by: { a, b in
                let x = own(a, 0, in: first), y = own(b, 0, in: first)
                return x != y ? x < y : a > b
            }) {
                take(start, 0)
            }
        }
        // The order the rest are chosen in: on from the start — or, with
        // a turn, the song before the turn first, then on to the end,
        // then back to the start.
        var order = Array(0..<length)
        if turns, let to = turn.to {
            let k = half - 1
            if chosen[k] == nil {
                let hinge = pool(k)
                let best = candidates(k, in: hinge, used: used).max { a, b in
                    let x = own(a, k, in: hinge) + (songs[a].themes.contains(to) ? 1 : 0)
                    let y = own(b, k, in: hinge) + (songs[b].themes.contains(to) ? 1 : 0)
                    return x != y ? x < y : a > b
                }
                if let best { take(best, k) }
            }
            order = Array(half..<length) + Array((0..<max(k, 0)).reversed())
        }
        for k in order where chosen[k] == nil {
            let here = pool(k)
            var best: (i: Int, score: Double)?
            for i in candidates(k, in: here, used: used) {
                var score = own(i, k, in: here)
                if k > 0, let before = chosen[k - 1] { score += joined(before, i).score }
                if k + 1 < length, let after = chosen[k + 1] { score += joined(i, after).score }
                if best == nil || score > best!.score || (score == best!.score && i < best!.i) { best = (i, score) }
            }
            guard let best else { continue }
            take(best.i, k)
        }

        var steps: [Step] = []
        for i in chosen.compactMap({ $0 }) {
            if let last = steps.last?.song {
                steps.append(Step(song: i, reasons: joined(last, i).reasons,
                                  move: KeyMove(from: songs[last].key, to: songs[i].key)))
            } else {
                steps.append(Step(song: i, reasons: [], move: nil))
            }
        }
        return steps
    }
}
