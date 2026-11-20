//
//  SongFlowLanes.swift
//  SolaPraise
//
//  A song with what was sung before it on the left and after it on the
//  right, joined by thin lines that run through it, so the page reads as
//  worship going on rather than a diagram of links.
//
//  WHY: the first try was a ring of titles round a coloured card, lines
//  like a slide (user, 2026-11-19: 「흘러가는 것을 상상할 수 있도록」).
//  Left to right is how a set is sung; the song itself is only its title,
//  not a box. The lines are one plain colour and still: a moving dash and
//  a dark band under each line were asked away (user, 2026-11-19), and
//  redrawing them thirty times a second made the page stall on a device.
//
//  iPhone and iPad alike: the two sides share the width, titles wrap to
//  two lines.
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
            GeometryReader { geo in lines(anchors, in: geo) }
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

    /// Every line in one path, one stroke: a soft S from each song to the
    /// one in the middle, and on from it.
    private func lines(_ anchors: [String: Anchor<CGRect>], in geo: GeometryProxy) -> some View {
        Path { path in
            guard let centre = anchors["·"].map({ geo[$0] }) else { return }
            func curve(_ a: CGPoint, _ b: CGPoint) {
                let bend = (b.x - a.x) * 0.55
                path.move(to: a)
                path.addCurve(to: b, control1: CGPoint(x: a.x + bend, y: a.y), control2: CGPoint(x: b.x - bend, y: b.y))
            }
            for lane in before {
                if let rect = anchors["<" + lane.id].map({ geo[$0] }) {
                    curve(CGPoint(x: rect.maxX + 2, y: rect.midY), CGPoint(x: centre.minX - 6, y: centre.midY))
                }
            }
            for lane in after {
                if let rect = anchors[">" + lane.id].map({ geo[$0] }) {
                    curve(CGPoint(x: centre.maxX + 6, y: centre.midY), CGPoint(x: rect.minX - 2, y: rect.midY))
                }
            }
        }
        .stroke(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, lineCap: .round))
    }
}
