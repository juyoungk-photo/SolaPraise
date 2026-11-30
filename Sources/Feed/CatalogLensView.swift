//
//  CatalogLensView.swift
//  SolaPraise
//
//  The 찬양 tab's 「카탈로그」 lens, in place of Song Map (user,
//  2026-11-23): the whole song catalog, to keep finding songs and to lead
//  a 예배 from it.
//
//  Two ways in, one chip row:
//  • 「흐름」 — a pad between two axes picked from 시대, 고백·선포, 익숙함,
//    화성, 자리 (CatalogSpace). A dot on the pad is where to look; the
//    knobs below — 주제, 말씀, 키, 같은 콘티, 작곡가·앨범 — say what joins
//    one song to the next, and the flow from the dot is drawn on the pad
//    and listed with the reason for each join. Move the dot or a knob and
//    the flow changes, as a drum pad's dot changes the beat. A song in the
//    flow can be the start of another (「여기서 이어 찾기」); 「다른 흐름」
//    passes over the songs shown. A flow can also change on its way
//    (「흐름의 변화」): a second dot to walk to, and a theme for each half
//    — and 「많이 부름」 says how much a song's being sung counts.
//  • The simple uses: 찬송가 (the hymnal, as its own lens shows it), each
//    songbook by number, and a worship team's albums. A songbook's and a
//    team's names come from the catalog, never from this code.
//
//  The flow is worked out when the dot is let go or a knob is set, not
//  while dragging, and the dots of every song are drawn once: the pad
//  does not redraw thousands of dots under the finger. No animation.
//
//  The flow has two maps (「두 축」, 「주제 원」): the pad between two axes,
//  and the wheel of themes (ThemeWheel), where each theme is a slice and a
//  flow crossing a border has changed its theme. One list of places feeds
//  the dots drawn and the flow found (`positions`).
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
    /// The flow's map: 「axes」, the pad between two axes, or 「wheel」,
    /// the wheel of themes (ThemeWheel).
    @Kept("catalog.map") private var map = "axes"
    /// What stands at the wheel's centre.
    @Kept("catalog.centre") private var centre: ThemeWheel.Centre = .use
    @Kept("catalog.axisX") private var axisX: CatalogSpace.Axis = .era
    @Kept("catalog.axisY") private var axisY: CatalogSpace.Axis = .mood
    @Kept("catalog.dotX") private var dotX = 0.7
    @Kept("catalog.dotY") private var dotY = 0.6
    @Kept("catalog.weights") private var weightsText = "theme:0.6,scripture:0.4,key:0.6,together:0.8,people:0.3"
    /// 많이 부름: how much a song's being sung counts (CatalogSpace.usage).
    @Kept("catalog.use") private var use = 0.5
    /// Where the flow goes, when it goes somewhere: a second dot.
    @Kept("catalog.journey") private var journey = false
    @Kept("catalog.endX") private var endX = 0.35
    @Kept("catalog.endY") private var endY = 0.3
    /// The flow's themes, first half and second; 「」 is none asked.
    @Kept("catalog.turnFrom") private var turnFrom = ""
    @Kept("catalog.turnTo") private var turnTo = ""

    @State private var space: CatalogSpace?
    /// The wheel of themes, made when it is first asked for.
    @State private var wheel: ThemeWheel?
    @State private var spaceToken = ""
    @State private var flow: [CatalogSpace.Step] = []
    @State private var anchor: String?
    @State private var avoiding: Set<Int> = []
    @State private var dragging: CGPoint?
    @State private var draggingEnd: CGPoint?
    @State private var useShown = 0.5
    /// The themes there are songs of, to ask a flow for.
    @State private var themeNames: [String] = []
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
                // Each book its own page and its own search: one book's
                // 1501– is not another's.
                .id(mode)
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
        // 워십팀 before the songbooks (user, 2026-11-29): 전체, 찬송가,
        // 워십팀, then the books in `bookOrder`.
        let items: [(id: String, title: String)] = [("all", "전체")]
            + (catalog == nil ? [] : [("hymns", "찬송가"), ("teams", "워십팀")] + books.map { ($0.id, $0.name) })
            + [("flow", "흐름")]
        // The lens is no beta any more; the flow in it still is (user,
        // 2026-11-29) — kept only if it proves useful, and said beside
        // its name.
        let content = ForEach(items, id: \.id) { item in
            chip(item.title, symbol: item.id == "flow" ? "point.3.connected.trianglepath.dotted" : nil,
                 beta: item.id == "flow", on: mode == item.id) { mode = item.id }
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

    private func chip(_ title: String, symbol: String? = nil, beta: Bool = false, on: Bool,
                      tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.dense(.caption2)) }
                Text(title).font(.dense(.caption).weight(.medium))
                if beta { BetaChip() }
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
        let made = CatalogSpace(catalog: catalog, built: built, videos: VideoIndex.bundled, canPlay: canPlay)
        space = made
        wheel = onWheel ? ThemeWheel(space: made, centre: centre) : nil
        var leading: Set<String> = []
        for song in made.songs { leading.formUnion(song.themes.prefix(CatalogSpace.leadingThemes)) }
        themeNames = SongThemes.all.map(\.name).filter(leading.contains)
        weightsShown = weights
        useShown = use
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
        flow = space.flow(positions: positions(space), at: (dotX, dotY), to: journey ? (endX, endY) : nil,
                          weights: weights, use: use, turn: turn, anchor: start, avoiding: avoiding)
    }

    private var onWheel: Bool { map == "wheel" }

    /// Where each song stands on the map shown — the one thing the pad,
    /// the flow and 「여기서 이어 찾기」 all read, so the dots drawn are the
    /// dots the flow measures from, whichever map it is.
    private func positions(_ space: CatalogSpace) -> [(x: Double, y: Double)?] {
        if onWheel, let wheel, wheel.positions.count == space.songs.count { return wheel.positions }
        return space.songs.indices.map { space.position($0, x: axisX, y: axisY) }
    }

    /// The other map. The dots stay where they are on the screen — brought
    /// inside the wheel when they stood in a corner of the pad.
    private func show(_ picked: String) {
        guard picked != map, let space else { return }
        map = picked
        if onWheel {
            if wheel == nil || wheel?.centre != centre { wheel = ThemeWheel(space: space, centre: centre) }
            (dotX, dotY) = ThemeWheel.inside((dotX, dotY))
            (endX, endY) = ThemeWheel.inside((endX, endY))
        }
        anchor = nil; avoiding = []
        recompute()
    }

    private func setCentre(_ picked: ThemeWheel.Centre) {
        guard picked != centre, let space else { return }
        centre = picked
        wheel = ThemeWheel(space: space, centre: picked)
        anchor = nil; avoiding = []
        recompute()
    }

    /// The flow's two themes. On the pad they are asked for in the two
    /// menus. On the wheel a theme is a place: a flow that walks from one
    /// slice to another is of the first slice's theme and then of the
    /// second's — the menus would ask for what the dots already say, and
    /// asked for both, the flow crossed the wheel for a menu's theme and
    /// back for a dot's.
    private var turn: CatalogSpace.Turn {
        if onWheel {
            guard journey, let wheel, let from = wheel.sector(at: (dotX, dotY))?.theme,
                  let to = wheel.sector(at: (endX, endY))?.theme, from != to else { return CatalogSpace.Turn() }
            return CatalogSpace.Turn(from: from, to: to)
        }
        return CatalogSpace.Turn(from: themeNames.contains(turnFrom) ? turnFrom : nil,
                                 to: themeNames.contains(turnTo) ? turnTo : nil)
    }

    // MARK: - 흐름

    @ViewBuilder
    private var flowMode: some View {
        if let space {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        mapPicker
                        if onWheel { centreMenu } else { axisMenus }
                        pad(space, side: 360)
                        shape
                        knobs
                    }
                    .frame(width: 360)
                    flowList(space)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    mapPicker
                    if onWheel { centreMenu } else { axisMenus }
                    pad(space, side: nil)
                    shape
                    knobs
                    flowList(space)
                }
                .padding(.horizontal, 16)
            }
        } else {
            ProgressView().padding(.horizontal, 16)
        }
    }

    /// Which map the flow is found on (user, 2026-11-29): the pad between
    /// two axes, or the wheel of themes. Both stay — the wheel is the one
    /// being tried.
    private var mapPicker: some View {
        Picker("지도", selection: Binding(get: { map == "wheel" ? "wheel" : "axes" }, set: { show($0) })) {
            Text("두 축").tag("axes")
            Text("주제 원").tag("wheel")
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 240)
    }

    /// In the axis menus' place, at their height: what the wheel's centre is.
    private var centreMenu: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(ThemeWheel.Centre.allCases) { option in
                    Button { setCentre(option) } label: {
                        let text = "\(option.centre) ↔ \(option.rim)"
                        if option == centre { Label(text, systemImage: "checkmark") } else { Text(text) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("가운데").foregroundStyle(.secondary)
                    Text(centre.centre).fontWeight(.semibold)
                    Image(systemName: "chevron.up.chevron.down").font(.dense(.caption2))
                }
                .font(.dense(.subheadline))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(.secondarySystemBackground), in: Capsule())
            }
            Spacer(minLength: 0)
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
                        Label(option.choice, systemImage: "checkmark")
                    } else {
                        Text(option.choice)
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

    /// The unit square on the pad: all of it but a margin — or, for the
    /// wheel, a true square in its middle with room round it for the
    /// themes' names.
    private func ground(_ size: CGSize) -> CGRect {
        guard onWheel else { return CGRect(x: 10, y: 10, width: max(size.width - 20, 1), height: max(size.height - 20, 1)) }
        let side = max(min(size.width, size.height) - 2 * Self.wheelMargin, 1)
        return CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
    }

    private static let wheelMargin: CGFloat = 30

    private func spot(_ p: CGPoint, in ground: CGRect) -> CGPoint {
        CGPoint(x: ground.minX + p.x * ground.width, y: ground.minY + (1 - p.y) * ground.height)
    }

    private func pad(_ space: CatalogSpace, side: CGFloat?) -> some View {
        // The dots are where the flow measures from: one list of places
        // for both (`positions`).
        let places = positions(space)
        let dots = places.compactMap { $0.map { CGPoint(x: $0.x, y: $0.y) } }
        let path = flow.compactMap { places[$0.song] }.map { CGPoint(x: $0.x, y: $0.y) }
        let slices = onWheel ? (wheel?.sectors ?? []) : []
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let size = geo.size
                let ground = ground(size)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                    if onWheel {
                        ThemeWheelSlices(sectors: slices, ground: ground).equatable()
                    }
                    CatalogDots(dots: dots).equatable()
                        .frame(width: ground.width, height: ground.height)
                        .offset(x: ground.minX, y: ground.minY)
                    if journey {
                        // The way asked for, under the way found.
                        let from = dragging ?? CGPoint(x: dotX, y: dotY), to = draggingEnd ?? CGPoint(x: endX, y: endY)
                        Path { line in
                            line.move(to: spot(from, in: ground))
                            line.addLine(to: spot(to, in: ground))
                        }
                        .stroke(Color.accentColor.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6]))
                        .allowsHitTesting(false)
                    }
                    CatalogPath(points: path)
                        .frame(width: ground.width, height: ground.height)
                        .offset(x: ground.minX, y: ground.minY)
                    if !onWheel {
                        // The vertical axis's ends, inside at the left; the
                        // horizontal one's sit under the pad, where the two
                        // cannot meet in the corner.
                        Text("↑ \(axisY.high)").padding(12)
                        Text("↓ \(axisY.low)").frame(maxHeight: .infinity, alignment: .bottom).padding(12)
                    }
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
                        .position(spot(dot, in: ground))
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("catalogPad"))
                            .onChanged { value in dragging = unit(value.location, in: ground) }
                            .onEnded { value in place(unit(value.location, in: ground)) })
                        .accessibilityLabel(journey ? "시작점" : "점")
                    if journey {
                        // Where the flow goes: a ring with its centre
                        // filled, told from the start at a glance and
                        // dragged the same way.
                        let end = draggingEnd ?? CGPoint(x: endX, y: endY)
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: 3)
                            .background(Circle().fill(Color(.systemBackground).opacity(0.6)))
                            .overlay(Circle().fill(Color.accentColor).frame(width: 10, height: 10))
                            .frame(width: 26, height: 26)
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                            .position(spot(end, in: ground))
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("catalogPad"))
                                .onChanged { value in draggingEnd = unit(value.location, in: ground) }
                                .onEnded { value in placeEnd(unit(value.location, in: ground)) })
                            .accessibilityLabel("도착점")
                    }
                }
                .coordinateSpace(name: "catalogPad")
                .font(.dense(.caption2).weight(.medium))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { location in
                    // With two dots, a tap moves the one it is nearer.
                    let p = unit(location, in: ground)
                    if journey, hypot(p.x - endX, p.y - endY) < hypot(p.x - dotX, p.y - dotY) { placeEnd(p) } else { place(p) }
                }
                .accessibilityElement()
                .accessibilityLabel(onWheel ? "주제 지도" : "\(axisX.title)·\(axisY.title) 지도")
                .accessibilityValue(onWheel
                    ? (wheel?.sector(at: (dotX, dotY))?.theme ?? "")
                    : "\(axisX.title) \(Int(dotX * 100))%, \(axisY.title) \(Int(dotY * 100))%")
                .accessibilityAdjustableAction { direction in
                    dotY = min(max(dotY + (direction == .increment ? 0.1 : -0.1), 0), 1)
                    if onWheel { (dotX, dotY) = ThemeWheel.inside((dotX, dotY)) }
                    recompute()
                }
            }
            // The wheel is round: its pad is square on iPhone too.
            .aspectRatio(side == nil && !onWheel ? 1.15 : 1, contentMode: .fit)
            .frame(maxWidth: side)
            HStack {
                if onWheel {
                    Spacer(minLength: 8)
                    Text("가운데 \(centre.centre) · 가장자리 \(centre.rim)").foregroundStyle(.tertiary)
                    Spacer(minLength: 8)
                } else {
                    Text("← \(axisX.low)")
                    Spacer(minLength: 8)
                    Text(axisX.title).foregroundStyle(.tertiary)
                    Spacer(minLength: 8)
                    Text("\(axisX.high) →")
                }
            }
            .font(.dense(.caption2).weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: side)
            let how = journey ? "눌러서 가까운 점을 옮기거나 두 점을 끌어 보세요" : "눌러서 점을 옮기거나 점을 끌어 보세요"
            Text(onWheel
                 ? "\(how) · 주제가 있는 \(dots.count)곡 (전체 \(space.songs.count)곡) · 이웃한 두 주제를 함께 가진 곡은 그 경계에 놓입니다"
                 : "\(how) · \(dots.count)곡 · \(axisX.title): \(axisX.source) · \(axisY.title): \(axisY.source)")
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

    private func placeEnd(_ p: CGPoint) {
        draggingEnd = nil
        endX = p.x; endY = p.y
        avoiding = []
        recompute()
    }

    /// A place on the pad as the map's own: in the unit square, and on
    /// the wheel inside it.
    private func unit(_ location: CGPoint, in ground: CGRect) -> CGPoint {
        let p = (x: Double(min(max((location.x - ground.minX) / ground.width, 0), 1)),
                 y: Double(min(max(1 - (location.y - ground.minY) / ground.height, 0), 1)))
        guard onWheel else { return CGPoint(x: p.x, y: p.y) }
        let inside = ThemeWheel.inside(p)
        return CGPoint(x: inside.x, y: inside.y)
    }

    // MARK: Where the flow goes

    /// A flow that changes on its way (user, 2026-11-29): a second dot to
    /// walk to — 고전 to 모던, 선포 to 임재 — and a theme for each half,
    /// 경배 and then 성령. With neither it is the six nearest the dot, as
    /// it was.
    ///
    /// The second dot is a switch, drawn as one: as a chip beside the two
    /// theme menus it read as a third thing to pick from, not as something
    /// turned on and off (user, 2026-11-29: 「끄고 켜는 건지 몰랐어」).
    private var shape: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("흐름의 변화")
                .font(.dense(.caption).weight(.semibold))
                .foregroundStyle(.secondary)
            Toggle(isOn: Binding(get: { journey }, set: { on in
                journey = on
                avoiding = []
                recompute()
            })) {
                Label("도착점 두기", systemImage: "smallcircle.filled.circle")
                    .font(.dense(.subheadline))
            }
            .tint(.accentColor)
            .accessibilityHint("흐름이 점에서 도착점으로 옮겨 갑니다")
            if onWheel {
                // In the menus' place, at their height: what the two
                // dots make the flow's themes.
                let asked = turn
                HStack(spacing: 6) {
                    if let from = asked.from, let to = asked.to {
                        Text("\(from) → \(to)")
                            .font(.dense(.subheadline).weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                        Text("점과 도착점이 놓인 주제")
                    } else {
                        Text(journey ? "도착점을 다른 주제에 두면 흐름의 주제가 바뀝니다"
                                     : "도착점을 두면 한 주제에서 다른 주제로 옮겨 갑니다")
                    }
                }
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 30)
            } else {
                ChipFlow(spacing: 6, lineSpacing: 6) {
                    themeMenu("앞 주제", picked: turnFrom) { turnFrom = $0 }
                    Image(systemName: "arrow.right")
                        .font(.dense(.caption).weight(.bold)).foregroundStyle(.tertiary)
                        .frame(height: 30)
                    themeMenu("뒤 주제", picked: turnTo) { turnTo = $0 }
                }
            }
        }
    }

    private func themeMenu(_ label: String, picked: String, pick: @escaping (String) -> Void) -> some View {
        let on = themeNames.contains(picked)
        return Menu {
            Button { pick(""); avoiding = []; recompute() } label: {
                if on { Text("정하지 않음") } else { Label("정하지 않음", systemImage: "checkmark") }
            }
            ForEach(themeNames, id: \.self) { name in
                Button { pick(name); avoiding = []; recompute() } label: {
                    if name == picked { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(on ? picked : label).fontWeight(on ? .semibold : .regular)
                Image(systemName: "chevron.up.chevron.down").font(.dense(.caption2))
            }
            .font(.dense(.subheadline))
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color(.secondarySystemBackground), in: Capsule())
        }
        .accessibilityLabel("\(label): \(on ? picked : "정하지 않음")")
    }

    // MARK: The knobs

    /// One list under one name (user, 2026-11-29): five ways two songs
    /// join, and 「많이 부름」, which is not a join but which songs come up
    /// at all — most of a songbook is sung by no one, and a song the
    /// congregation knows is good to sing again. It had a heading of its
    /// own, 「고르는 곡」, that made one knob look like another kind of
    /// thing; to the person turning them they are all what the next song
    /// is chosen by.
    private var knobs: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("다음 곡을 고르는 기준")
                .font(.dense(.caption).weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(CatalogSpace.Link.allCases) { link in
                HStack(spacing: 8) {
                    Label(link.title, systemImage: link.symbol)
                        .font(.dense(.caption))
                        .frame(width: Self.knobLabel, alignment: .leading)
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
            HStack(spacing: 8) {
                Label("많이 부름", systemImage: "person.3.sequence")
                    .font(.dense(.caption))
                    .frame(width: Self.knobLabel, alignment: .leading)
                Slider(value: $useShown, in: 0...1) { editing in
                    guard !editing else { return }
                    use = useShown
                    avoiding = []
                    recompute()
                }
                .accessibilityLabel("많이 부름")
                Text(level(useShown))
                    .font(.dense(.caption2))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .trailing)
            }
            .frame(height: 30)
        }
    }

    /// Wide enough for the longest knob's name, 「작곡가·앨범」.
    private static let knobLabel: CGFloat = 104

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
                    if at > 0 { join(step, turns: at == CatalogSpace.turning(flow.count) && flow.count == 6) }
                    row(space, step: step, number: at + 1)
                }
            }
            Text((anchor == nil
                  ? (journey ? "점에서 도착점으로 옮겨 가며, 켠 기준으로 이어지는 곡을 골랐습니다. 점을 옮기거나 기준을 바꾸면 흐름이 바뀝니다."
                             : "지도의 점 가까이에서, 켠 기준으로 이어지는 곡을 골랐습니다. 점을 옮기거나 기준을 바꾸면 흐름이 바뀝니다.")
                  : "고른 곡에서 시작한 흐름입니다. 점을 옮기면 다시 점에서 시작합니다.")
                 + (use >= 0.05 ? " 많이 부름: 여러 팀과 우리 팀이 자주 부른 곡이 먼저 나옵니다 — 부르지 않은 곡도 빠지지는 않습니다." : ""))
                .font(.dense(.caption))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Between two songs: why the second follows, and how the key moves.
    private func join(_ step: CatalogSpace.Step, turns: Bool) -> some View {
        // The knob is 「작곡가·앨범」; a join says which of the two it was.
        let parts = step.reasons.filter { $0.link != .key }.map { reason in
            guard reason.link == .people else { return "\(reason.link.title) · \(reason.text)" }
            return reason.text == CatalogSpace.sameAlbum ? reason.text : "\(CatalogSpace.sameWriter) · \(reason.text)"
        }
        // Where the flow turns from its first theme to its second.
        let turning: String? = {
            let asked = turn
            guard turns, let from = asked.from, let to = asked.to, from != to else { return nil }
            return "\(from) → \(to)"
        }()
        return HStack(spacing: 6) {
            Image(systemName: "arrow.down")
                .font(.dense(.caption2).weight(.bold))
                .foregroundStyle(.tertiary)
                .frame(width: 26)
            if let turning {
                Text(turning).fontWeight(.bold).foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
            }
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
                        let line = [song.key?.name, song.sungBy > 1 ? "\(song.sungBy)팀이 부름" : nil, song.label,
                                    song.teamSung > 0 ? "팀 \(song.teamSung)번" : nil]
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
                if let p = positions(space)[step.song] { dotX = p.x; dotY = p.y }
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
        if let p = positions(space)[i] { dotX = p.x; dotY = p.y }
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

/// The wheel's slices under the dots: each theme a faint wedge, its
/// name outside the rim. Low in contrast on purpose (user, 2026-11-29) —
/// the songs and the flow are what is read; the slices say where one is.
private struct ThemeWheelSlices: View, Equatable {
    let sectors: [ThemeWheel.Sector]
    let ground: CGRect

    var body: some View {
        Canvas { context, _ in
            let centre = CGPoint(x: ground.midX, y: ground.midY), radius = ground.width / 2
            for (at, sector) in sectors.enumerated() {
                // 0 turns is the top, clockwise; Canvas angles run from
                // the right, clockwise on screen.
                let from = Angle.degrees(sector.from * 360 - 90), to = Angle.degrees(sector.to * 360 - 90)
                var wedge = Path()
                wedge.move(to: centre)
                wedge.addArc(center: centre, radius: radius, startAngle: from, endAngle: to, clockwise: false)
                wedge.closeSubpath()
                let hue = sector.mid
                context.fill(wedge, with: .color(Color(hue: hue, saturation: 0.55, brightness: 0.85)
                    .opacity(at % 2 == 0 ? 0.20 : 0.12)))
                let angle = sector.mid * 2 * Double.pi
                let name = CGPoint(x: centre.x + (radius + 14) * sin(angle), y: centre.y - (radius + 14) * cos(angle))
                context.draw(Text(sector.theme).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary),
                             at: name)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
    /// A number on the page laid open (NumberIndexBar).
    @State private var at = 1
    @Environment(\.horizontalSizeClass) private var sizeClass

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
        let all = songs
        // The whole book: by its number index, a page at a time
        // (NumberPages) — what was typed is already few. A song the book
        // has under no number stands on the last page.
        let paged = text.trimmingCharacters(in: .whitespaces).isEmpty
        let pages = NumberPages(numbers: paged ? all.compactMap(\.no) : [], size: NumberIndexBar.size(sizeClass))
        let open = pages.page(holding: at)
        let last = open == pages.pages.count - 1
        let shown = pages.pages.isEmpty ? Array(all.indices)
            : all.indices.filter { i in all[i].no.map { pages.holds(open, $0) } ?? last }
        let playable = shown.prefix(200).compactMap { i in video(all[i].song).map { (title: all[i].song.title, video: $0) } }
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

            if !pages.pages.isEmpty { NumberIndexBar(pages: pages, at: $at) }

            HStack(alignment: .firstTextBaseline) {
                if pages.pages.indices.contains(open) {
                    Text(pages.pages[open].title).font(.dense(.title3).weight(.bold).monospacedDigit())
                }
                Spacer(minLength: 8)
                Button {
                    onPlay(playable)
                } label: {
                    Label("\(pages.pages.isEmpty ? "번호 순서로" : "이 쪽") 이어 듣기 · 영상 있는 \(playable.count)곡",
                          systemImage: "play.fill")
                        .font(.dense(.subheadline).weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(playable.isEmpty)
            }
            .padding(.horizontal, 16)

            if pages.pages.isEmpty {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown, id: \.self) { i in row(all, at: i) }
                }
            } else {
                PageColumns(items: shown, columns: NumberIndexBar.columns(sizeClass)) { _, i in row(all, at: i) }
                NumberPageTurn(pages: pages, at: $at)
            }
        }
    }

    /// A song's row, and before it the numbers the catalog does not have
    /// between it and the song before — also the song before on the page
    /// before, so a page that starts after a gap says so.
    @ViewBuilder
    private func row(_ all: [(no: Int?, song: SongCatalog.Song)], at i: Int) -> some View {
        let pair = all[i]
        if text.isEmpty, i > 0, let gap = Self.gap(after: all[i - 1].no, before: pair.no) {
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

// MARK: - A worship team's songs and albums

/// The catalog's worship teams, and the one picked as its songs — what its
/// channel has a video of and what its albums hold, the newest first — or,
/// narrowed to 「앨범」, as its albums. It was the albums alone, and named
/// 「팀 앨범」: a team with a hundred songs on its channel and six singles
/// read as a team of six songs, the one sung that week not among them
/// (user, 2026-11-29: 「팀별로 채널 영상의 곡도 보이게 … 앨범을 그 안에서
/// 필터가 되도록」). The number beside a team is its songs.
///
/// The albums:
/// a card an album — its picture, name, year, kind and how many songs —
/// the newest first, so a team of forty albums is seen at once and not
/// read through as forty lists of songs (user, 2026-11-29: 「앨범이 많은
/// 그룹들이 있어 … 앨범당 카드를 먼저 보여줄까? 아님 폴딩?」). Both: the
/// cards come first, and a card pressed opens its songs under its own row
/// of cards — one album open at a time, the rest folded. Kinds (정규,
/// 라이브, EP …) narrow a team of many; singles are one card (TeamAlbums).
///
/// iPad: five cards to a row and an album's songs in two columns. iPhone:
/// two cards to a row, one column.
struct CatalogTeamsView: View {
    let catalog: SongCatalog
    let built: SongIndex.Built
    let onOpen: (SongIndex.Entry) -> Void
    let onCatalog: (SongCatalog.Song) -> Void
    let onPlay: ([(title: String, video: String)]) -> Void

    @Kept("catalog.team") private var team = ""
    /// 「songs」, every song of the team's, or 「albums」, its albums.
    @Kept("catalog.teamShow") private var show = "songs"
    /// How many of a team's songs are laid out; 「더 보기」 adds a page.
    @State private var songsShown = CatalogTeamsView.songsAPage
    /// A team's songs are rows that are not lazy (PageColumns), so they
    /// come a page at a time: the largest team has five hundred.
    private static let songsAPage = 60
    /// The album whose songs are open, and the kind shown — of this team.
    @State private var open: String?
    @State private var kind: TeamAlbums.Kind?
    /// Read from the catalog once, not at every draw.
    @State private var model: TeamAlbums?
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// A team with more albums than this is given its kinds to narrow by.
    private static let albumsBeforeKinds = 8

    var body: some View {
        let all = model?.teams ?? []
        let picked = all.first { $0.id == team } ?? all.first
        VStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: 0)
                .onAppear { if model == nil { model = TeamAlbums(catalog: catalog, videos: VideoIndex.bundled) } }
            let content = ForEach(all) { item in
                let on = picked?.id == item.id
                Button {
                    team = item.id
                    open = nil; kind = nil; songsShown = Self.songsAPage
                } label: {
                    HStack(spacing: 4) {
                        Text(item.name).font(.dense(.caption).weight(.medium)).lineLimit(1)
                        Text("\(item.songs)").font(.dense(.caption2).monospacedDigit())
                            .foregroundStyle(on ? Color.white.opacity(0.8) : Color.secondary)
                    }
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(on ? Color.accentColor : Color(.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.name), \(item.songs)곡")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if sizeClass == .regular {
                ChipFlow(spacing: 6, lineSpacing: 6) { content }.padding(.horizontal, 16)
            } else {
                // Some forty teams on one strip: the one picked is kept in
                // sight, or the albums below belong to a chip off the edge.
                ScrollViewReader { strip in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) { content }.padding(.horizontal, 16)
                    }
                    .onChange(of: picked?.id, initial: true) { _, id in
                        if let id { strip.scrollTo(id, anchor: .center) }
                    }
                }
            }
            if model != nil && all.isEmpty {
                Text("이 빌드의 카탈로그에는 워십팀의 곡이 없습니다.")
                    .font(.dense(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 16)
            }
            if let picked { page(of: picked) }
        }
    }

    /// A team: its name, 「곡 | 앨범」 where it has albums, and the one shown.
    @ViewBuilder
    private func page(of team: TeamAlbums.Team) -> some View {
        // A team with no albums has only its songs, whatever was last shown.
        let albumsShown = show == "albums" && !team.albums.isEmpty
        HStack(alignment: .firstTextBaseline) {
            Text(team.name).font(.dense(.title3).weight(.bold)).lineLimit(1)
            Text(team.albums.isEmpty ? "\(team.songs)곡" : "\(team.songs)곡 · \(team.albumsLabel.name) \(team.albumsLabel.count)")
                .font(.dense(.caption)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        if !team.albums.isEmpty {
            HStack(spacing: 6) {
                kindChip("곡", count: team.songs, on: !albumsShown) { show = "songs"; open = nil }
                kindChip(team.albumsLabel.name, count: team.albumsLabel.count, on: albumsShown) { show = "albums"; open = nil }
            }
            .padding(.horizontal, 16)
        }
        if albumsShown { albums(of: team) } else { songs(of: team) }
    }

    /// Every song of the team's, newest first, each by its year; a page of
    /// them, and 「더 보기」 for the next.
    @ViewBuilder
    private func songs(of team: TeamAlbums.Team) -> some View {
        let shown = Array(team.all.prefix(songsShown))
        let playable = team.playable
        HStack {
            Button { onPlay(Array(playable.prefix(200))) } label: {
                Label("이어 듣기", systemImage: "play.fill").font(.dense(.subheadline).weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(playable.isEmpty)
            .accessibilityLabel("\(team.name) 곡 이어 듣기")
            Text("최근에 부른 곡부터").font(.dense(.caption)).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        PageColumns(items: shown, columns: sizeClass == .regular ? 2 : 1) { _, track in
            CatalogSongRow(catalog: catalog, built: built, song: track.song, lead: track.lead,
                           hasVideo: track.video != nil, onOpen: onOpen, onCatalog: onCatalog)
        }
        if team.all.count > shown.count {
            Button { songsShown += Self.songsAPage } label: {
                Text("\(team.all.count - shown.count)곡 더 보기").font(.dense(.subheadline).weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func albums(of team: TeamAlbums.Team) -> some View {
        let kinds = TeamAlbums.Kind.allCases.filter { kind in team.albums.contains { $0.kind == kind } }
        let narrowed = team.albums.count > Self.albumsBeforeKinds && kinds.count > 1
        let shown = narrowed && kind != nil ? team.albums.filter { $0.kind == kind } : team.albums
        if narrowed {
            ChipFlow(spacing: 6, lineSpacing: 6) {
                kindChip("전체", count: team.albums.count, on: kind == nil) { kind = nil; open = nil }
                ForEach(kinds, id: \.self) { item in
                    kindChip(item.title, count: team.albums.filter { $0.kind == item }.count, on: kind == item) {
                        kind = item; open = nil
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        // Rows of cards; the open album's songs under the row its card is
        // in. Plain rows in a lazy column: a lazy row inside one hung the
        // Mac (SongCardRow).
        let across = sizeClass == .regular ? 5 : 2
        let rows = stride(from: 0, to: shown.count, by: across).map { Array(shown[$0..<min($0 + across, shown.count)]) }
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(row) { album in card(album).frame(maxWidth: .infinity, alignment: .topLeading) }
                    ForEach(Array(row.count..<across), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                .padding(.horizontal, 16)
                if let album = row.first(where: { $0.id == open }) { songs(of: album) }
            }
        }
    }

    private func kindChip(_ title: String, count: Int, on: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                Text(title).font(.dense(.caption).weight(.medium))
                Text("\(count)").font(.dense(.caption2).monospacedDigit())
                    .foregroundStyle(on ? Color.accentColor.opacity(0.8) : Color.secondary)
            }
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().strokeBorder(on ? Color.accentColor : Color(.separator), lineWidth: on ? 1.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 「2023 · 라이브 · 12곡」.
    private func caption(_ album: TeamAlbums.Album) -> String {
        [album.year.map(String.init), album.kind == .single ? nil : album.kind.title, "\(album.tracks.count)곡"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func card(_ album: TeamAlbums.Album) -> some View {
        let on = open == album.id
        return Button { open = on ? nil : album.id } label: {
            VStack(alignment: .leading, spacing: 5) {
                Color(.secondarySystemBackground)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        if let cover = album.cover,
                           let url = URL(string: "https://i.ytimg.com/vi/\(cover)/mqdefault.jpg") {
                            CachedAsyncImage(url: url) { phase in
                                if case .success(let image) = phase { image.resizable().scaledToFill() } else { blank(album) }
                            }
                        } else {
                            blank(album)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: on ? 3 : 0))
                Text(album.title)
                    .font(.dense(.footnote).weight(.semibold))
                    .foregroundStyle(on ? Color.accentColor : Color.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                Text(caption(album)).font(.dense(.caption2)).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(album.title), \(caption(album))")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Where an album has no picture: no video of any of its songs.
    private func blank(_ album: TeamAlbums.Album) -> some View {
        Image(systemName: album.kind == .single ? "music.note" : "opticaldisc")
            .font(.title2)
            .foregroundStyle(.tertiary)
    }

    /// The open album's songs, as wide as the page, under its row of cards.
    private func songs(of album: TeamAlbums.Album) -> some View {
        let playable = album.playable
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.title).font(.dense(.subheadline).weight(.semibold)).lineLimit(2)
                    Text(caption(album)).font(.dense(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    onPlay(playable)
                } label: {
                    Label("이어 듣기", systemImage: "play.fill").font(.dense(.subheadline).weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(playable.isEmpty)
                .accessibilityLabel("\(album.title) 이어 듣기")
                Button { open = nil } label: {
                    Image(systemName: "chevron.up").font(.dense(.subheadline).weight(.semibold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("접기")
            }
            .padding(.horizontal, 16)
            PageColumns(items: album.tracks, columns: sizeClass == .regular ? 2 : 1) { _, track in
                CatalogSongRow(catalog: catalog, built: built, song: track.song, lead: track.lead,
                               hasVideo: track.video != nil, onOpen: onOpen, onCatalog: onCatalog)
            }
        }
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemBackground)))
        .padding(.horizontal, 8)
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
                    let line = ([key] + [catalog.knownFor(song), books >= 2 ? "찬양집 \(books)권" : nil])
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
