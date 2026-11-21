//
//  SongFlowMap.swift
//  SolaPraise
//
//  흐름 지도: songs placed by where in a set they are sung — opening,
//  middle, closing — from the team's own 순서 and other teams' set lists,
//  joined where they were sung one straight after the other, each join
//  saying how the keys meet. From one song, the way on: the songs that
//  most often came next, one after another, to play as they are.
//
//  WHY: Song Map was 「주제 × 키」, two lenses stacked; that belongs in the
//  lenses' chips. The map is for what no lens shows — how songs lead into
//  each other (user, 2026-11-20: 「좀 더 다른 연결성이나 시각화로」), and a
//  way to keep listening that follows it (the tab's purpose: 찬양을 멈추지
//  않게).
//
//  Foundation only: checked in Tools/check-song-index.swift.
//

import Foundation

struct SongFlowMap {
    /// Where in a set a song is usually sung.
    enum Place: Int, CaseIterable {
        case opening, middle, closing
        var title: String {
            switch self {
            case .opening: return "여는 곡"
            case .middle:  return "이어 부르는 곡"
            case .closing: return "마무리 곡"
            }
        }
    }

    struct Node: Identifiable, Equatable {
        let id: String
        let title: String
        let key: SongKey?
        let place: Place
        /// Sets it was sung in.
        let sets: Int
    }

    struct Edge: Equatable {
        let from: String
        let to: String
        /// Times sung in this order, the team's and other teams' together.
        let count: Int
        /// KeyMove.ease from the first song's key to the next's; nil when
        /// either is not known.
        let ease: Int?
    }

    /// The songs shown, by place, the most sung first in each.
    let columns: [Place: [Node]]
    /// Every join between two songs sung in a row, shown or not.
    let edges: [Edge]
    /// Every song placed, shown or not: a way on may leave the columns.
    let nodes: [String: Node]

    var isEmpty: Bool { columns.values.allSatisfy(\.isEmpty) }

    /// A song sung in fewer sets than this is not placed: one set says
    /// little about where it belongs.
    static let minimumSets = 2

    init(built: SongIndex.Built, perColumn: Int) {
        // Every set: the team's 순서 and other teams' lists and medleys.
        let orders = built.teamSets + built.sets.map { $0.songs.map(\.id) }
        var where_: [String: [Double]] = [:]
        var pairs: [String: [String: Int]] = [:]
        for order in orders where order.count > 1 {
            let last = Double(order.count - 1)
            for (i, id) in order.enumerated() {
                where_[id, default: []].append(Double(i) / last)
                if i + 1 < order.count, order[i + 1] != id {
                    pairs[id, default: [:]][order[i + 1], default: 0] += 1
                }
            }
        }
        var nodes: [String: Node] = [:]
        for (id, spots) in where_ where spots.count >= Self.minimumSets {
            guard let at = built.positions[id] else { continue }
            let entry = built.entries[at]
            let mean = spots.reduce(0, +) / Double(spots.count)
            let place: Place = mean < 1.0 / 3 ? .opening : (mean > 2.0 / 3 ? .closing : .middle)
            nodes[id] = Node(id: id, title: entry.title, key: entry.key, place: place, sets: spots.count)
        }
        self.nodes = nodes
        var columns: [Place: [Node]] = [:]
        for place in Place.allCases {
            columns[place] = Array(nodes.values.filter { $0.place == place }
                .sorted { $0.sets != $1.sets ? $0.sets > $1.sets : $0.title < $1.title }
                .prefix(perColumn))
        }
        self.columns = columns
        var edges: [Edge] = []
        for (from, tos) in pairs {
            for (to, count) in tos where nodes[from] != nil && nodes[to] != nil {
                edges.append(Edge(from: from, to: to, count: count,
                                  ease: KeyMove(from: nodes[from]?.key, to: nodes[to]?.key)?.ease))
            }
        }
        self.edges = edges.sorted { $0.count != $1.count ? $0.count > $1.count : ($0.from, $0.to) < ($1.from, $1.to) }
    }

    /// The songs sung straight before and after one, the most often first.
    func before(_ id: String) -> [Edge] { edges.filter { $0.to == id } }
    func after(_ id: String) -> [Edge] { edges.filter { $0.from == id } }

    /// From one song on: each time, the song most often sung next that is
    /// not already on the way — and, where two are as often, the one whose
    /// key follows more easily. A song there is something to play of comes
    /// before one there is not: the way is to listen along. Stops where
    /// nothing has followed.
    func way(from id: String, length: Int = 5, playable: (String) -> Bool = { _ in true }) -> [String] {
        var way = [id]
        while way.count < length, let last = way.last {
            let next = after(last)
                .filter { !way.contains($0.to) }
                .max { a, b in
                    let x = playable(a.to), y = playable(b.to)
                    if x != y { return !x }
                    return a.count != b.count ? a.count < b.count : (a.ease ?? -1) < (b.ease ?? -1)
                }
            guard let next else { break }
            way.append(next.to)
        }
        return way
    }

    /// The join between two songs, if they were sung in that order.
    func edge(_ from: String, _ to: String) -> Edge? {
        edges.first { $0.from == from && $0.to == to }
    }
}
