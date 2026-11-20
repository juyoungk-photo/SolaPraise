//
//  SongAtlasView.swift
//  SolaPraise
//
//  실험: every song with a theme on one plane, each theme a place on a
//  ring — 선포·축제 at the top, 고백·묵상 at the bottom — and each song among
//  its themes. Pinch in and the theme names give way to song titles; tap a
//  song to open its 별자리.
//
//  On both devices, as one zoomable plane: the iPad shows more of it at
//  once, the iPhone the same map smaller. An experiment (user, 2026-11-18):
//  kept if it earns a place in preparing a 콘티.
//

import SwiftUI

struct SongAtlasView: View {
    @ObservedObject private var store = SongIndexStore.shared
    @Environment(\.dismiss) private var dismiss

    enum Colouring: String, CaseIterable, Identifiable {
        case tempo = "빠르기", team = "팀 곡"
        var id: String { rawValue }
    }
    @State private var colouring: Colouring = .tempo
    @State private var scale: CGFloat = 1
    @State private var settledScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero
    /// A song opened from here: pushed on this stack, not a sheet over it.
    @State private var opened: String?
    /// Pushed onto a song page's own stack rather than a sheet of its own.
    var standalone = true

    var body: some View {
        if standalone {
            NavigationStack { page }
        } else {
            page
        }
    }

    private var page: some View {
        Group {
            let map = store.built.map()
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height) * 0.92
                let mid = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                ZStack {
                    Color(.systemBackground)
                    Canvas { context, _ in
                        draw(map, in: &context, mid: mid, side: side)
                    }
                }
                .contentShape(Rectangle())
                .gesture(SimultaneousGesture(
                    MagnifyGesture()
                        .onChanged { scale = min(max(settledScale * $0.magnification, 0.6), 6) }
                        .onEnded { _ in settledScale = scale },
                    DragGesture(minimumDistance: 4)
                        .onChanged { offset = CGSize(width: settledOffset.width + $0.translation.width,
                                                     height: settledOffset.height + $0.translation.height) }
                        .onEnded { _ in settledOffset = offset }
                ))
                .onTapGesture(count: 2) {
                    withAnimation(.snappy) { scale = 1; settledScale = 1; offset = .zero; settledOffset = .zero }
                }
                .onTapGesture { location in
                    if let hit = nearest(map.songs, to: location, mid: mid, side: side) { opened = hit.id }
                }
                .overlay(alignment: .bottom) { legend.padding(.bottom, 12) }
            }
            .navigationTitle("곡 지도")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Text("곡 지도").font(.headline)
                        BetaChip()
                    }
                }
                ToolbarItem(placement: .cancellationAction) { if standalone { Button("닫기") { dismiss() } } }
                ToolbarItem(placement: .primaryAction) {
                    Picker("색", selection: $colouring) {
                        ForEach(Colouring.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }
            }
            .navigationDestination(item: $opened) { SongConstellationView(start: $0, standalone: false) }
        }
    }

    private func screen(_ x: Double, _ y: Double, mid: CGPoint, side: CGFloat) -> CGPoint {
        // y up is 선포: the screen's y runs down.
        CGPoint(x: mid.x + offset.width + CGFloat(x) * side / 2 * scale,
                y: mid.y + offset.height - CGFloat(y) * side / 2 * scale)
    }

    private func draw(_ map: (anchors: [SongIndex.Built.Anchor], songs: [SongIndex.Built.Placed]),
                      in context: inout GraphicsContext, mid: CGPoint, side: CGFloat) {
        let showTitles = scale >= 1.8
        for anchor in map.anchors {
            let at = screen(anchor.x, anchor.y, mid: mid, side: side)
            let r = CGFloat(18 + min(anchor.count, 40)) * min(scale, 2)
            context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)),
                         with: .color(Color.purple.opacity(0.07)))
            let label = Text(anchor.name).font(.system(size: showTitles ? 15 : 13, weight: .semibold))
                .foregroundColor(Color.purple.opacity(0.8))
            context.draw(label, at: CGPoint(x: at.x, y: at.y - r - 8))
        }
        for song in map.songs {
            let at = screen(song.x, song.y, mid: mid, side: side)
            let r: CGFloat = song.entry.isTeamSong ? 6 : 4
            context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)),
                         with: .color(colour(song.entry)))
            if showTitles {
                let title = Text(song.entry.title).font(.system(size: 11))
                    .foregroundColor(.primary)
                context.draw(title, at: CGPoint(x: at.x, y: at.y + r + 8))
            }
        }
        if map.songs.isEmpty {
            context.draw(Text("주제가 있는 곡이 아직 없습니다").font(.footnote).foregroundColor(.secondary), at: mid)
        }
    }

    private func colour(_ entry: SongIndex.Entry) -> Color {
        switch colouring {
        case .tempo: return entry.tempo?.tint ?? Color.gray.opacity(0.6)
        case .team: return entry.isTeamSong ? .accentColor : entry.isNoted ? .teal : Color.gray.opacity(0.5)
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            switch colouring {
            case .tempo:
                ForEach(Tempo.allCases) { pace in dot(pace.tint, pace.rawValue) }
                dot(Color.gray.opacity(0.6), "모름")
            case .team:
                dot(.accentColor, "팀이 부른 곡")
                dot(.teal, "정해 둔 곡")
                dot(Color.gray.opacity(0.5), "영상만")
            }
            Text("벌려서 곡 이름 · 두 번 탭해 처음으로")
                .font(.dense(.caption2))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(.regularMaterial))
    }

    private func dot(_ colour: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(colour).frame(width: 8, height: 8)
            Text(label).font(.dense(.caption2)).foregroundStyle(.secondary)
        }
    }

    private func nearest(_ songs: [SongIndex.Built.Placed], to point: CGPoint, mid: CGPoint, side: CGFloat) -> SongIndex.Entry? {
        var best: (SongIndex.Entry, CGFloat)?
        for song in songs {
            let at = screen(song.x, song.y, mid: mid, side: side)
            let d = hypot(at.x - point.x, at.y - point.y)
            if d < 24, d < (best?.1 ?? .infinity) { best = (song.entry, d) }
        }
        return best?.0
    }
}
