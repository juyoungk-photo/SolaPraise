//
//  SongConstellationView.swift
//  SolaPraise
//
//  One song in the middle and the songs it connects to round it: sung
//  beside it, good to sing after it, about the same thing, in the same
//  key. Tapping one puts it in the middle — following the lines from song
//  to song is how a 콘티 gets found, one 「다음 곡」 at a time.
//
//  WHY: a list says what there is; a 콘티 is made of what goes together.
//  The team's own history (함께 불린 곡) is the strongest line and comes
//  first; the rest are reasons a leader would give — 같은 키, 4도 위, 감사.
//
//  The themes the app read are suggestions until the leader saves them as
//  the song's 태그 on the 곡 목록 — from here, with one button.
//

import SwiftUI

struct SongConstellationView: View {
    let start: String

    @ObservedObject private var store = SongIndexStore.shared
    @ObservedObject private var draft = SongDraft.shared
    @ObservedObject private var library = SongLibraryStore.shared
    @EnvironmentObject private var team: TeamStore
    @EnvironmentObject private var auth: GoogleAuthManager
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// The songs walked through, the one in the middle last.
    @State private var trail: [String] = []
    @State private var editing: SongLibrary.Song?
    @State private var adding = false
    @State private var showsFlow = false
    /// A catalog song the index does not have, opened from a catalog link.
    @State private var catalogSong: String?

    private var centre: String { trail.last ?? start }

