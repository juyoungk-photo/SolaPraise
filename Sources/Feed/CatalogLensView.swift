//
//  CatalogLensView.swift
//  SolaPraise
//
//  The 찬양 tab's 「카탈로그」 lens, in place of Song Map (user,
//  2026-11-23): the whole song catalog, to keep finding songs and to lead
//  a 예배 from it.
//
//  Two ways in, one chip row:
//  • 「흐름」 — a pad between two axes picked from 시대, 분위기, 익숙함,
//    화성, 자리 (CatalogSpace). A dot on the pad is where to look; the
//    knobs below — 주제, 말씀, 키, 함께 부름, 같은 사람 — say what joins
//    one song to the next, and the flow from the dot is drawn on the pad
//    and listed with the reason for each join. Move the dot or a knob and
//    the flow changes, as a drum pad's dot changes the beat. A song in the
//    flow can be the start of another (「여기서 이어 찾기」); 「다른 흐름」
//    passes over the songs shown.
//  • The simple uses: 찬송가 (the hymnal, as its own lens shows it), each
//    songbook by number, and a worship team's albums. A songbook's and a
//    team's names come from the catalog, never from this code.
//
//  The flow is worked out when the dot is let go or a knob is set, not
//  while dragging, and the dots of every song are drawn once: the pad
//  does not redraw thousands of dots under the finger. No animation.
//
//  iPad: the pad on the left, the knobs and the flow beside it. iPhone:
//  one above the other. Same features on both.
//

import SwiftUI

struct CatalogLensView: View {
    let catalog: SongCatalog?
    let built: SongIndex.Built
    let canPlay: (SongIndex.Entry) -> Bool
    /// A video to play of a song in the space.
    let video: (CatalogSpace.Song) -> String?
    let onOpen: (SongIndex.Entry) -> Void
    let onCatalog: (SongCatalog.Song) -> Void
    /// (title, video) in order, to play one after another.
    let onPlay: ([(title: String, video: String)]) -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @ObservedObject private var draft = SongDraft.shared

    // The lens's choices are `@Kept`, not `@AppStorage`: the lens was laid
    // out again at every write to the defaults, fifty-five times through
    // one feed refresh (KeptDefault).

    /// 「flow」, 「hymns」, a book's source id, or 「teams」.
    @Kept("catalog.mode") private var mode = "all"
    @Kept("catalog.axisX") private var axisX: CatalogSpace.Axis = .era
    @Kept("catalog.axisY") private var axisY: CatalogSpace.Axis = .mood
    @Kept("catalog.dotX") private var dotX = 0.7
    @Kept("catalog.dotY") private var dotY = 0.6
    @Kept("catalog.weights") private var weightsText = "theme:0.6,scripture:0.4,key:0.6,together:0.8,people:0.3"

