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
//  the knobs — 주제, 말씀, 키, 함께 부름, 같은 사람 — say what joins one
//  song to the next. All to keep finding songs and to lead a 예배.
//
//  Each axis is read from what the app already knows, never guessed for a
//  song with nothing to go by: a song without a value on an axis is not
//  placed on it. Foundation only: Tools/check-catalog-space.swift.
//

import Foundation

struct CatalogSpace {

    // MARK: - Axes

    enum Axis: String, CaseIterable, Identifiable {
        /// The earliest anything places the song in: the hymnal, a
        /// songbook of an era, a team's album.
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
            case .mood: return "분위기"
            case .familiar: return "익숙함"
            case .harmony: return "화성"
            case .place: return "자리"
            }
        }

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
            case .era: return "찬송가, 찬양집의 시대, 팀 앨범의 해"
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

        var title: String {
            switch self {
            case .theme: return "주제"
            case .scripture: return "말씀"
            case .key: return "키"
            case .together: return "함께 부름"
            case .people: return "같은 사람"
            }
        }

        var symbol: String {
            switch self {
            case .theme: return "tag"
            case .scripture: return "text.book.closed"
            case .key: return "music.quarternote.3"
            case .together: return "person.3"
            case .people: return "person.crop.square"
            }
        }
    }

    /// What a 같은 사람 join says when the two share an album, not a writer.
    static let sameAlbum = "같은 앨범"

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
    private let byID: [String: Int]

    init(songs: [Song], together pairs: [(String, String)] = []) {
        self.songs = songs
        let byID = Dictionary(songs.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.byID = byID

        // A stable order for songs that share a value, one per axis —
        // the same each launch (hashValue is not), and not the same on
        // two axes, or a shared pair would lie on a diagonal.
        func keys(_ salt: String) -> [UInt64] { songs.map { Self.mix(salt + $0.id) } }

        // 익숙함 by rank, not by count: a few songs every book has would
        // put all the rest in one corner. Equal counts share their ranks,
        // spread over them.
        let weights = songs.map { Double($0.sources + 2 * $0.teamSung + ($0.playable ? 1 : 0)) }
        let tie = keys(Axis.familiar.rawValue)
        let order = weights.indices.sorted { weights[$0] != weights[$1] ? weights[$0] < weights[$1] : tie[$0] < tie[$1] }
        var familiar = [Double](repeating: 0, count: songs.count)
        for (rank, i) in order.enumerated() {
            familiar[i] = 1 - (Double(rank) + 0.5) / Double(order.count)
        }

        var values: [[Axis: Double]] = songs.enumerated().map { i, song in
            var v: [Axis: Double] = [.familiar: familiar[i]]
            if let year = song.year { v[.era] = Self.era(year) }
            if let mood = SongThemes.mood(song.themes) { v[.mood] = (mood + 1) / 2 }
            if let chords = song.chords { v[.harmony] = min(max(Double(chords - 2) / 12, 0), 1) }
            if let place = song.place { v[.place] = place }
            return v
        }
        // Many songs share one value — a songbook's year, a single
        // theme's mood, one count. Left as they are they stand in a line,
        // and a flow from a point near the line keeps to it (the user,
        // 2026-11-23: 「점들이 밴드처럼 나누어져 있네」). The value itself
        // is rough — a songbook's year says only that the song was sung
        // by then — so the songs sharing one are spread around it, the
        // more of them the wider, at most `spread` to a side.
        for axis in Axis.allCases where axis != .familiar {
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

    /// A year on the 시대 axis: the hymnal's age at the left, this decade
    /// at the right, the 80–90s 복음성가 a third of the way.
    static func era(_ year: Int) -> Double {
        let marks: [(Int, Double)] = [(1900, 0), (1960, 0.15), (1990, 0.35), (2005, 0.55), (2015, 0.75), (2025, 1)]
        guard year > marks[0].0 else { return 0 }
        for (a, b) in zip(marks, marks.dropFirst()) where year <= b.0 {
            return a.1 + (b.1 - a.1) * Double(year - a.0) / Double(b.0 - a.0)
        }
        return 1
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

    /// Songs to sing one after another from a point between two axes: the
    /// nearest song first — or `anchor` — then each time the one the knobs
    /// join best to the song before, staying near the point. With every
    /// knob off it is simply the songs nearest the point. Songs in
    /// `avoiding` are passed over (「다른 흐름」). The songs it chooses
    /// from are those within `reach` of the point — at least `fewest` —
    /// so a strong join may come from across the pad's next region,
    /// not only from the crowd nearest the point.
    func flow(x: Axis, y: Axis, at point: (x: Double, y: Double), weights: [Link: Double],
              length: Int = 6, anchor: Int? = nil, avoiding: Set<Int> = [],
              reach: Double = 0.22, fewest: Int = 60, most: Int = 500) -> [Step] {
        var all: [(i: Int, d: Double)] = []
        for i in placed(x: x, y: y) where !avoiding.contains(i) || i == anchor {
            guard let p = position(i, x: x, y: y) else { continue }
            let d: Double = hypot(p.x - point.x, p.y - point.y)
            all.append((i, d))
        }
        all.sort { a, b in a.d != b.d ? a.d < b.d : a.i < b.i }
        let within = all.prefix { $0.d <= reach }.count
        let near = all.prefix(min(max(within, fewest), most))
        guard !near.isEmpty else { return [] }
        let far = max(near.last!.d, reach, 0.0001)
        var closeness: [Int: Double] = [:]
        for n in near { closeness[n.i] = 1 - n.d / (far * 1.25) }

        // The start: the anchor, else the nearest — a song there is
        // something to play of before one there is not, when as near.
        let first = anchor ?? near.min { a, b in
            let x = a.d - (songs[a.i].playable ? 0.02 : 0), y = b.d - (songs[b.i].playable ? 0.02 : 0)
            return x != y ? x < y : a.i < b.i
        }!.i
        var steps = [Step(song: first, reasons: [], move: nil)]
        var used: Set<Int> = [first]
        while steps.count < length {
            let last = steps.last!.song
            var best: (i: Int, score: Double, reasons: [Reason])?
            for n in near where !used.contains(n.i) {
                let reasons = self.reasons(last, n.i).filter { (weights[$0.link] ?? 0) > 0 }
                var score = 0.5 * (closeness[n.i] ?? 0)
                for reason in reasons { score += (weights[reason.link] ?? 0) * reason.strength }
                if songs[n.i].playable { score += 0.05 }
                if best == nil || score > best!.score || (score == best!.score && n.i < best!.i) {
                    best = (n.i, score, reasons)
                }
            }
            guard let best else { break }
            steps.append(Step(song: best.i, reasons: best.reasons,
                              move: KeyMove(from: songs[last].key, to: songs[best.i].key)))
            used.insert(best.i)
        }
        return steps
    }
}