    var body: some View {
        NavigationStack {
            Group {
                if let entry = store.built.entry(centre) {
                    content(entry)
                } else {
                    ContentUnavailableView("곡을 찾지 못했습니다", systemImage: "music.note",
                                           description: Text("곡 목록이나 영상이 바뀌었을 수 있습니다."))
                }
            }
            .navigationTitle(store.built.entry(centre)?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if trail.count > 1 {
                        Button { trail.removeLast() } label: { Label("이전 곡", systemImage: "chevron.backward") }
                    } else {
                        Button("닫기") { dismiss() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showsFlow = true } label: {
                        Label("콘티 후보 \(draft.titles.count)", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            .labelStyle(.titleAndIcon)
                    }
                    .disabled(draft.titles.isEmpty)
                }
            }
            .sheet(item: $editing) { song in
                SongLibraryEditSheet(library: library, original: song,
                                     proposing: store.built.entry(centre)?.suggestedThemes ?? [])
            }
            .sheet(isPresented: $showsFlow) { SongFlowView() }
            .sheet(isPresented: Binding(get: { catalogSong != nil }, set: { if !$0 { catalogSong = nil } })) {
                SongCatalogSheet(title: catalogSong ?? "") { video, title in
                    host.play(queue: [store.playable(video, title: title)], startIndex: 0, purpose: .worship)
                }
            }
        }
        .onAppear { if trail.isEmpty { trail = [start] } }
    }

    // MARK: - Content

    private func content(_ entry: SongIndex.Entry) -> some View {
        let groups = SongIndex.Built.Relation.allCases.map { relation in
            (relation, store.built.neighbours(of: entry.id, by: relation, limit: 12))
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SongStarMap(centre: entry, rings: groups.map { ($0.0, Array($0.1.prefix(3))) }) { picked in
                    trail.append(picked)
                }
                .frame(height: sizeClass == .regular ? 400 : 300)
                .padding(.horizontal, 8)

                facts(entry)
                actions(entry)
                // A song the team knows under another title opens here, in
                // its 별자리; one it does not, on a sheet of the catalog's.
                SongCatalogPanel(title: entry.title, songID: entry.catalogID, onOpen: { song in
                    if let other = store.built.entry(catalog: song.id) ?? store.built.entry(titled: song.title) {
                        trail.append(other.id)
                    } else {
                        catalogSong = song.title
                    }
                }, onPlay: { video, title in
                    host.play(queue: [store.playable(video, title: title)], startIndex: 0, purpose: .worship)
                })

                ForEach(groups, id: \.0) { relation, list in
                    if !list.isEmpty { section(relation, list) }
                }
                if groups.allSatisfy({ $0.1.isEmpty }) {
                    Text("아직 이 곡과 이어진 곡이 없습니다. 곡 목록에 원키·빠르기·태그를 적거나 예배 순서에 넣으면 연결이 생깁니다.")
                        .font(.dense(.footnote))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func facts(_ entry: SongIndex.Entry) -> some View {
        let now = Date()
        return VStack(alignment: .leading, spacing: 8) {
            ChipFlow(spacing: 6) {
                // Every key said of it, with who said it: the first is the
                // one it is chosen by.
                ForEach(Array(entry.keys.enumerated()), id: \.offset) { i, said in
                    SongTag(text: "\(said.source.label) \(said.key.name)", tint: i == 0 ? .accentColor : .secondary)
                }
                if let pace = entry.tempo { SongTag(text: pace.rawValue, tint: pace.tint) }
                ForEach(entry.slots.sorted { $0.rawValue < $1.rawValue }) { SongTag(text: $0.rawValue) }
            }
            if !entry.themes.isEmpty || !entry.otherTags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(entry.confirmedThemes, id: \.self) { SongTag(text: $0, tint: .primary) }
                    ForEach(entry.otherTags, id: \.self) { SongTag(text: $0, tint: .primary) }
                    ForEach(entry.suggestedThemes, id: \.self) { SongTag(text: $0, suggested: true, tint: .primary) }
                    if !entry.suggestedThemes.isEmpty {
                        Text("점선은 제안")
                            .font(.dense(.caption2))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Text(history(entry, now: now))
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
    }

    private func history(_ entry: SongIndex.Entry, now: Date) -> String {
        var parts: [String] = []
        let times = entry.timesSung(before: now)
        if times > 0, let last = entry.lastSung(before: now) {
            parts.append("\(times)번 부름 · 마지막 \(SongWhen.since(last, now: now))")
        } else {
            parts.append("아직 안 부름")
        }
        if entry.isComing(after: now) { parts.append("곧 부를 예정") }
        if !entry.artist.isEmpty { parts.append(entry.artist) }
        parts.append("영상 \(entry.videos.count)개")
        return parts.joined(separator: " · ")
    }

    private func actions(_ entry: SongIndex.Entry) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let video = entry.videos.first {
                    Button {
                        host.play(queue: [store.playable(video, title: entry.title)], startIndex: 0, purpose: .worship)
                    } label: { Label("듣기", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                }
                Button { draft.toggle(entry.title) } label: {
                    Label(draft.contains(entry.title) ? "후보에서 빼기" : "콘티 후보에 담기",
                          systemImage: draft.contains(entry.title) ? "checkmark.circle.fill" : "plus.circle")
                }
                .buttonStyle(.bordered)
                AddToServiceMenu(title: entry.title, videoId: entry.videos.first, key: entry.key?.name) {
                    Label("예배에 넣기", systemImage: "calendar.badge.plus")
                }
                .buttonStyle(.bordered)
                libraryButton(entry)
            }
            .font(.dense(.subheadline))
            .padding(.horizontal, 16)
        }
    }

    /// The leader's word: 원키 · 빠르기 · 태그 on the 곡 목록, the suggested
    /// themes already in the tag field to keep or delete.
    @ViewBuilder
    private func libraryButton(_ entry: SongIndex.Entry) -> some View {
        if let row = entry.libraryRow, let song = library.songs.first(where: { $0.row == row }) {
            Button { editing = song } label: {
                Label(entry.suggestedThemes.isEmpty ? "원키·빠르기·태그" : "주제 확정",
                      systemImage: "checkmark.seal")
            }
            .buttonStyle(.bordered)
        } else if library.isConnected {
            Button {
                Task { await addToLibrary(entry) }
            } label: {
                Label(adding ? "넣는 중…" : "곡 목록에 넣기", systemImage: "text.badge.plus")
            }
            .buttonStyle(.bordered)
            .disabled(adding)
        }
    }

    private func addToLibrary(_ entry: SongIndex.Entry) async {
        adding = true
        defer { adding = false }
        let by = team.lastActingEmail.flatMap { team.rosterName(for: $0) } ?? auth.email ?? ""
        let video = entry.videos.first.map { "https://youtu.be/\($0)" } ?? ""
        guard let done = await library.add([.init(title: entry.title, key: entry.key?.name ?? "", video: video)], by: by)
        else { return }
        Toast.shared.show(done)
        // Straight on to its 원키 · 빠르기 · 태그, the themes proposed.
        if let song = library.songs.first(where: { PlanSongTitle.sameSong($0.title, entry.title) }) { editing = song }
    }

    private func section(_ relation: SongIndex.Built.Relation, _ list: [SongIndex.Built.Neighbour]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(relation.tint).frame(width: 8, height: 8)
                Text(relation.rawValue).font(.dense(.headline))
            }
            .padding(.horizontal, 16)
            ForEach(list) { neighbour in
                HStack(spacing: 10) {
                    Button { trail.append(neighbour.entry.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(neighbour.entry.title)
                                .font(.dense(.subheadline))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                if let key = neighbour.entry.key { SongTag(text: key.name) }
                                if let pace = neighbour.entry.tempo { SongTag(text: pace.rawValue, tint: pace.tint) }
                                Text(neighbour.reasons.joined(separator: " · "))
                                    .font(.dense(.caption2))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { draft.toggle(neighbour.entry.title) } label: {
                        Image(systemName: draft.contains(neighbour.entry.title) ? "checkmark.circle.fill" : "plus.circle")
                            .font(.title3)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityLabel(draft.contains(neighbour.entry.title) ? "후보에서 빼기" : "콘티 후보에 담기")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
    }
}

extension SongIndex.Built.Relation {
    var tint: Color {
        switch self {
        case .together: return .accentColor
        case .next:     return .green
        case .theme:    return .purple
        case .key:      return .teal
        }
    }
}

/// The song in the middle, its closest neighbours round it, a line to each
/// in the colour of what connects them.
struct SongStarMap: View {
    let centre: SongIndex.Entry
    let rings: [(SongIndex.Built.Relation, [SongIndex.Built.Neighbour])]
    let onPick: (String) -> Void

    private struct Node: Identifiable {
        let entry: SongIndex.Entry
        let relation: SongIndex.Built.Relation
        let angle: Double
        var id: String { entry.id + relation.rawValue }
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            // An ellipse that fills the frame: a node's label is wider than
            // tall, so the ring is too.
            let radius = CGSize(width: size.width / 2 - 60, height: size.height / 2 - 26)
            let nodes = layout()
            ZStack {
                ForEach(nodes) { node in
                    let point = position(node, mid: mid, radius: radius)
                    Path { path in path.move(to: mid); path.addLine(to: point) }
                        .stroke(node.relation.tint.opacity(0.45), lineWidth: 1.5)
                }
                ForEach(nodes) { node in
                    let point = position(node, mid: mid, radius: radius)
                    Button { onPick(node.entry.id) } label: {
                        Text(node.entry.title)
                            .font(.dense(.caption))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: 110)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(node.relation.tint, lineWidth: 1.2))
                    }
                    .buttonStyle(.plain)
                    .position(point)
                }
                VStack(spacing: 3) {
                    Text(centre.title)
                        .font(.dense(.subheadline).weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if let key = centre.key { Text(key.name).font(.dense(.caption2)).foregroundStyle(.secondary) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: 130)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor))
                .position(mid)
            }
            .overlay(alignment: .bottomLeading) { legend }
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach(SongIndex.Built.Relation.allCases) { relation in
                HStack(spacing: 3) {
                    Circle().fill(relation.tint).frame(width: 6, height: 6)
                    Text(relation.rawValue).font(.dense(.caption2)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(6)
    }

    /// Each relation its own arc of the ring, a song appearing once — on
    /// the arc of its strongest connection.
    private func layout() -> [Node] {
        var seen = Set<String>()
        var picked: [(SongIndex.Entry, SongIndex.Built.Relation)] = []
        for (relation, list) in rings {
            for neighbour in list where seen.insert(neighbour.entry.id).inserted {
                picked.append((neighbour.entry, relation))
            }
        }
        guard !picked.isEmpty else { return [] }
        return picked.enumerated().map { index, item in
            Node(entry: item.0, relation: item.1,
                 angle: -Double.pi / 2 + Double(index) / Double(picked.count) * 2 * Double.pi)
        }
    }

    private func position(_ node: Node, mid: CGPoint, radius: CGSize) -> CGPoint {
        CGPoint(x: mid.x + cos(node.angle) * radius.width, y: mid.y + sin(node.angle) * radius.height)
    }
}