    @State private var space: CatalogSpace?
    @State private var spaceToken = ""
    @State private var flow: [CatalogSpace.Step] = []
    @State private var anchor: String?
    @State private var avoiding: Set<Int> = []
    @State private var dragging: CGPoint?
    @State private var weightsShown: [CatalogSpace.Link: Double] = [:]
    @State private var showsScope = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            modeChips
            if let catalog { scopeLine(catalog) }
            if catalog == nil && mode != "flow" && mode != "all" {
                Text("이 빌드에는 찬양 카탈로그가 없습니다.")
                    .font(.dense(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 16)
            } else if mode == "flow" {
                flowMode
            } else if mode == "all" {
                if let space {
                    CatalogBrowseView(space: space, video: video, onOpen: open, onFlow: startFlow, onPlay: onPlay)
                } else {
                    ProgressView().padding(.horizontal, 16)
                }
            } else if mode == "hymns", let catalog {
                HymnalView(catalog: catalog, built: built, onOpen: onOpen, onCatalog: onCatalog)
            } else if mode == "teams", let catalog {
                CatalogTeamsView(catalog: catalog, built: built, onOpen: onOpen, onCatalog: onCatalog, onPlay: onPlay)
            } else if let catalog, catalog.sources[mode]?.isBook == true {
                CatalogBookView(catalog: catalog, book: mode, built: built, video: { song in
                    video(CatalogSpace.Song(id: song.id, title: song.title, catalogID: song.id,
                                            entryID: built.entry(catalog: song.id)?.id))
                }, onOpen: onOpen, onCatalog: onCatalog, onPlay: onPlay)
            }
        }
        .onAppear(perform: rebuildIfNeeded)
        .onChange(of: token) { _, _ in rebuildIfNeeded() }
        .sheet(isPresented: $showsScope) {
            if let catalog { CatalogScopeView(catalog: catalog) }
        }
    }

    /// What the catalog holds, in a line, and the way to see it all: it is
    /// a chosen set, not every song there is.
    private func scopeLine(_ catalog: SongCatalog) -> some View {
        let books = catalog.sources.values.filter(\.isBook).count
        let hymnal = catalog.sources.values.contains { $0.isHymnal && !$0.isOlderHymnal }
        let teams = catalog.sources.values.filter(\.isDiscography).count
        let classics = catalog.sources.values.contains { $0.kind == "canon" }
        let parts = [hymnal ? "찬송가" : nil, books > 0 ? "찬양집 \(books)권" : nil, teams > 0 ? "워십팀 \(teams)곳" : nil,
                     classics ? "경배와 찬양 고전" : nil]
            .compactMap { $0 }
        return Button { showsScope = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                Text("\(catalog.songs.count.formatted())곡 · " + parts.joined(separator: " · ") + " — 담긴 것 보기")
            }
            .font(.dense(.caption))
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    // MARK: - Modes

    private var books: [(id: String, name: String, count: Int)] {
        guard let catalog else { return [] }
        // A book to leaf through by its numbers: a set of charts with none
        // (their numbers come from the book's index) is not one.
        var count: [String: Int] = [:]
        for song in catalog.songs {
            for place in song.books ?? [] where place.no != nil { count[place.book, default: 0] += 1 }
        }
        func rank(_ id: String) -> Int { Self.bookOrder.firstIndex(of: id) ?? Self.bookOrder.count }
        return catalog.sources.values.filter { $0.isBook && count[$0.id] != nil }
            .map { ($0.id, $0.short ?? $0.name, count[$0.id] ?? 0) }
            .sorted { a, b in
                rank(a.id) != rank(b.id) ? rank(a.id) < rank(b.id)
                    : a.count != b.count ? a.count > b.count : a.id < b.id
            }
    }

    /// The songbooks' order on the chip row, as the user set it
    /// (2026-11-29): 많은물소리, 많은물소리+, 시와찬미7, 찬미예수 — the
    /// book the team sings from first, not the one with most songs (it
    /// was by count, and 찬미예수's 2,054 stood first). 시와찬미11 was not
    /// named; it stands by 시와찬미7. A book not listed comes after
    /// these, the largest first.
    private static let bookOrder = ["mww", "mw", "mwp", "scm7", "scm11", "cm"]

    private var modeChips: some View {
        // Laid open to leaf through first; the flow, where it leads, last
        // (user, 2026-11-23: 「카탈로그는 정말 유저가 펼쳐놓고 넘길 수
        // 있어야 하는 기능」 — the flow is the last stop, not the first).
        // 팀 앨범 before the songbooks (user, 2026-11-29): 전체, 찬송가,
        // 팀 앨범, then the books in `bookOrder`.
        let items: [(id: String, title: String)] = [("all", "전체")]
            + (catalog == nil ? [] : [("hymns", "찬송가"), ("teams", "팀 앨범")] + books.map { ($0.id, $0.name) })
            + [("flow", "흐름")]
        let content = ForEach(items, id: \.id) { item in
            chip(item.title, symbol: item.id == "flow" ? "point.3.connected.trianglepath.dotted" : nil,
                 on: mode == item.id) { mode = item.id }
        }
        return Group {
            if sizeClass == .regular {
                ChipFlow(spacing: 6, lineSpacing: 6) { content }.padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { content }.padding(.horizontal, 16)
                }
            }
        }
    }

    private func chip(_ title: String, symbol: String? = nil, on: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.dense(.caption2)) }
                Text(title).font(.dense(.caption).weight(.medium))
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(on ? Color.accentColor : Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - The space

    /// What the space is built from; a new one when it changes.
    private var token: String {
        "\(built.entries.count)|\(built.teamSets.count)|\(built.sets.count)|\(catalog?.songs.count ?? 0)"
    }

    private func rebuildIfNeeded() {
        guard space == nil || spaceToken != token else { return }
        spaceToken = token
        space = CatalogSpace(catalog: catalog, built: built, canPlay: canPlay)
        weightsShown = weights
        recompute()
    }

    private var weights: [CatalogSpace.Link: Double] {
        var out: [CatalogSpace.Link: Double] = [:]
        for part in weightsText.split(separator: ",") {
            let pair = part.split(separator: ":")
            if pair.count == 2, let link = CatalogSpace.Link(rawValue: String(pair[0])), let value = Double(pair[1]) {
                out[link] = value
            }
        }
        return out
    }

    private func setWeights(_ new: [CatalogSpace.Link: Double]) {
        weightsText = CatalogSpace.Link.allCases.map { "\($0.rawValue):\(String(format: "%.2f", new[$0] ?? 0))" }
            .joined(separator: ",")
    }

    private func recompute() {
        guard let space else { flow = []; return }
        let start = anchor.flatMap(space.index(of:))
        flow = space.flow(x: axisX, y: axisY, at: (dotX, dotY), weights: weights,
                          anchor: start, avoiding: avoiding)
    }

    // MARK: - 흐름

    @ViewBuilder
    private var flowMode: some View {
        if let space {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        axisMenus
                        pad(space, side: 360)
                        knobs
                    }
                    .frame(width: 360)
                    flowList(space)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    axisMenus
                    pad(space, side: nil)
                    knobs
                    flowList(space)
                }
                .padding(.horizontal, 16)
            }
        } else {
            ProgressView().padding(.horizontal, 16)
        }
    }

    private var axisMenus: some View {
        HStack(spacing: 8) {
            axisMenu("가로", axis: axisX) { picked in
                if picked == axisY { axisY = axisX }
                axisX = picked
                anchor = nil; avoiding = []
                recompute()
            }
            axisMenu("세로", axis: axisY) { picked in
                if picked == axisX { axisX = axisY }
                axisY = picked
                anchor = nil; avoiding = []
                recompute()
            }
            Spacer(minLength: 0)
        }
    }

    private func axisMenu(_ label: String, axis: CatalogSpace.Axis, pick: @escaping (CatalogSpace.Axis) -> Void) -> some View {
        Menu {
            ForEach(CatalogSpace.Axis.allCases) { option in
                Button {
                    pick(option)
                } label: {
                    if option == axis {
                        Label("\(option.title) · \(option.low) ↔ \(option.high)", systemImage: "checkmark")
                    } else {
                        Text("\(option.title) · \(option.low) ↔ \(option.high)")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(label).foregroundStyle(.secondary)
                Text(axis.title).fontWeight(.semibold)
                Image(systemName: "chevron.up.chevron.down").font(.dense(.caption2))
            }
            .font(.dense(.subheadline))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemBackground), in: Capsule())
        }
    }

    // MARK: The pad

    private func pad(_ space: CatalogSpace, side: CGFloat?) -> some View {
        let placed = space.placed(x: axisX, y: axisY)
        // Songs sharing a value are already spread by the space itself,
        // so the dots are where the flow measures from.
        let dots = placed.map { i -> CGPoint in
            let p = space.position(i, x: axisX, y: axisY)!
            return CGPoint(x: p.x, y: p.y)
        }
        let path = flow.compactMap { step in space.position(step.song, x: axisX, y: axisY) }
            .map { CGPoint(x: $0.x, y: $0.y) }
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let size = geo.size
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                    CatalogDots(dots: dots).equatable()
                        .padding(10)
                    CatalogPath(points: path)
                        .padding(10)
                    // The vertical axis's ends, inside at the left; the
                    // horizontal one's sit under the pad, where the two
                    // cannot meet in the corner.
                    Text("↑ \(axisY.high)").padding(12)
                    Text("↓ \(axisY.low)").frame(maxHeight: .infinity, alignment: .bottom).padding(12)
                    // The dot. Dragged by itself only: a drag that starts
                    // elsewhere on the pad scrolls the page — on iPhone the
                    // pad is most of the screen. A tap anywhere moves it.
                    let dot = dragging ?? CGPoint(x: dotX, y: dotY)
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .background(Circle().fill(Color.accentColor.opacity(0.25)))
                        .frame(width: 26, height: 26)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                        .position(x: 10 + dot.x * (size.width - 20), y: 10 + (1 - dot.y) * (size.height - 20))
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("catalogPad"))
                            .onChanged { value in dragging = unit(value.location, in: size) }
                            .onEnded { value in place(unit(value.location, in: size)) })
                }
                .coordinateSpace(name: "catalogPad")
                .font(.dense(.caption2).weight(.medium))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { location in place(unit(location, in: size)) }
                .accessibilityElement()
                .accessibilityLabel("\(axisX.title)·\(axisY.title) 지도")
                .accessibilityValue("\(axisX.title) \(Int(dotX * 100))%, \(axisY.title) \(Int(dotY * 100))%")
                .accessibilityAdjustableAction { direction in
                    dotY = min(max(dotY + (direction == .increment ? 0.1 : -0.1), 0), 1)
                    recompute()
                }
            }
            .aspectRatio(side == nil ? 1.15 : 1, contentMode: .fit)
            .frame(maxWidth: side)
            HStack {
                Text("← \(axisX.low)")
                Spacer(minLength: 8)
                Text(axisX.title).foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                Text("\(axisX.high) →")
            }
            .font(.dense(.caption2).weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: side)
            Text("눌러서 점을 옮기거나 점을 끌어 보세요 · \(placed.count)곡 · \(axisX.title): \(axisX.source) · \(axisY.title): \(axisY.source)")
                .font(.dense(.caption2))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func place(_ p: CGPoint) {
        dragging = nil
        dotX = p.x; dotY = p.y
        anchor = nil; avoiding = []
        recompute()
    }

    private func unit(_ location: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(max((location.x - 10) / max(size.width - 20, 1), 0), 1),
                y: min(max(1 - (location.y - 10) / max(size.height - 20, 1), 0), 1))
    }

    // MARK: The knobs

    private var knobs: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("이어지는 이유")
                .font(.dense(.caption).weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(CatalogSpace.Link.allCases) { link in
                HStack(spacing: 8) {
                    Label(link.title, systemImage: link.symbol)
                        .font(.dense(.caption))
                        .frame(width: 92, alignment: .leading)
                    Slider(value: Binding(get: { weightsShown[link] ?? 0 },
                                          set: { weightsShown[link] = $0 }),
                           in: 0...1) { editing in
                        guard !editing else { return }
                        setWeights(weightsShown)
                        avoiding = []
                        recompute()
                    }
                    Text(level(weightsShown[link] ?? 0))
                        .font(.dense(.caption2))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .trailing)
                }
                .frame(height: 30)
            }
        }
    }

    private func level(_ value: Double) -> String {
        value < 0.05 ? "끔" : value < 0.4 ? "약" : value < 0.75 ? "중" : "강"
    }

    // MARK: The flow

    private func flowList(_ space: CatalogSpace) -> some View {
        let playable = flow.compactMap { step -> (title: String, video: String)? in
            let song = space.songs[step.song]
            return video(song).map { (song.title, $0) }
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    onPlay(playable)
                } label: {
                    Label("이 흐름 듣기", systemImage: "play.fill")
                        .font(.dense(.subheadline).weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(playable.isEmpty)
                Button {
                    avoiding.formUnion(flow.dropFirst(anchor == nil ? 0 : 1).map(\.song))
                    recompute()
                } label: {
                    Label("다른 흐름", systemImage: "arrow.triangle.2.circlepath")
                        .font(.dense(.subheadline))
                }
                .buttonStyle(.bordered)
                Spacer(minLength: 0)
                Button {
                    for step in flow where !draft.contains(space.songs[step.song].title) {
                        draft.insert(space.songs[step.song].title, at: draft.titles.count)
                    }
                } label: {
                    Image(systemName: "tray.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("흐름을 담아 두기")
                .disabled(flow.isEmpty)
            }
            if flow.isEmpty {
                Text("이 두 축에 놓인 곡이 없습니다. 다른 축을 골라 보세요.")
                    .font(.dense(.footnote)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(flow.enumerated()), id: \.element.song) { at, step in
                    if at > 0 { join(step) }
                    row(space, step: step, number: at + 1)
                }
            }
            Text(anchor == nil
                 ? "지도의 점 가까이에서, 켠 이유로 이어지는 곡을 골랐습니다. 점을 옮기거나 이유를 바꾸면 흐름이 바뀝니다."
                 : "고른 곡에서 시작한 흐름입니다. 점을 옮기면 다시 점에서 시작합니다.")
                .font(.dense(.caption))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Between two songs: why the second follows, and how the key moves.
    private func join(_ step: CatalogSpace.Step) -> some View {
        let parts = step.reasons.filter { $0.link != .key }.map { reason in
            reason.link == .people && reason.text == CatalogSpace.sameAlbum
                ? reason.text : "\(reason.link.title) · \(reason.text)"
        }
        return HStack(spacing: 6) {
            Image(systemName: "arrow.down")
                .font(.dense(.caption2).weight(.bold))
                .foregroundStyle(.tertiary)
                .frame(width: 26)
            if let move = step.move {
                Text(move.label)
                    .foregroundStyle(move.ease == 0 ? Color.orange : Color.secondary)
            }
            if !parts.isEmpty {
                Text(parts.joined(separator: "  ")).foregroundStyle(Color.accentColor)
            }
        }
        .font(.dense(.caption2))
        .lineLimit(1)
        .padding(.vertical, 1)
    }

    private func row(_ space: CatalogSpace, step: CatalogSpace.Step, number: Int) -> some View {
        let song = space.songs[step.song]
        return HStack(spacing: 10) {
            Button {
                open(song)
            } label: {
                HStack(spacing: 10) {
                    Text("\(number)")
                        .font(.dense(.caption).weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.accentColor))
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(song.title)
                            .font(.dense(.body))
                            .foregroundStyle(video(song) == nil ? Color.secondary : Color.primary)
                            .lineLimit(1)
                        let line = [song.key?.name, song.label, song.teamSung > 0 ? "팀 \(song.teamSung)번" : nil]
                            .compactMap { $0 }.joined(separator: " · ")
                        if !line.isEmpty {
                            Text(line).font(.dense(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                anchor = song.id
                if let p = space.position(step.song, x: axisX, y: axisY) { dotX = p.x; dotY = p.y }
                avoiding = []
                recompute()
            } label: {
                Image(systemName: "arrow.triangle.branch")
                    .font(.dense(.subheadline))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("\(song.title)에서 이어 찾기")
        }
        .padding(.vertical, 4)
    }

    /// From a song laid open: the flow that starts with it.
    private func startFlow(_ i: Int) {
        guard let space else { return }
        anchor = space.songs[i].id
        if let p = space.position(i, x: axisX, y: axisY) { dotX = p.x; dotY = p.y }
        avoiding = []
        mode = "flow"
        recompute()
    }

    private func open(_ song: CatalogSpace.Song) {
        if let id = song.entryID, let entry = built.entry(id) {
            onOpen(entry)
        } else if let id = song.catalogID, let found = catalog?.song(id) {
            onCatalog(found)
        }
    }
}

// MARK: - Pad layers

/// Every placed song as a faint dot — drawn again only when the songs or
/// the axes change, not while the finger moves the dot.
private struct CatalogDots: View, Equatable {
    let dots: [CGPoint]

    var body: some View {
        Canvas { context, size in
            var path = Path()
            for dot in dots {
                let x = dot.x * size.width, y = (1 - dot.y) * size.height
                path.addEllipse(in: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3))
            }
            context.fill(path, with: .color(.secondary.opacity(0.35)))
        }
        .allowsHitTesting(false)
    }
}

/// The flow on the pad: its songs numbered, joined in order.
private struct CatalogPath: View {
    let points: [CGPoint]

    var body: some View {
        Canvas { context, size in
            let spots = points.map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) }
            if spots.count > 1 {
                var line = Path()
                line.addLines(spots)
                context.stroke(line, with: .color(.accentColor.opacity(0.7)), lineWidth: 2)
            }
            for (i, spot) in spots.enumerated() {
                context.fill(Path(ellipseIn: CGRect(x: spot.x - 8, y: spot.y - 8, width: 16, height: 16)),
                             with: .color(.accentColor))
                context.draw(Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white),
                             at: spot)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - A songbook by number

struct CatalogBookView: View {
    let catalog: SongCatalog
    let book: String
    let built: SongIndex.Built
    let video: (SongCatalog.Song) -> String?
    let onOpen: (SongIndex.Entry) -> Void
    let onCatalog: (SongCatalog.Song) -> Void
    let onPlay: ([(title: String, video: String)]) -> Void

    @State private var text = ""

    private var songs: [(no: Int?, song: SongCatalog.Song)] {
        var out: [(no: Int?, song: SongCatalog.Song)] = []
        for song in catalog.songs {
            for place in song.books ?? [] where place.book == book { out.append((place.no, song)) }
        }
        out.sort { ($0.no ?? .max, $0.song.title) < ($1.no ?? .max, $1.song.title) }
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return out }
        if let number = Int(typed) {
            return out.filter { $0.no.map { String($0).hasPrefix(String(number)) } ?? false }
        }
        let wanted = SongCatalog.key(typed)
        return out.filter { pair in pair.song.names.contains { SongCatalog.key($0).contains(wanted) } }
    }

    var body: some View {
        let shown = songs
        let playable = shown.prefix(200).compactMap { pair in video(pair.song).map { (title: pair.song.title, video: $0) } }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("번호나 제목", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !text.isEmpty {
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .font(.dense(.subheadline))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 16)

            Button {
                onPlay(playable)
            } label: {
                Label("번호 순서로 이어 듣기 · 영상 있는 \(playable.count)곡", systemImage: "play.fill")
                    .font(.dense(.subheadline).weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(playable.isEmpty)
            .padding(.horizontal, 16)

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, pair in
                    if text.isEmpty, index > 0, let gap = Self.gap(after: shown[index - 1].no, before: pair.no) {
                        Text(gap)
                            .font(.dense(.caption))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 76).padding(.vertical, 8)
                        Divider().padding(.leading, 76)
                    }
                    CatalogSongRow(catalog: catalog, built: built, song: pair.song,
                                   lead: pair.no.map(String.init) ?? "–", hasVideo: video(pair.song) != nil,
                                   onOpen: onOpen, onCatalog: onCatalog)
                    Divider().padding(.leading, 76)
                }
            }
        }
    }

    /// The numbers between two the catalog has, said as missing — a book
    /// whose list is not all here should not look as if it ended. A book
    /// numbered by thousands (one block a key) runs on to its block's end
    /// unknown, so only the start of such a gap is said.
    static func gap(after a: Int?, before b: Int?) -> String? {
        guard let a, let b, b - a > 1 else { return nil }
        let missing = "목차를 아직 찾지 못한 번호"
        if a >= 1000, a / 1000 != b / 1000 {
            let tail = b % 1000 > 1 ? " · \(b / 1000 * 1000 + 1)–\(b - 1)" : ""
            return "\(a + 1)– · \(missing)" + tail
        }
        return b - a == 2 ? "\(a + 1) · \(missing)" : "\(a + 1)–\(b - 1) · \(missing) \(b - a - 1)개"
    }
}

// MARK: - A worship team's albums

struct CatalogTeamsView: View {
    let catalog: SongCatalog
    let built: SongIndex.Built
    let onOpen: (SongIndex.Entry) -> Void
    let onCatalog: (SongCatalog.Song) -> Void
    let onPlay: ([(title: String, video: String)]) -> Void

    @Kept("catalog.team") private var team = ""
    @Environment(\.horizontalSizeClass) private var sizeClass

    struct Album: Identifiable {
        let id: String
        let title: String
        let year: Int?
        var tracks: [(track: Int, song: SongCatalog.Song, video: String)]
    }

    private var teams: [(id: String, name: String, count: Int)] {
        var count: [String: Int] = [:]
        for song in catalog.songs { for album in song.albums ?? [] { count[album.ch, default: 0] += 1 } }
        return count.compactMap { id, n in catalog.sources[id].map { (id, $0.name, n) } }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.id < $1.id }
    }

    private func albums(of team: String) -> [Album] {
        var byList: [String: Album] = [:]
        for song in catalog.songs {
            for place in song.albums ?? [] where place.ch == team {
                byList[place.list, default: Album(id: place.list, title: place.title, year: place.year, tracks: [])]
                    .tracks.append((place.track ?? 999, song, place.video))
            }
        }
        return byList.values.map { album in
            var album = album
            album.tracks.sort { ($0.track, $0.song.title) < ($1.track, $1.song.title) }
            return album
        }
        .sorted { ($0.year ?? 0, $0.title) > ($1.year ?? 0, $1.title) }
    }

    var body: some View {
        let all = teams
        let picked = all.contains { $0.id == team } ? team : all.first?.id ?? ""
        VStack(alignment: .leading, spacing: 10) {
            let content = ForEach(all, id: \.id) { item in
                Button { team = item.id } label: {
                    HStack(spacing: 4) {
                        Text(item.name).font(.dense(.caption).weight(.medium)).lineLimit(1)
                        Text("\(item.count)").font(.dense(.caption2).monospacedDigit())
                            .foregroundStyle(picked == item.id ? Color.white.opacity(0.8) : Color.secondary)
                    }
                    .foregroundStyle(picked == item.id ? Color.white : Color.primary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(picked == item.id ? Color.accentColor : Color(.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
            }
            if sizeClass == .regular {
                ChipFlow(spacing: 6, lineSpacing: 6) { content }.padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { content }.padding(.horizontal, 16)
                }
            }
            if all.isEmpty {
                Text("이 빌드의 카탈로그에는 팀 앨범이 없습니다.")
                    .font(.dense(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 16)
            }
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(albums(of: picked)) { album in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(album.title).font(.dense(.subheadline).weight(.semibold)).lineLimit(2)
                                Text([album.year.map(String.init), "\(album.tracks.count)곡"].compactMap { $0 }
                                    .joined(separator: " · "))
                                    .font(.dense(.caption)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                onPlay(album.tracks.map { ($0.song.title, $0.video) })
                            } label: {
                                Image(systemName: "play.circle.fill").font(.title2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel("\(album.title) 듣기")
                        }
                        .padding(.horizontal, 16).padding(.bottom, 4)
                        ForEach(Array(album.tracks.enumerated()), id: \.offset) { _, track in
                            CatalogSongRow(catalog: catalog, built: built, song: track.song,
                                           lead: track.track == 999 ? "–" : String(track.track), hasVideo: true,
                                           onOpen: onOpen, onCatalog: onCatalog)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - A row

/// One catalog song: its number in front, its title, key and where else
/// it is; the team's count or a video mark at the end. Opens its page.
struct CatalogSongRow: View {
    let catalog: SongCatalog
    let built: SongIndex.Built
    let song: SongCatalog.Song
    let lead: String
    let hasVideo: Bool
    let onOpen: (SongIndex.Entry) -> Void
    let onCatalog: (SongCatalog.Song) -> Void

    var body: some View {
        let entry = built.entry(catalog: song.id)
        let sung = entry?.timesSung(before: Date()) ?? 0
        Button {
            if let entry { onOpen(entry) } else { onCatalog(song) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(lead)
                    .font(.dense(.caption).monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 48, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.dense(.body)).foregroundStyle(Color.primary).lineLimit(1)
                    let key = entry?.key?.name ?? catalog.lentKey(song)
                    // In several books: a song many congregations sang
                    // (user, 2026-11-23).
                    let books = catalog.bookCount(song)
                    let line = ([key] + [song.by?.first, books >= 2 ? "찬양집 \(books)권" : nil])
                        .compactMap { $0 }.joined(separator: " · ")
                    if !line.isEmpty {
                        Text(line).font(.dense(.caption)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if sung > 0 {
                    SongTag(text: "팀 \(sung)번", tint: .accentColor)
                } else if hasVideo {
                    Image(systemName: "play.rectangle").font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("영상 있음")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The whole catalog, laid open

/// Every song, laid open like a book to leaf through: by 가나다 a page for
/// each first consonant, or by 시대 a page for each era — ‹ › turn the
/// page, a chip opens any one. Each page plays as it stands; each song
/// opens its page, or starts a flow (흐름) from it.
struct CatalogBrowseView: View {
    let space: CatalogSpace
    let video: (CatalogSpace.Song) -> String?
    let onOpen: (CatalogSpace.Song) -> Void
    let onFlow: (Int) -> Void
    let onPlay: ([(title: String, video: String)]) -> Void

    enum Order: String, CaseIterable, Identifiable {
        case title = "가나다", era = "시대"
        var id: String { rawValue }
    }

    @Kept("catalog.order") private var order: Order = .title
    @Kept("catalog.page") private var pageText = ""
    @Environment(\.horizontalSizeClass) private var sizeClass

    struct Page: Identifiable {
        let title: String
        let songs: [Int]
        var id: String { title }
    }

    private static let consonants = ["ㄱ", "ㄱ", "ㄴ", "ㄷ", "ㄷ", "ㄹ", "ㅁ", "ㅂ", "ㅂ", "ㅅ", "ㅅ", "ㅇ", "ㅈ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"]

    /// The page a title is under: its first consonant, 「A–Z」, else 「#」.
    static func initial(_ title: String) -> String {
        guard let scalar = title.unicodeScalars.first(where: { !CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).contains($0) }) else { return "#" }
        if (0xAC00...0xD7A3).contains(scalar.value) { return consonants[Int(scalar.value - 0xAC00) / 588] }
        if CharacterSet.letters.contains(scalar), scalar.isASCII { return "A–Z" }
        return "#"
    }

    private static func era(_ year: Int?) -> String {
        guard let year else { return "시대 모름" }
        switch year {
        case ..<1960: return "찬송가 · 고전"
        case ..<2000: return "80·90년대"
        case ..<2010: return "2000년대"
        case ..<2020: return "2010년대"
        default: return "2020년대"
        }
    }

    private static let eraOrder = ["찬송가 · 고전", "80·90년대", "2000년대", "2010년대", "2020년대", "시대 모름"]

    /// Sorting thousands of titles is not done on every draw: once per
    /// order, and again when the songs change.
    @State private var laid: (key: String, pages: [Page])?

    private var pagesKey: String { "\(order.rawValue)|\(space.songs.count)" }

    private var pages: [Page] {
        if let laid, laid.key == pagesKey { return laid.pages }
        return layOut()
    }

    private func layOut() -> [Page] {
        var groups: [String: [Int]] = [:]
        for i in space.songs.indices {
            let key = order == .title ? Self.initial(space.songs[i].title) : Self.era(space.songs[i].year)
            groups[key, default: []].append(i)
        }
        let names = order == .title
            ? Array(NSOrderedSet(array: Self.consonants)) as! [String] + ["A–Z", "#"]
            : Self.eraOrder
        return names.compactMap { name in
            guard var songs = groups[name], !songs.isEmpty else { return nil }
            songs.sort { a, b in
                let x = space.songs[a], y = space.songs[b]
                if order == .era, x.year != y.year { return (x.year ?? .max) < (y.year ?? .max) }
                return x.title.localizedStandardCompare(y.title) == .orderedAscending
            }
            return Page(title: name, songs: songs)
        }
    }

    var body: some View {
        let all = pages
        let at = all.firstIndex { $0.title == pageText } ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: 0)
                .onAppear { if laid?.key != pagesKey { laid = (pagesKey, layOut()) } }
                .onChange(of: pagesKey) { _, key in laid = (key, layOut()) }
            HStack {
                Picker("순서", selection: $order) {
                    ForEach(Order.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
                .onChange(of: order) { _, _ in pageText = "" }
                Spacer()
                Text("\(space.songs.count)곡")
                    .font(.dense(.caption).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            pageChips(all, at: at)

            if all.indices.contains(at) {
                let page = all[at]
                pageHead(page)
                // iPad: two columns, a book's spread; iPhone: one.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                                         count: sizeClass == .regular ? 2 : 1),
                          alignment: .leading, spacing: 0) {
                    ForEach(page.songs, id: \.self) { i in
                        VStack(spacing: 0) {
                            row(i)
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                turn(all, at: at)
            }
        }
    }

    private func pageChips(_ all: [Page], at: Int) -> some View {
        let content = ForEach(Array(all.enumerated()), id: \.element.id) { n, page in
            Button { pageText = page.title } label: {
                Text(page.title)
                    .font(.dense(.caption).weight(.semibold))
                    .foregroundStyle(n == at ? Color.white : Color.primary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(n == at ? Color.accentColor : Color(.tertiarySystemFill)))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(n == at ? .isSelected : [])
        }
        return Group {
            if sizeClass == .regular {
                ChipFlow(spacing: 6, lineSpacing: 6) { content }.padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { content }.padding(.horizontal, 16)
                }
            }
        }
    }

    private func pageHead(_ page: Page) -> some View {
        let playable = page.songs.prefix(200).compactMap { i -> (title: String, video: String)? in
            video(space.songs[i]).map { (space.songs[i].title, $0) }
        }
        return HStack(alignment: .firstTextBaseline) {
            Text(page.title).font(.dense(.title2).weight(.bold))
            Text("\(page.songs.count)곡").font(.dense(.subheadline)).foregroundStyle(.secondary)
            Spacer()
            Button {
                onPlay(playable)
            } label: {
                Label("이 쪽 이어 듣기", systemImage: "play.fill")
                    .font(.dense(.subheadline).weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(playable.isEmpty)
        }
        .padding(.horizontal, 16)
    }

    /// ‹ the page before · the page after ›
    private func turn(_ all: [Page], at: Int) -> some View {
        HStack {
            if at > 0 {
                Button { pageText = all[at - 1].title } label: {
                    Label(all[at - 1].title, systemImage: "chevron.left")
                }
            }
            Spacer()
            if at + 1 < all.count {
                Button { pageText = all[at + 1].title } label: {
                    HStack(spacing: 4) { Text("다음 쪽 \(all[at + 1].title)"); Image(systemName: "chevron.right") }
                }
            }
        }
        .font(.dense(.subheadline).weight(.semibold))
        .buttonStyle(.bordered)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func row(_ i: Int) -> some View {
        let song = space.songs[i]
        let hasVideo = video(song) != nil
        return HStack(spacing: 8) {
            Button { onOpen(song) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.dense(.body)).foregroundStyle(Color.primary).lineLimit(1)
                        let line = [song.key?.name, song.label, order == .era ? song.year.map { "\($0)~" } : nil,
                                    song.themes.first]
                            .compactMap { $0 }.joined(separator: " · ")
                        if !line.isEmpty {
                            Text(line).font(.dense(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if song.teamSung > 0 {
                        SongTag(text: "팀 \(song.teamSung)번", tint: .accentColor)
                    } else if hasVideo {
                        Image(systemName: "play.rectangle").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("영상 있음")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { onFlow(i) } label: {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.dense(.subheadline))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("\(song.title)에서 흐름 만들기")
        }
        .padding(.leading, 16).padding(.trailing, 8)
        .padding(.vertical, 5)
    }
}
