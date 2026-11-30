//
//  SongPageView.swift
//  SolaPraise
//
//  A song's page, and a walk from it. Six ways on, side by side — sung
//  after it, sung before it, in the same worship, the same confession, by
//  the same hands, carried on by the sound — each song with its reason in
//  words. None is 「the」 next song: a leader wanders, and the songs walked
//  through stay at the top with how each step was taken, to keep as 후보
//  or to listen to, a 콘티 or not (user, 2026-11-19).
//
//  Above the ways, the song in the flow it is sung in: what came before
//  it on the left, what came after on the right, lines running through it
//  (SongFlowLanes). The reasons come from the team's 순서, other teams' set
//  lists and medleys, the themes, the keys, and the song catalog.
//
//  Everything it opens is pushed on its own stack — 흐름, a catalog song —
//  so no window opens over another; only the 원키·빠르기·태그 form is a
//  sheet.
//
//  iPad: the four ways side by side in one row. iPhone: one column, same
//  order.
//

import SwiftUI

struct SongPageView: View {
    let start: String
    /// Pushed onto another view's stack (곡 지도, 콘티 흐름) rather than
    /// a sheet of its own.
    var standalone = true

    @ObservedObject private var store = SongIndexStore.shared
    @ObservedObject private var draft = SongDraft.shared
    @ObservedObject private var notes = SongNoteStore.shared
    @EnvironmentObject private var team: TeamStore
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeSongSheet) private var closeSheet
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// One song walked to, and the way it was reached.
    struct Stop: Equatable { let id: String; let via: String? }

    @State private var trail: [Stop] = []
    @State private var editing: SongNote?
    @State private var showsFlow = false
    @State private var catalogSong: CatalogPick?
    /// The ways shown in full rather than their first few.
    @State private var opened: Set<String> = []
    /// 「노래 연결」 open — open at first, folded if the person folds it,
    /// and kept so across songs and visits. Shut, nothing about connections
    /// is worked out.
    @AppStorage("songPage.connections.open") private var connecting = true

    struct CatalogPick: Hashable { let id: String; let title: String }

    private var current: String { trail.last?.id ?? start }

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
                    Button { back(to: trail.count - 2) } label: { Label("이전 곡", systemImage: "chevron.backward") }
                } else if standalone {
                    Button("닫기") { dismiss() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                // Words, not an icon alone: where 「담아 두기」 puts a song.
                Button { showsFlow = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tray.full")
                        Text("담아 둔 곡 \(draft.titles.count)")
                    }
                    .font(.dense(.subheadline))
                }
                .accessibilityLabel("담아 둔 곡 \(draft.titles.count)곡")
            }
        }
        .sheet(item: $editing) { note in
            let entry = store.built.entry(current)
            SongNoteSheet(note: note, proposing: entry?.proposedThemes ?? [], known: entry?.keys ?? [])
        }
        .navigationDestination(isPresented: $showsFlow) { SongFlowView(standalone: false) }
        .navigationDestination(item: $catalogSong) { pick in
            SongCatalogSheet(title: pick.title, songID: pick.id, standalone: false) { video, title in
                listen(queue: [store.playable(video, title: title)], startIndex: 0, purpose: .worship)
            }
        }
        .onAppear {
            if trail.isEmpty { trail = [Stop(id: start, via: nil)] }
            #if DEBUG
            if DebugHarness.args.contains("-uiTestNote"), let entry = store.built.entry(start) {
                editing = notes.note(for: entry.title) ?? SongNote(title: entry.title)
            }
            #endif
        }
    }

    private func walk(to id: String, via: String) {
        guard id != current else { return }
        trail.append(Stop(id: id, via: via))
        opened = []
    }

    private func back(to index: Int) {
        trail = Array(trail.prefix(index + 1))
        opened = []
    }

    // MARK: - Layout

    private func content(_ entry: SongIndex.Entry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if trail.count > 1 { walkBar }
                header(entry)
                // No play button of its own here: the page's 「듣기」 lists
                // every team's video, the catalog's among them.
                SongCatalogPanel(title: entry.title, songID: entry.catalogID, showsLinks: false, heading: "곡 정보")
                connections(entry)
            }
            .padding(.vertical, 16)
        }
    }

    // MARK: - The walk

    /// The songs walked through, each step with how it was taken — a
    /// path to keep as 후보 or to listen to, or to step back along.
    private var walkBar: some View {
        let entries = trail.compactMap { stop in store.built.entry(stop.id).map { (stop, $0) } }
        return VStack(alignment: .leading, spacing: 8) {
            Text("걸어온 길").font(.dense(.caption)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { i, item in
                        if let via = item.0.via {
                            Text(via + " →")
                                .font(.dense(.caption2))
                                .foregroundStyle(.tertiary)
                        }
                        let here = i == entries.count - 1
                        Button { back(to: i) } label: {
                            Text(item.1.title)
                                .font(.dense(.caption))
                                .lineLimit(1)
                                .foregroundStyle(here ? Color.accentColor : Color.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6)
                                    .fill(here ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground)))
                        }
                        .buttonStyle(.plain)
                        .disabled(here)
                    }
                }
            }
            HStack(spacing: 8) {
                Button {
                    for (_, song) in entries where !draft.contains(song.title) { draft.toggle(song.title) }
                    Toast.shared.show("\(entries.count)곡을 담아 두었습니다")
                } label: { Label("이 길을 담기", systemImage: "tray.and.arrow.down") }
                let queue = store.queue(entries.map(\.1))
                if !queue.isEmpty {
                    Button {
                        listen(queue: queue, startIndex: 0, purpose: .worship, curated: true)
                    } label: { Label("이 길로 듣기", systemImage: "play.fill") }
                }
            }
            .buttonStyle(.bordered)
            .font(.dense(.caption))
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
                ForEach(entry.hymnThemes, id: \.self) { SongTag(text: "\($0) · 찬송가", tint: .primary) }
                // Read of it, not said by anyone: dashed, with how it came.
                ForEach(entry.readThemes, id: \.self) {
                    SongTag(text: "\($0) · \(entry.readHow?.mark ?? "AI")", suggested: true, tint: .primary)
                }
                ForEach(entry.otherTags, id: \.self) { SongTag(text: $0, tint: .primary) }
                ForEach(entry.suggestedThemes, id: \.self) { SongTag(text: $0, suggested: true, tint: .primary) }
                // Lent by songs of the same passage: said with the passage.
                ForEach(entry.passageThemes, id: \.theme) {
                    SongTag(text: "\($0.theme) · \($0.passage)", suggested: true, tint: .primary)
                }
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
        if !entry.unconfirmedThemes.isEmpty {
            var how = entry.passageThemes.isEmpty ? "점선은 제안" : "점선은 제안 · 말씀은 같은 절의 곡에서"
            if let reading = entry.readHow, !entry.readThemes.isEmpty {
                how += reading == .lyrics ? " · 가사는 AI가 가사를 읽고" : " · AI는 가사 없이 아는 곡이어서"
            }
            parts.append(how)
        }
        return parts.joined(separator: " · ")
    }

    private func actions(_ entry: SongIndex.Entry) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                listen(entry)
                Button { draft.toggle(entry.title) } label: {
                    Label(draft.contains(entry.title) ? "담아 둔 곡에서 빼기" : "담아 두기",
                          systemImage: draft.contains(entry.title) ? "checkmark.circle.fill" : "tray.and.arrow.down")
                }
                .buttonStyle(.bordered)
                AddToServiceMenu(title: entry.title, videoId: entry.videos.first, key: entry.key?.name) {
                    Label("예배에 넣기", systemImage: "calendar.badge.plus")
                }
                .buttonStyle(.bordered)
                // The team's word: 원키 · 빠르기 · 태그, saved to its 곡 정보,
                // the suggested themes already in the tag field. Only for
                // the signed up, as the sheet is theirs to write.
                if team.isSignedUpMember {
                    Button { editing = notes.note(for: entry.title) ?? SongNote(title: entry.title) } label: {
                        Label(entry.proposedThemes.isEmpty ? "원키·빠르기·태그" : "주제 확정", systemImage: "checkmark.seal")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .font(.dense(.subheadline))
            // A label never breaks onto a second line; the row scrolls.
            .lineLimit(1)
            .fixedSize()
        }
    }

    // MARK: - Listening

    /// Played on the player — the sheet closed first, as the player is
    /// under it (user, 2026-11-19: 「바로 플레이어로」).
    private func listen(queue: [PlayableVideo], startIndex: Int, purpose: Purpose, curated: Bool = false) {
        guard !queue.isEmpty else { return }
        host.play(queue: queue, startIndex: startIndex, purpose: purpose, curated: curated)
        // After the 듣기 menu has gone: a sheet asked to close while its
        // menu is still closing stays up (seen on iPad).
        let close = closeSheet ?? dismiss
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            close()
        }
    }

    @ViewBuilder
    private func listen(_ entry: SongIndex.Entry) -> some View {
        let all = store.versions(entry)
        // Whichever is picked, every version goes to the player as one
        // queue starting there — the next team's is a swipe away (user,
        // 2026-11-19).
        let play = { (version: SongVersion) in
            listen(queue: all.map { store.playable($0.id, title: entry.title) },
                   startIndex: all.firstIndex { $0.id == version.id } ?? 0, purpose: .worship, curated: true)
        }
        if all.count == 1, let only = all.first {
            Button { play(only) } label: { Label("듣기 · \(only.label)", systemImage: "play.fill") }
                .buttonStyle(.bordered)
                .fontWeight(.semibold)
        } else if !all.isEmpty {
            Menu {
                Section("어느 팀의 영상으로 들을까요") {
                    ForEach(all) { version in
                        Button(version.label) { play(version) }
                    }
                }
            } label: {
                Label("듣기 · \(all.count)개", systemImage: "play.fill")
            }
            // Like the buttons beside it, only bolder: filled in the
            // accent, its words were hard to read (user, 2026-11-20).
            .buttonStyle(.bordered)
            .fontWeight(.semibold)
        }
    }

    // MARK: - 노래 연결: opened on asking

    /// The song first; how it connects to others is one step further —
    /// a section opened on a tap (user, 2026-11-19).
    @ViewBuilder
    private func connections(_ entry: SongIndex.Entry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { connecting.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("노래 연결").font(.dense(.headline))
                        Text("콘티에서 함께 부른 곡, 같은 주제·말씀, 같은 작곡가·앨범·원곡, 키로 이어지는 곡")
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(connecting ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .accessibilityHint(connecting ? "접기" : "펼치기")
            if connecting {
                lanes(entry)
                ways(entry)
            }
        }
    }

    // MARK: - In the flow

    @ViewBuilder
    private func lanes(_ entry: SongIndex.Entry) -> some View {
        let built = store.built
        // One song under two spellings is one lane, and never this song.
        var seen: [SongIndex.Entry] = [entry]
        let once = { (steps: [SongIndex.Built.Step]) in
            steps.filter { step in
                guard !seen.contains(where: { Self.same($0, step.entry) }) else { return false }
                seen.append(step.entry)
                return true
            }.prefix(4)
        }
        let before = Array(once(built.steps(.before, from: entry.id, limit: 8)))
        let after = Array(once(built.steps(.after, from: entry.id, limit: 8)))
        if !before.isEmpty || !after.isEmpty {
            let lane = { (step: SongIndex.Built.Step) in
                SongFlowLanes.Lane(id: step.entry.id, title: step.entry.title, key: step.entry.key, weight: step.weight)
            }
            SongFlowLanes(title: entry.title, key: entry.key, before: before.map(lane), after: after.map(lane)) { picked, wasBefore in
                walk(to: picked.id, via: wasBefore ? "앞에 부른" : "뒤에 이어")
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Six ways on

    /// A song one way on: the index's, or the catalog's alone.
    private struct Way: Identifiable {
        let id: String
        let title: String
        let why: String
        let key: SongKey?
        let entryID: String?
        let catalogID: String?
    }

    private func ways(_ direction: SongIndex.Built.Direction, of entry: SongIndex.Entry) -> [Way] {
        let built = store.built
        var out: [Way] = built.steps(direction, from: entry.id).map {
            Way(id: $0.entry.id, title: $0.entry.title, why: $0.why, key: $0.entry.key, entryID: $0.entry.id, catalogID: nil)
        }
        // The catalog's: one composer, album, original, medley; a passage.
        guard direction == .hands || direction == .confession, let catalog = SongCatalog.bundled,
              let song = entry.catalogID.flatMap(catalog.song) ?? catalog.match(entry.title)?.song else { return out }
        let links: [SongCatalog.Link] = direction == .hands ? [.medley, .original, .composer, .album] : [.scripture]
        for item in catalog.related(to: song, limit: 30) where links.contains(item.link) {
            let known = built.entry(catalog: item.song.id) ?? built.entry(titled: item.song.title)
            let id = known?.id ?? "catalog:" + item.song.id
            guard !out.contains(where: { $0.id == id }) else { continue }
            let why = item.reason.isEmpty ? item.link.rawValue : "\(item.link.rawValue) · \(item.reason)"
            out.append(Way(id: id, title: known?.title ?? item.song.title, why: why,
                           key: known?.key ?? catalog.lentKey(item.song).flatMap(SongKey.init),
                           entryID: known?.id, catalogID: known == nil ? item.song.id : nil))
        }
        return out
    }

    /// The four ways, each song in one only — the first that has it, the
    /// strongest reason — and one song under two spellings once: two
    /// titles the catalog knows as one song are one row.
    private func groups(_ entry: SongIndex.Entry) -> [(direction: SongIndex.Built.Direction, ways: [Way])] {
        var seen: [(id: String, catalog: String?, title: String, key: SongKey?)] =
            [(entry.id, entry.catalogID, entry.title, entry.key)]
        let built = store.built
        return SongIndex.Built.Direction.shown.map { direction in
            let list = ways(direction, of: entry).filter { way in
                let song = way.catalogID ?? way.entryID.flatMap { built.entry($0)?.catalogID }
                let met = seen.contains { other in
                    other.id == way.id || (song != nil && other.catalog == song)
                        || SongIndex.sameSong(other.title, other.key, way.title, way.key)
                }
                guard !met else { return false }
                seen.append((way.id, song, way.title, way.key))
                return true
            }
            return (direction, list)
        }
    }

    private static func same(_ a: SongIndex.Entry, _ b: SongIndex.Entry) -> Bool {
        a.id == b.id || (a.catalogID != nil && a.catalogID == b.catalogID)
            || SongIndex.sameSong(a.title, a.key, b.title, b.key)
    }

    private func ways(_ entry: SongIndex.Entry) -> some View {
        // iPad: one row of four (user, 2026-11-20); iPhone: one column.
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
                            count: sizeClass == .regular ? SongIndex.Built.Direction.shown.count : 1)
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(groups(entry), id: \.direction) { group in
                    wayCard(group.direction, group.ways, entry: entry)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func wayCard(_ direction: SongIndex.Built.Direction, _ list: [Way], entry: SongIndex.Entry) -> some View {
        let full = opened.contains(direction.rawValue)
        return VStack(alignment: .leading, spacing: 6) {
            Label(direction.rawValue, systemImage: direction.symbol)
                .font(.dense(.subheadline).weight(.medium))
            if list.isEmpty {
                Text(Self.empty(direction, entry))
                    .font(.dense(.caption))
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(full ? list : Array(list.prefix(3))) { way in
                    Button {
                        if let id = way.entryID {
                            walk(to: id, via: direction.rawValue)
                        } else if let id = way.catalogID {
                            catalogSong = CatalogPick(id: id, title: way.title)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(way.title)
                                    .font(.dense(.subheadline))
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let key = way.key {
                                    Text(key.name).font(.dense(.caption2)).foregroundStyle(.secondary)
                                }
                            }
                            Text(way.why)
                                .font(.dense(.caption2))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if list.count > 3 {
                    Button(full ? "접기" : "\(list.count - 3)곡 더") {
                        if full { opened.remove(direction.rawValue) } else { opened.insert(direction.rawValue) }
                    }
                    .font(.dense(.caption))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }

    /// Why a way is empty, and what would fill it.
    static func empty(_ direction: SongIndex.Built.Direction, _ entry: SongIndex.Entry) -> String {
        switch direction {
        case .after, .before, .together, .sungWith:
            return "우리 순서나 다른 팀 세트에서 이 곡과 함께 부른 곡을 아직 찾지 못했습니다."
        case .confession: return "주제나 말씀이 같은 곡이 아직 없습니다. 「원키·빠르기·태그」에서 주제를 정하면 나옵니다."
        case .hands: return "카탈로그에 작곡가·앨범·원곡이 같은 곡이 없습니다."
        case .sound:
            return entry.key == nil ? "이 곡의 키를 몰라 키로 이어지는 곡을 찾을 수 없습니다."
                                    : "전조 없이 이어지거나 빠르기가 같은 곡이 아직 없습니다."
        }
    }
}

extension EnvironmentValues {
    /// Closes the sheet a song page sits in — its own, or the
    /// 담아 둔 곡 list it was pushed onto — so what it starts playing is seen:
    /// the player is under the sheet.
    @Entry var closeSongSheet: DismissAction?
}

extension View {
    /// The iPad's form sheet, sized to a width and height of its own — the
    /// system keeps it inside the screen; the iPhone's sheet is full width
    /// either way.
    @ViewBuilder
    func widerFormOnIPad(width: CGFloat = 640, height: CGFloat? = nil) -> some View {
        if #available(iOS 18.0, *) {
            frame(idealWidth: width, idealHeight: height)
                .presentationSizing(.form.fitted(horizontal: true, vertical: height != nil))
        } else {
            self
        }
    }

    /// The larger page presentation where the system has it (iOS 18); the
    /// iPhone's sheet is full width either way.
    @ViewBuilder
    func pageSizedOnIPad() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }
}
