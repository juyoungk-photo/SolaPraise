//
//  SongConstellationView.swift
//  SolaPraise
//
//  A song's page: what is known of it, and what to sing after it — each
//  suggestion with its reason in words, the strongest reasons first:
//  ① the team sang it next, ② another team did, in a set list or a
//  medley, ③ its key leads on and the two have something in common. Then
//  the sets it was sung in, drawn as the line they were sung in; then what
//  the catalog knows of it; then other ways to look further — same theme,
//  same key, same composer, album, original or passage.
//
//  WHY: the page was a ring of titles round a coloured card, lines like a
//  slide diagram; 「이어 부르기 좋은 곡」 named no reason, and with little
//  team history most of it was the key alone (user, 2026-11-19). A leader
//  choosing the next song wants to know why — 「어노인팅이 이 곡 다음에
//  불렀다」, 「G → A 온음 위」 — and a suggestion with no reason is not
//  shown at all.
//
//  Tapping a song walks on to its page (the trail goes back). Everything
//  it opens is pushed on its own stack — 흐름, a catalog song — so no
//  window opens over another; only the 원키·빠르기·태그 form is a sheet.
//
//  iPad: two columns, what to sing next beside where it was sung and what
//  is known of it. iPhone: one column, the same sections in that order.
//

import SwiftUI

struct SongConstellationView: View {
    let start: String
    /// Pushed onto another view's stack (곡 지도, 콘티 흐름) rather than
    /// a sheet of its own.
    var standalone = true

    @ObservedObject private var store = SongIndexStore.shared
    @ObservedObject private var draft = SongDraft.shared
    @ObservedObject private var notes = SongNoteStore.shared
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// The songs walked through, the one shown last.
    @State private var trail: [String] = []
    @State private var editing: SongNote?
    @State private var showsFlow = false
    /// A catalog song the index does not have, opened from a link.
    @State private var catalogSong: CatalogPick?
    /// The 「더 둘러보기」 list open, if any.
    @State private var browsing: String?

    struct CatalogPick: Hashable { let id: String; let title: String }

    private var current: String { trail.last ?? start }

    var body: some View {
        if standalone {
            NavigationStack { page }
        } else {
            page
        }
    }

