//
//  SongFlowLanes.swift
//  SolaPraise
//
//  A song with what was sung before it on the left and after it on the
//  right, joined by lines that run through it — each as thick as the
//  times it was sung so, a dash moving along it left to right, so the
//  page reads as worship going on rather than a diagram of links.
//
//  WHY: the first try was a ring of titles round a coloured card, lines
//  like a slide (user, 2026-11-19: 「흘러가는 것을 상상할 수 있도록」).
//  Left to right is how a set is sung; the song itself is only its title,
//  not a box.
//
//  The dash stands still with Reduce Motion on. iPhone and iPad alike: the
//  two sides share the width, titles wrap to two lines.
//

import SwiftUI

struct SongFlowLanes: View {
    struct Lane: Identifiable {
        let id: String
        let title: String
        let key: SongKey?
        let weight: Double
    }

    let title: String
    let key: SongKey?
    let before: [Lane]
    let after: [Lane]
    /// A song on either side was tapped; true when it came before.
    let onPick: (Lane, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var still

    private struct Frames: PreferenceKey {
        static let defaultValue: [String: Anchor<CGRect>] = [:]
        static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
            value.merge(nextValue()) { $1 }
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 28) {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(before) { lane in node(lane, before: true) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            VStack(spacing: 2) {
                Text(title)
                    .font(.dense(.subheadline).weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if let key {
                    Text(key.name).font(.dense(.caption)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 120)
            .anchorPreference(key: Frames.self, value: .bounds) { ["·": $0] }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(after) { lane in node(lane, before: false) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .backgroundPreferenceValue(Frames.self) { anchors in
            GeometryReader { geo in
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
                    let phase = still ? 0 : -context.date.timeIntervalSinceReferenceDate * 14
                    lines(anchors, in: geo, phase: phase)
                }
            }
        }
    }

    private func node(_ lane: Lane, before: Bool) -> some View {
        Button { onPick(lane, before) } label: {
            (Text(lane.title) + Text(lane.key.map { "  \($0.name)" } ?? "").foregroundColor(.secondary))
                .font(.dense(.caption))
                .lineLimit(2)
                .multilineTextAlignment(before ? .trailing : .leading)
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .anchorPreference(key: Frames.self, value: .bounds) { [(before ? "<" : ">") + lane.id: $0] }
        .accessibilityLabel(before ? "앞에 부른 곡 \(lane.title)" : "뒤에 이어 부른 곡 \(lane.title)")
    }

    private func lines(_ anchors: [String: Anchor<CGRect>], in geo: GeometryProxy, phase: Double) -> some View {
        let most = max((before + after).map(\.weight).max() ?? 1, 1)
        return ZStack {
            if let centre = anchors["·"].map({ geo[$0] }) {
                ForEach(before) { lane in
                    if let rect = anchors["<" + lane.id].map({ geo[$0] }) {
                        flow(from: CGPoint(x: rect.maxX, y: rect.midY), to: CGPoint(x: centre.minX - 4, y: centre.midY),
                             width: 1 + 4 * lane.weight / most, phase: phase)
                    }
                }
                ForEach(after) { lane in
                    if let rect = anchors[">" + lane.id].map({ geo[$0] }) {
                        flow(from: CGPoint(x: centre.maxX + 4, y: centre.midY), to: CGPoint(x: rect.minX, y: rect.midY),
                             width: 1 + 4 * lane.weight / most, phase: phase)
                    }
                }
            }
        }
    }

    /// A soft S from one point to the other: the line a hand would draw.
    private func flow(from a: CGPoint, to b: CGPoint, width: Double, phase: Double) -> some View {
        let bend = (b.x - a.x) * 0.55
        let path = Path { p in
            p.move(to: a)
            p.addCurve(to: b, control1: CGPoint(x: a.x + bend, y: a.y), control2: CGPoint(x: b.x - bend, y: b.y))
        }
        return ZStack {
            path.stroke(Color.accentColor.opacity(0.22), style: StrokeStyle(lineWidth: width, lineCap: .round))
            path.stroke(Color.accentColor.opacity(0.55),
                        style: StrokeStyle(lineWidth: max(1, width * 0.6), lineCap: .round, dash: [3, 9], dashPhase: phase))
        }
    }
}
