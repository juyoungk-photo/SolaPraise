//
//  SongFlowMapView.swift
//  SolaPraise
//
//  The Song Map lens, in place under the chips like every other lens (user,
//  2026-11-20: 「갑자기 새로운 창이 열리지 말고, 그냥 같은 화면에서
//  밑에」): the 흐름 지도 (SongFlowMap). Three columns — 여는 곡, 이어
//  부르는 곡, 마무리 곡 — every title in sight; faint lines where songs
//  were often sung one after the other. Tap a song and its joins light up,
//  coloured by how the keys meet, and the way on from it shows above the
//  map, to play as it goes (「이 길로 듣기」). Tap it again for its page.
//
//  The bar above the map keeps its height whether a song is picked or not,
//  so the map does not move under the finger. No animation.
//
//  iPad: the three columns across the width. iPhone: the same columns side
//  by side, scrolling sideways.
//

import SwiftUI

struct SongFlowMapView: View {
    let built: SongIndex.Built
    let onOpen: (SongIndex.Entry) -> Void
    /// The way, in order: its songs to play one after another.
    let onPlay: ([SongIndex.Entry]) -> Void
    /// Whether there is anything to play of a song — the feed's videos or
    /// a team's in the catalog. The way leans to those.
    let canPlay: (SongIndex.Entry) -> Bool

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var picked: String?