    private var page: some View {
        Group {
            if let entry = store.built.entry(current) {
                content(entry)
            } else {
                ContentUnavailableView("곡을 찾지 못했습니다", systemImage: "music.note",
                                       description: Text("예배 순서나 영상이 바뀌었을 수 있습니다."))
            }
        }
        .navigationTitle(store.built.entry(current)?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if trail.count > 1 {
                    Button { trail.removeLast(); browsing = nil } label: { Label("이전 곡", systemImage: "chevron.backward") }
                } else if standalone {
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
        .sheet(item: $editing) { note in
            let entry = store.built.entry(current)
            SongNoteSheet(note: note, proposing: entry?.suggestedThemes ?? [], known: entry?.keys ?? [])
        }
        .navigationDestination(isPresented: $showsFlow) { SongFlowView(standalone: false) }
        .navigationDestination(item: $catalogSong) { pick in
            SongCatalogSheet(title: pick.title, songID: pick.id, standalone: false) { video, title in
                host.play(queue: [store.playable(video, title: title)], startIndex: 0, purpose: .worship)
            }
        }
        .onAppear {
            if trail.isEmpty { trail = [start] }
            #if DEBUG
            if DebugHarness.args.contains("-uiTestNote"), let entry = store.built.entry(start) {
                editing = notes.note(for: entry.title) ?? SongNote(title: entry.title)
            }
            #endif
        }
    }

    private func open(_ id: String) {
        trail.append(id)
        browsing = nil
    }

    // MARK: - Layout

    @ViewBuilder
    private func content(_ entry: SongIndex.Entry) -> some View {
        let next = store.built.nextSongs(after: entry.id)
        ScrollView {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 20) {
                        header(entry)
                        nextSection(entry, next)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 20) {
                        flowSection(entry)
                        catalogSection(entry)
                        browseSection(entry)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.vertical, 16)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    header(entry)
                    nextSection(entry, next)
                    flowSection(entry)
                    catalogSection(entry)
                    browseSection(entry)
                }
                .padding(.vertical, 16)
            }
        }
    }

    private func sectionTitle(_ text: String, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.dense(.headline))
            if let note {
                Text(note).font(.dense(.caption)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - The song

    private func header(_ entry: SongIndex.Entry) -> some View {
        let now = Date()
        return VStack(alignment: .leading, spacing: 10) {
            ChipFlow(spacing: 6) {
                // Every key said of it and where from, the one chosen by first.
                ForEach(Array(entry.keys.enumerated()), id: \.offset) { i, said in
                    SongTag(text: "\(said.key.name) 키 · \(said.source.phrase)", tint: i == 0 ? .accentColor : .secondary)
                }
                if let hymn = entry.hymn { SongTag(text: "찬송가 \(hymn)장") }
                if let pace = entry.tempo { SongTag(text: pace.rawValue, tint: pace.tint) }
                ForEach(entry.slots.sorted { $0.rawValue < $1.rawValue }) { SongTag(text: $0.rawValue) }
                ForEach(entry.confirmedThemes, id: \.self) { SongTag(text: $0, tint: .primary) }
                ForEach(entry.otherTags, id: \.self) { SongTag(text: $0, tint: .primary) }
                ForEach(entry.suggestedThemes, id: \.self) { SongTag(text: $0, suggested: true, tint: .primary) }
            }
            Text(history(entry, now: now))
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
            actions(entry)
        }
        .padding(.horizontal, 16)
    }

    private func history(_ entry: SongIndex.Entry, now: Date) -> String {
        var parts: [String] = []
        let times = entry.timesSung(before: now)
        if times > 0, let last = entry.lastSung(before: now) {
            parts.append("팀이 \(times)번 부름 · 마지막 \(SongWhen.since(last, now: now))")
        } else {
            parts.append("팀은 아직 안 부름")
        }
        if entry.isComing(after: now) { parts.append("곧 부를 예정") }
        if !entry.videos.isEmpty { parts.append("영상 \(entry.videos.count)개") }
        if !entry.suggestedThemes.isEmpty { parts.append("점선은 제안") }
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
                // The leader's word: 원키 · 빠르기 · 태그, kept on this device,
                // the suggested themes already in the tag field.
                Button { editing = notes.note(for: entry.title) ?? SongNote(title: entry.title) } label: {
                    Label(entry.suggestedThemes.isEmpty ? "원키·빠르기·태그" : "주제 확정", systemImage: "checkmark.seal")
                }
                .buttonStyle(.bordered)
            }
            .font(.dense(.subheadline))
        }
    }

    // MARK: - What to sing next

    private typealias NextGroups = (team: [SongIndex.Built.Next], elsewhere: [SongIndex.Built.Next], fit: [SongIndex.Built.Next])

    private func nextSection(_ entry: SongIndex.Entry, _ next: NextGroups) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("이 곡 다음에", "근거가 강한 것부터")
            nextGroup("우리 팀이 이어 부른 곡", "person.3", next.team,
                      empty: "우리 팀 예배 순서에 이 곡 다음 곡이 아직 없습니다. 순서가 쌓이면 맨 위에 나옵니다.")
            nextGroup("다른 찬양팀이 이어 부른 곡", "music.mic", next.elsewhere,
                      empty: "영상 세트리스트나 메들리에서 이 곡 다음 곡을 아직 찾지 못했습니다.")
            nextGroup("키와 흐름이 맞는 곡", "music.note", next.fit,
                      empty: entry.key == nil ? "이 곡의 키를 몰라 이어지는 곡을 고를 수 없습니다. 「원키·빠르기·태그」에서 정하면 나옵니다."
                                              : "키가 이어지면서 주제나 빠르기가 같은 곡이 아직 없습니다.")
        }
    }

    private func nextGroup(_ title: String, _ symbol: String, _ list: [SongIndex.Built.Next], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.dense(.subheadline).weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            if list.isEmpty {
                Text(empty)
                    .font(.dense(.caption))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
            } else {
                VStack(spacing: 6) {
                    ForEach(list) { nextRow($0) }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func nextRow(_ next: SongIndex.Built.Next) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { open(next.entry.id) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(next.entry.title)
                            .font(.dense(.subheadline).weight(.medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let key = next.to ?? next.entry.key {
                            Text(key.name).font(.dense(.caption)).foregroundStyle(.secondary)
                        }
                    }
                    if !next.evidence.isEmpty {
                        Text(next.evidence)
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    ChipFlow(spacing: 5) {
                        if let move = next.move, let from = next.from, let to = next.to {
                            SongTag(text: "\(from.name) → \(to.name) \(Self.saying(move))",
                                    tint: move.ease == 0 ? .orange : .green)
                        }
                        ForEach(next.shared, id: \.self) { SongTag(text: $0) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { draft.toggle(next.entry.title) } label: {
                Image(systemName: draft.contains(next.entry.title) ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityLabel(draft.contains(next.entry.title) ? "후보에서 빼기" : "콘티 후보에 담기")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }

    /// 「온음 위, 전조 쉬움」 — the step and what it asks of the band.
    static func saying(_ move: KeyMove) -> String {
        switch move.ease {
        case 2: return move.label
        case 1: return "\(move.label), 전조 쉬움"
        default: return "\(move.label), 간주로 이어야"
        }
    }

    // MARK: - Where it was sung

    @ViewBuilder
    private func flowSection(_ entry: SongIndex.Entry) -> some View {
        let flows = store.built.flows(around: entry.id)
        if !flows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("이 곡이 들어간 흐름", "다른 찬양팀이 실제로 부른 순서")
                ForEach(Array(flows.enumerated()), id: \.offset) { _, flow in
                    VStack(alignment: .leading, spacing: 5) {
                        ChipFlow(spacing: 4) {
                            // The arrow travels with the song it leads to, so a
                            // wrapped line never ends on an arrow.
                            ForEach(Array(flow.songs.enumerated()), id: \.offset) { i, sung in
                                HStack(spacing: 4) {
                                    if i > 0 {
                                        Image(systemName: "arrow.right")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    flowStop(sung, isHere: sung.id == entry.id)
                                }
                            }
                        }
                        Text(SongIndex.Built.said(flow.set))
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func flowStop(_ sung: (id: String, key: SongKey?), isHere: Bool) -> some View {
        let title = store.built.entry(sung.id)?.title ?? sung.id
        let label = sung.key.map { "\(title) · \($0.name)" } ?? title
        return Button { if !isHere { open(sung.id) } } label: {
            Text(label)
                .font(.dense(.caption))
                .lineLimit(1)
                .foregroundStyle(isHere ? Color.accentColor : Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(isHere ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .disabled(isHere)
    }

    // MARK: - What the catalog knows

    private func catalogSection(_ entry: SongIndex.Entry) -> some View {
        SongCatalogPanel(title: entry.title, songID: entry.catalogID, onPlay: { video, title in
            host.play(queue: [store.playable(video, title: title)], startIndex: 0, purpose: .worship)
        }, showsLinks: false, heading: "곡 정보")
    }

    // MARK: - Looking further

    private struct Shelf {
        let name: String
        let rows: [(title: String, note: String, open: () -> Void)]
    }

    /// Same theme, same key, and the catalog's ways — one composer, one
    /// album, one original, one passage, one medley — each a chip that
    /// opens its list.
    private func shelves(_ entry: SongIndex.Entry) -> [Shelf] {
        var out: [Shelf] = []
        let built = store.built
        for (relation, name) in [(SongIndex.Built.Relation.theme, "같은 주제"), (.key, "같은 키")] {
            let list = built.neighbours(of: entry.id, by: relation, limit: 12)
            if !list.isEmpty {
                out.append(Shelf(name: name, rows: list.map { n in
                    (n.entry.title, n.reasons.joined(separator: " · "), { open(n.entry.id) })
                }))
            }
        }
        if let catalog = SongCatalog.bundled,
           let song = entry.catalogID.flatMap(catalog.song) ?? catalog.match(entry.title)?.song {
            let related = catalog.related(to: song, limit: 30)
            for link in SongCatalog.Link.allCases {
                let list = related.filter { $0.link == link }
                guard !list.isEmpty else { continue }
                out.append(Shelf(name: link.rawValue, rows: list.map { item in
                    (item.song.title, item.reason, {
                        if let other = built.entry(catalog: item.song.id) ?? built.entry(titled: item.song.title) {
                            open(other.id)
                        } else {
                            catalogSong = CatalogPick(id: item.song.id, title: item.song.title)
                        }
                    })
                }))
            }
        }
        return out
    }

    @ViewBuilder
    private func browseSection(_ entry: SongIndex.Entry) -> some View {
        let all = shelves(entry)
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("더 둘러보기")
                ChipFlow(spacing: 6) {
                    ForEach(all, id: \.name) { shelf in
                        let on = browsing == shelf.name
                        Button { browsing = on ? nil : shelf.name } label: {
                            Text("\(shelf.name) \(shelf.rows.count)")
                                .font(.dense(.caption).weight(.medium))
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(on ? Color.accentColor : Color(.secondarySystemBackground)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
                if let shelf = all.first(where: { $0.name == browsing }) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shelf.rows.enumerated()), id: \.offset) { _, row in
                            Button(action: row.open) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(row.title)
                                        .font(.dense(.subheadline))
                                        .foregroundStyle(Color.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(row.note)
                                        .font(.dense(.caption))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }
}
