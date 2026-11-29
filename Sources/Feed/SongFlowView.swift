//
//  SongFlowView.swift
//  SolaPraise
//
//  A 콘티 drawn as a path: each song a point by its 빠르기 (across) and its
//  mood (up for 선포·축제, down for 고백·묵상), in the order sung — so the
//  shape of the worship can be seen before it is played. Each seam between
//  two songs says its key step, and one that needs preparing says so.
//  Between any two, the songs that would bridge them.
//
//  Two sets to look at: 콘티 후보, gathered on this device while looking,
//  which can be reordered, added to and — some or all — put into a
//  service's 콘티; and 이번 주 콘티, the team's next
//  service as the sheet has it, read only — copied to 후보 to try changes.
//

import SwiftUI

struct SongFlowView: View {
    @ObservedObject private var store = SongIndexStore.shared
    @ObservedObject private var draft = SongDraft.shared
    @EnvironmentObject private var team: TeamStore
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.dismiss) private var dismiss

    enum Source: String, CaseIterable, Identifiable {
        case draft = "담아 둔 곡", week = "이번 주 콘티"
        var id: String { rawValue }
    }
    @State private var source: Source = .draft
    /// A song opened from here: pushed on this stack, not a sheet over it.
    @State private var opened: String?
    /// Pushed onto a song page's own stack rather than a sheet of its own.
    var standalone = true
    /// The seam whose bridges are shown: −1 before the first song, n−1
    /// after the last.
    @State private var gap: Int?
    @State private var addingToService = false

    var body: some View {
        if standalone {
            NavigationStack { page }
                .environment(\.closeSongSheet, dismiss)
        } else {
            page
        }
    }

    private var page: some View {
        Group {
            List {
                Section {
                    Picker("보기", selection: $source) {
                        ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                // 담아 둔 곡 → a service, several at once: as 콘티에 추가 in
                // the player, for the signed up only. At the top, not under
                // the list, where a long draft pushed it out of sight.
                if source == .draft, !draft.titles.isEmpty, TeamSheetSource.current != nil, team.isSignedUpMember {
                    Section {
                        Button { addingToService = true } label: {
                            Label("골라서 예배 콘티에 넣기", systemImage: "calendar.badge.plus")
                                .font(.dense(.subheadline).weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    }
                }
                let set = songs
                if set.isEmpty {
                    Section {
                        Text(source == .draft
                             ? "곡을 열어 「담아 두기」로 모으면 여기서 흐름으로 봅니다."
                             : "다가오는 예배에 아직 곡이 없습니다.")
                            .font(.dense(.footnote))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        SongFlowPlane(set: set, seams: store.built.seams(set))
                            .frame(height: 280)
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    } footer: {
                        Text("가로: 빠르기 · 세로: 위는 선포·축제, 아래는 고백·묵상. 빠르기나 주제를 모르는 곡은 회색 점선으로 그립니다.")
                    }
                    Section(source == .draft ? "순서 — 길게 눌러 옮기기" : "순서") {
                        ForEach(Array(set.enumerated()), id: \.offset) { index, entry in
                            row(entry, index: index, set: set)
                        }
                        .onMove(perform: source == .draft ? { draft.move(from: $0, to: $1) } : nil)
                        .onDelete(perform: source == .draft ? { draft.remove(at: $0) } : nil)
                    }
                    if let gap {
                        bridges(set, gap: gap)
                    }
                }
            }
            // 「담아 둔 곡」: one's own list, played from the 최신 bar too
            // (user, 2026-11-20); the week's 콘티 as the other source.
            .navigationTitle(source == .draft ? "담아 둔 곡" : "이번 주 콘티")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if standalone { Button("닫기") { dismiss() } } }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !songs.isEmpty {
                        Button {
                            // The version picked when it was kept (player,
                            // song page), else the newest.
                            // … from the place marked in it (SongDraft.playable).
                            let queue = songs.compactMap { entry -> PlayableVideo? in
                                source == .draft ? draft.playable(entry, in: store)
                                                 : entry.videos.first.map { store.playable($0, title: entry.title) }
                            }
                            host.play(queue: queue, startIndex: 0, purpose: .worship, curated: true)
                        } label: { Label("이어 듣기", systemImage: "play.fill") }
                    }
                    if source == .week, !weekSongs.isEmpty {
                        Button {
                            draft.clear()
                            for entry in weekSongs { draft.toggle(entry.title) }
                            source = .draft
                        } label: { Label("담아 둔 곡으로 복사", systemImage: "doc.on.doc") }
                    }
                    if source == .draft, !draft.titles.isEmpty {
                        Menu {
                            Button("담아 둔 곡 비우기", role: .destructive) { draft.clear() }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }
            .onChange(of: source) { _, _ in gap = nil }
            .navigationDestination(item: $opened) { SongPageView(start: $0, standalone: false) }
            .sheet(isPresented: $addingToService) {
                AddSongsToServiceSheet(entries: draft.entries(in: store.built))
            }
        }
    }

    private var songs: [SongIndex.Entry] {
        source == .draft ? draft.entries(in: store.built) : weekSongs
    }

    /// The team's next service that has songs, as entries.
    private var weekSongs: [SongIndex.Entry] {
        for service in team.services.filter({ !$0.isPast && !$0.isRehearsal }).sorted(by: { $0.date < $1.date }) {
            let titles = team.plan(for: service).filter { $0.kind == .song }
                .flatMap { PlanSongTitle.split($0.title).title.components(separatedBy: " + ") }
            if !titles.isEmpty {
                return titles.map { store.built.entry(titled: $0) ?? SongIndex.Entry(id: SongIndex.identity($0), title: $0) }
            }
        }
        return []
    }

    @ViewBuilder
    private func row(_ entry: SongIndex.Entry, index: Int, set: [SongIndex.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if index == 0 { gapButton(-1, label: "앞에 넣을 곡") }
            Button { opened = entry.id } label: {
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.dense(.caption).monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.accentColor))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title).font(.dense(.subheadline)).foregroundStyle(Color.primary).lineLimit(1)
                        HStack(spacing: 4) {
                            SongTag(text: entry.key?.name ?? "키 ?", tint: entry.key == nil ? .secondary : .accentColor)
                            SongTag(text: entry.tempo?.rawValue ?? "빠르기 ?", tint: entry.tempo?.tint ?? .secondary)
                            ForEach(entry.themes.prefix(2), id: \.self) {
                                SongTag(text: $0, suggested: !entry.statedThemes.contains($0))
                            }
                            // Kept from a place in its video (player's 「여기부터」).
                            if source == .draft, let span = YouTubeID.spanText(start: draft.start(for: entry.title),
                                                                               end: draft.end(for: entry.title)) {
                                SongTag(text: span, tint: .accentColor)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if index < set.count - 1 {
                let seam = store.built.seams(set)[index]
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down")
                        .font(.caption2)
                        .foregroundStyle(seam.move.map { $0.ease == 0 ? Color.orange : .secondary } ?? .secondary)
                    if let note = seam.note {
                        Text(note).font(.dense(.caption2)).foregroundStyle(.orange).lineLimit(2)
                    } else {
                        Text(seam.move?.label ?? "키를 모름")
                            .font(.dense(.caption2))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    gapButton(index, label: "사이에 넣을 곡")
                }
            } else {
                gapButton(index, label: "뒤에 넣을 곡")
            }
        }
    }

    private func gapButton(_ index: Int, label: String) -> some View {
        Button {
            gap = gap == index ? nil : index
        } label: {
            Label(label, systemImage: gap == index ? "lightbulb.fill" : "lightbulb")
                .font(.dense(.caption2))
        }
        .buttonStyle(.borderless)
    }

    private func bridges(_ set: [SongIndex.Entry], gap: Int) -> some View {
        let before = gap >= 0 ? set[gap] : nil
        let after = gap + 1 < set.count ? set[gap + 1] : nil
        let offers = store.built.bridges(after: before, before: after, excluding: Set(set.map(\.id)))
        let title: String = {
            switch (before, after) {
            case let (a?, b?): return "「\(a.title)」과 「\(b.title)」 사이"
            case let (a?, nil): return "「\(a.title)」 다음"
            case let (nil, b?): return "「\(b.title)」 앞"
            default: return ""
            }
        }()
        return Section {
            if offers.isEmpty {
                Text("이어질 곡을 찾지 못했습니다. 키와 빠르기를 아는 곡이 많을수록 잘 찾습니다.")
                    .font(.dense(.footnote))
                    .foregroundStyle(.secondary)
            }
            ForEach(offers) { offer in
                HStack {
                    Button { opened = offer.entry.id } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(offer.entry.title).font(.dense(.subheadline)).foregroundStyle(Color.primary)
                            Text(offer.reasons.joined(separator: " · "))
                                .font(.dense(.caption2)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if source == .draft {
                        Button {
                            draft.insert(offer.entry.title, at: gap + 1)
                            self.gap = nil
                        } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("여기에 넣기")
                    }
                }
            }
        } header: {
            Text(title)
        }
    }
}

/// The set as a path on 빠르기 × mood.
struct SongFlowPlane: View {
    let set: [SongIndex.Entry]
    let seams: [SongIndex.Built.Seam]

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: 28, dy: 22)
            let points = set.enumerated().map { place($1, index: $0, in: rect) }
            ZStack {
                grid(rect)
                Path { path in
                    for (i, point) in points.enumerated() {
                        if i == 0 { path.move(to: point.at) } else { path.addLine(to: point.at) }
                    }
                }
                .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                ForEach(seams) { seam in
                    if seam.index + 1 < points.count {
                        Path { path in
                            path.move(to: points[seam.index].at)
                            path.addLine(to: points[seam.index + 1].at)
                        }
                        .stroke(tint(seam), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                }
                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    ZStack {
                        Circle()
                            .fill(point.known ? Color.accentColor : Color(.systemBackground))
                            .overlay(Circle().strokeBorder(point.known ? Color.clear : Color.secondary,
                                                           style: StrokeStyle(lineWidth: 1, dash: [2])))
                            .frame(width: 22, height: 22)
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(point.known ? Color.white : Color.secondary)
                    }
                    .position(point.at)
                    .accessibilityLabel("\(index + 1). \(set[index].title)")
                }
            }
        }
    }

    private func tint(_ seam: SongIndex.Built.Seam) -> Color {
        if seam.note != nil { return .orange }
        guard let move = seam.move else { return .secondary.opacity(0.4) }
        return move.ease == 2 ? .green : .accentColor
    }

    private func grid(_ rect: CGRect) -> some View {
        ZStack {
            Path { path in
                path.addRect(rect)
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
            .stroke(Color.secondary.opacity(0.15), lineWidth: 0.5)
            ForEach(Tempo.allCases) { pace in
                Text(pace.rawValue)
                    .font(.dense(.caption2))
                    .foregroundStyle(.secondary)
                    .position(x: x(pace.step, rect), y: rect.maxY + 12)
            }
            Text("선포·축제").font(.dense(.caption2)).foregroundStyle(.secondary)
                .position(x: rect.minX + 30, y: rect.minY - 10)
            Text("고백·묵상").font(.dense(.caption2)).foregroundStyle(.secondary)
                .position(x: rect.minX + 30, y: rect.maxY - 10)
        }
    }

    private func x(_ step: Int, _ rect: CGRect) -> CGFloat {
        rect.minX + rect.width * (0.18 + CGFloat(step) * 0.32)
    }

    /// A song with no 빠르기 sits at the left edge, one with no theme on
    /// the middle line; either way it is drawn hollow.
    private func place(_ entry: SongIndex.Entry, index: Int, in rect: CGRect) -> (at: CGPoint, known: Bool) {
        // Songs on the same spot step aside a little, in order.
        let nudge = CGFloat(index % 3 - 1) * 8
        let px = entry.tempo.map { x($0.step, rect) } ?? rect.minX + 4
        let mood = entry.mood ?? 0
        let py = rect.midY - CGFloat(mood) * rect.height / 2 * 0.9
        return (CGPoint(x: px + nudge, y: py), entry.tempo != nil && entry.mood != nil)
    }
}