    var body: some View {
        let map = SongFlowMap(built: built, perColumn: sizeClass == .regular ? 14 : 10)
        VStack(alignment: .leading, spacing: 14) {
            if map.isEmpty {
                Text("예배 순서나 다른 팀의 세트리스트에서 두 번 넘게 부른 곡이 쌓이면, 어디서 부르고 무엇으로 이어 갔는지가 여기 그려집니다.")
                    .font(.dense(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                wayBar(map)
                    .padding(.horizontal, 16)
                if sizeClass == .regular {
                    columns(map, width: nil)
                        .padding(.horizontal, 16)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        columns(map, width: 150)
                            .padding(.horizontal, 16)
                    }
                }
                Text("팀 예배 순서 \(built.teamSets.count)번과 다른 팀 세트 \(built.sets.count)개에서, 두 번 넘게 부른 곡만 놓았습니다. 선은 바로 이어 부른 곡, 주황은 간주가 필요한 키입니다.")
                    .font(.dense(.caption))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - The way on

    /// Always the same height: a hint until a song is picked, then the way.
    private func wayBar(_ map: SongFlowMap) -> some View {
        Group {
            if let picked, map.nodes[picked] != nil {
                let way = map.way(from: picked, playable: playable)
                HStack(spacing: 10) {
                    Button {
                        onPlay(way.compactMap(entry))
                    } label: {
                        Label("이 길로 듣기", systemImage: "play.fill")
                            .font(.dense(.subheadline).weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!way.contains(where: playable))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(way.enumerated()), id: \.offset) { at, id in
                                if at > 0 {
                                    let ease = map.edge(way[at - 1], id)?.ease
                                    Image(systemName: "arrow.right")
                                        .font(.dense(.caption2).weight(.bold))
                                        .foregroundStyle(ease == 0 ? Color.orange : Color.secondary)
                                }
                                // A song with nothing to play is passed over.
                                Text(map.nodes[id]?.title ?? "")
                                    .font(.dense(.subheadline).weight(at == 0 ? .semibold : .regular))
                                    .foregroundStyle(playable(id) ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                                if let key = map.nodes[id]?.key?.name {
                                    Text(key).font(.dense(.caption2)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                Text("곡을 누르면 그 곡에서 이어지는 길이 보이고, 다시 누르면 곡 화면이 열립니다.")
                    .font(.dense(.footnote))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 44)
    }

    private func entry(_ id: String) -> SongIndex.Entry? {
        built.positions[id].map { built.entries[$0] }
    }

    private func playable(_ id: String) -> Bool {
        entry(id).map(canPlay) ?? false
    }

    // MARK: - The map

    private func columns(_ map: SongFlowMap, width: CGFloat?) -> some View {
        let way = picked.map { map.way(from: $0, playable: playable) } ?? []
        let near: Set<String> = picked.map { id in
            Set(map.before(id).map(\.from) + map.after(id).map(\.to) + way)
        } ?? []
        return HStack(alignment: .top, spacing: sizeClass == .regular ? 40 : 28) {
            ForEach(SongFlowMap.Place.allCases, id: \.rawValue) { place in
                VStack(alignment: .leading, spacing: 8) {
                    Text(place.title)
                        .font(.dense(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(map.columns[place] ?? []) { node in
                        chip(node, step: way.firstIndex(of: node.id),
                             dimmed: picked != nil && !near.contains(node.id))
                    }
                }
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            }
        }
        .backgroundPreferenceValue(FlowAnchors.self) { anchors in
            GeometryReader { geo in
                lines(map, way: way, anchors: anchors, in: geo)
            }
        }
    }

    private func chip(_ node: SongFlowMap.Node, step: Int?, dimmed: Bool) -> some View {
        let on = node.id == picked
        return Button {
            if on, let entry = entry(node.id) { onOpen(entry) } else { picked = node.id }
        } label: {
            HStack(spacing: 5) {
                if let step, step > 0 {
                    Text("\(step + 1)")
                        .font(.dense(.caption2).weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.accentColor))
                }
                Text(node.title)
                    .font(.dense(.footnote).weight(on ? .semibold : .regular))
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let key = node.key?.name {
                    Text(key)
                        .font(.dense(.caption2))
                        .foregroundStyle(on ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(on ? Color.accentColor : Color(.secondarySystemBackground)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(step != nil && !on ? Color.accentColor : .clear, lineWidth: 1.2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.35 : 1)
        .anchorPreference(key: FlowAnchors.self, value: .bounds) { [node.id: $0] }
        .accessibilityLabel(node.title + (node.key.map { ", \($0.name)" } ?? ""))
        .accessibilityHint(on ? "곡 화면 열기" : "이어지는 길 보기")
    }

    /// Faint joins when nothing is picked — those sung in a row at least
    /// twice; with a song picked, its own joins and the way, coloured by
    /// how the keys meet.
    private func lines(_ map: SongFlowMap, way: [String],
                       anchors: [String: Anchor<CGRect>], in geo: GeometryProxy) -> some View {
        let wayPairs = Set(zip(way, way.dropFirst()).map { "\($0)>\($1)" })
        let shown: [(SongFlowMap.Edge, Bool)] = map.edges.compactMap { edge in
            guard anchors[edge.from] != nil, anchors[edge.to] != nil else { return nil }
            if let picked {
                let lit = edge.from == picked || edge.to == picked || wayPairs.contains("\(edge.from)>\(edge.to)")
                return lit ? (edge, true) : nil
            }
            return edge.count >= 2 ? (edge, false) : nil
        }
        return ZStack {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                let (edge, lit) = item
                if let a = anchors[edge.from].map({ geo[$0] }), let b = anchors[edge.to].map({ geo[$0] }) {
                    let into = edge.to == picked
                    Self.curve(from: a, to: b)
                        .stroke(lit ? (edge.ease == 0 ? Color.orange : (into ? Color.secondary : Color.accentColor))
                                    : Color.secondary.opacity(0.22),
                                style: StrokeStyle(lineWidth: lit ? 1.5 + min(CGFloat(edge.count), 4) * 0.4
                                                                  : 0.8 + min(CGFloat(edge.count), 4) * 0.2,
                                                   lineCap: .round,
                                                   dash: lit && edge.ease == 0 ? [5, 4] : []))
                }
            }
        }
    }

    /// From the side of one song facing the other, to the side facing back;
    /// two in one column joined by a bow out to the right.
    private static func curve(from a: CGRect, to b: CGRect) -> Path {
        Path { path in
            if abs(a.midX - b.midX) < 4 {
                let start = CGPoint(x: a.maxX, y: a.midY), end = CGPoint(x: b.maxX, y: b.midY)
                path.move(to: start)
                path.addCurve(to: end, control1: CGPoint(x: start.x + 22, y: start.y),
                              control2: CGPoint(x: end.x + 22, y: end.y))
            } else {
                let forward = a.midX < b.midX
                let start = CGPoint(x: forward ? a.maxX : a.minX, y: a.midY)
                let end = CGPoint(x: forward ? b.minX : b.maxX, y: b.midY)
                let bend = (end.x - start.x) / 2
                path.move(to: start)
                path.addCurve(to: end, control1: CGPoint(x: start.x + bend, y: start.y),
                              control2: CGPoint(x: end.x - bend, y: end.y))
            }
        }
    }
}

/// Each song's place on the map, for the lines between them.
private struct FlowAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}
