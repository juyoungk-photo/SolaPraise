//
//  SongLensViews.swift
//  SolaPraise
//
//  The 찬양 tab looked at by song instead of by upload: shelves by theme,
//  key, 빠르기, place in the service or the team's memory of it (렌즈), and
//  a search that reads 「빠른 G 감사」 as what it asks for.
//
//  One layout on both devices — shelves scroll sideways, so an iPad shows
//  more of each and an iPhone fewer; the cards are a little wider on the
//  wide one.
//

import SwiftUI

/// A small label: a key, a 빠르기, a theme. A theme only suggested is
/// drawn with a dashed edge — the leader has not said it yet.
struct SongTag: View {
    let text: String
    var suggested = false
    var tint: Color = .secondary
    /// Over a picture — or the empty box where one would be — in either
    /// appearance: white on a dark backing.
    var onImage = false

    var body: some View {
        Text(text)
            .font(.dense(.caption2).weight(.medium))
            .foregroundStyle(onImage ? Color.white : tint)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(onImage ? Color.black.opacity(0.55) : suggested ? Color.clear : tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(suggested ? 0.5 : 0),
                                            style: StrokeStyle(lineWidth: 0.7, dash: [2.5])))
    }
}

extension Tempo {
    var tint: Color {
        switch self {
        case .fast: return .orange
        case .medium: return .accentColor
        case .slow: return .teal
        }
    }
}

/// Days since, said the way a team says it.
enum SongWhen {
    static func since(_ date: Date, now: Date = Date()) -> String {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                   to: Calendar.current.startOfDay(for: now)).day ?? 0
        if days < 0 { return "곧" }
        if days == 0 { return "오늘" }
        if days < 14 { return "\(days)일 전" }
        if days < 60 { return "\(days / 7)주 전" }
        if days < 365 { return "\(days / 30)개월 전" }
        return "\(days / 365)년 전"
    }
}

struct SongCard: View {
    let entry: SongIndex.Entry
    let thumbnail: URL?
    var width: CGFloat = 156
    var now = Date()

    /// As tall as a card of this width can be — the picture, a title of two
    /// lines, the themes when any card of the row has them, the line under
    /// them — and nothing drawn: what a row of cards is measured by
    /// (SongCardRow). The same stack as `body` below, in the same fonts:
    /// a line added to one is added to the other.
    struct Tallest: View {
        let width: CGFloat
        var themes = true

        var body: some View {
            VStack(alignment: .leading, spacing: 5) {
                Color.clear.frame(width: width, height: width * 9 / 16)
                Text("가\n가")
                    .font(.dense(.subheadline).weight(.medium))
                    .lineLimit(2)
                if themes { Color.clear.frame(height: 16) }
                Text("가")
                    .font(.dense(.caption2))
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(Color(.secondarySystemBackground))
                if let thumbnail {
                    CachedAsyncImage(url: thumbnail) { phase in
                        // Something drawn while it loads: with nothing there,
                        // the loader's task never started, and a card showed
                        // only a thumbnail another screen had already fetched.
                        if let image = phase.image { image.resizable().scaledToFill() } else { Color.clear }
                    }
                } else {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack(spacing: 3) {
                    if let key = entry.key { SongTag(text: key.name, onImage: true) }
                    if let pace = entry.tempo { SongTag(text: pace.rawValue, onImage: true) }
                }
                .padding(5)
            }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(entry.title)
                .font(.dense(.subheadline).weight(.medium))
                // Not reserving a second line: a one-line title left an
                // empty line above the themes (user, 2026-11-20).
                .lineLimit(2)
                .foregroundStyle(Color.primary)
            // Only when there are themes: an empty row was a gap.
            if !entry.themes.isEmpty {
                HStack(spacing: 3) {
                    ForEach(entry.statedThemes.prefix(2), id: \.self) { SongTag(text: $0) }
                    ForEach(entry.unconfirmedThemes.prefix(max(0, 2 - entry.statedThemes.count)), id: \.self) {
                        SongTag(text: $0, suggested: true)
                    }
                }
                .frame(height: 16, alignment: .leading)
            }
            Text(history)
                .font(.dense(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var history: String {
        if entry.isComing(after: now) { return "곧 부름" }
        if let last = entry.lastSung(before: now) {
            return "\(entry.timesSung(before: now))번 · 마지막 \(SongWhen.since(last, now: now))"
        }
        if entry.isNoted { return "정해 둔 곡 · 아직 안 부름" }
        return "영상 \(entry.videos.count)개"
    }
}

/// One lens's shelves, each a row that scrolls sideways.
struct SongShelvesView: View {
    let shelves: [SongIndex.Built.Shelf]
    let empty: String
    let onOpen: (SongIndex.Entry) -> Void
    let onPlay: ([SongIndex.Entry]) -> Void
    /// A card tapped: the song's versions played. The shelf's songs in a
    /// row are the ▶ at the end of its title (user, 2026-11-20).
    let onListen: (SongIndex.Entry) -> Void
    /// One shelf picked from the lens's chips (ShelfPicker): its songs
    /// all laid out, not a row to scroll sideways.
    var showsWhole = false

    @ObservedObject private var store = SongIndexStore.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// A shelf is a sample to choose from, not the whole list.
    private static let perShelf = 40

    var body: some View {
        if shelves.isEmpty {
            Text(empty)
                .font(.dense(.footnote))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        } else {
            // One shelf picked: a plain stack around its grid — the grid
            // is the lazy one, and a lazy stack of one shelf around it was
            // a lazy list inside a lazy list for nothing (SongCardRow).
            if showsWhole {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(shelves) { shelf($0) }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(shelves) { shelf($0) }
                }
            }
        }
    }

    private func shelf(_ shelf: SongIndex.Built.Shelf) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(shelf.title)
                    .font(.dense(.headline))
                if let subtitle = shelf.subtitle {
                    Text(subtitle)
                        .font(.dense(.caption))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if shelf.entries.contains(where: { !$0.videos.isEmpty }) {
                    Button { onPlay(shelf.entries) } label: {
                        Image(systemName: "play.circle")
                            .font(.title3)
                    }
                    .accessibilityLabel("\(shelf.title) 이어 듣기")
                }
            }
            .padding(.horizontal, 16)
            if showsWhole {
                // Near the row's sizes, chosen so the columns
                // all but fill an iPhone (2) and an iPad (4).
                let width: CGFloat = sizeClass == .regular ? 185 : 170
                LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width),
                                             spacing: 12, alignment: .top)],
                          alignment: .leading, spacing: 16) {
                    ForEach(shelf.entries) { entry in
                        SongCardButton(entry: entry, width: width,
                                       onListen: { onListen(entry) },
                                       onOpen: { onOpen(entry) })
                    }
                }
                .padding(.horizontal, 16)
            } else {
                SongCardRow(entries: Array(shelf.entries.prefix(Self.perShelf)),
                            width: sizeClass == .regular ? 200 : 150,
                            onListen: onListen, onOpen: onOpen)
            }
        }
    }
}

/// A lens's shelves as chips — 「전체」, then each theme or key — under the
/// pinned sets, as 최신 has its channel and length there: one tap shows
/// that shelf alone, 「전체」 all of them again (user, 2026-11-20).
struct ShelfPicker: View {
    let shelves: [SongIndex.Built.Shelf]
    @Binding var pick: String?
    var allTitle = "전체"

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(allTitle, count: nil, on: pick == nil) { pick = nil }
                ForEach(shelves) { shelf in
                    chip(shelf.title, count: shelf.entries.count, on: pick == shelf.title) {
                        pick = pick == shelf.title ? nil : shelf.title
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip(_ title: String, count: Int?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if let count {
                    Text("\(count)").monospacedDigit()
                        .foregroundStyle(on ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .font(.dense(.caption2).weight(.medium))
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(on ? Color.accentColor : Color(.secondarySystemBackground)))
            .overlay(Capsule().strokeBorder(on ? .clear : Color.primary.opacity(0.12), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 「찬양·곡 검색」 by a title: the songs it names, above the videos —
/// the team's and the feed's as cards, the catalog's others as rows — so
/// a song no followed channel uploaded is found too (audit 2026-11-20).
struct SongTitleResults: View {
    let text: String
    let onOpen: (SongIndex.Entry) -> Void
    let onListen: (SongIndex.Entry) -> Void
    let onCatalog: (SongCatalog.Song) -> Void
    let onPlayCatalog: (SongCatalog.Song, String) -> Void
    /// False under 「곡 찾기」, which already shows the team's songs as
    /// cards: only the catalog's others then.
    var showsEntries = true

    @ObservedObject private var store = SongIndexStore.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showsAll = false

    /// Catalog rows shown before 「더 보기」.
    private static let firstRows = 6

    /// The songs the text names: the team's and the feed's as entries, and
    /// the catalog's that are none of those.
    ///
    /// A medley's title is its songs: 「곡+곡」 typed, or taken from a
    /// suggestion, named no one song and showed no card — the songs it is
    /// made of, with every team's versions of each, are what is looked for
    /// (user, 2026-11-28).
    private func answer(_ catalog: SongCatalog?) -> (entries: [SongIndex.Entry], others: [SongCatalog.Song]) {
        let pieces = SongIndex.songParts(text, channel: nil)
        let asked = pieces.count > 1 ? pieces : [text]
        var foundIDs = Set<String>()
        let found = asked.flatMap { catalog?.search($0) ?? [] }.filter { foundIDs.insert($0.id).inserted }
        let wanteds = asked.map(SongCatalog.key).filter { $0.count >= 2 }
        let built = store.built
        // How well a title answers what was asked: it, beginning with it,
        // or having it inside — the best of a medley's songs.
        func rank(_ key: String) -> Int {
            wanteds.map { key == $0 ? 0 : key.hasPrefix($0) ? 1 : key.contains($0) ? 2 : 3 }.min() ?? 3
        }
        // The team's and the feed's: by its own title, or by a name the
        // catalog knows it by — its English title, a second title.
        let entries = wanteds.isEmpty || !showsEntries ? [] : built.entries.filter { entry in
            rank(SongCatalog.key(entry.title)) < 3 || entry.catalogID.map(foundIDs.contains) == true
        }.sorted { a, b in
            let (rx, ry) = (rank(SongCatalog.key(a.title)), rank(SongCatalog.key(b.title)))
            if rx != ry { return rx < ry }
            if a.isTeamSong != b.isTeamSong { return a.isTeamSong }
            return a.videos.count > b.videos.count
        }
        let known = Set(built.entries.compactMap(\.catalogID))
        return (entries, found.filter { !known.contains($0.id) })
    }

    var body: some View {
        let catalog = SongCatalog.bundled
        let (entries, others) = answer(catalog)
        if !entries.isEmpty || !others.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("곡").font(.dense(.headline))
                    Text([entries.isEmpty ? nil : "팀·영상 \(entries.count)",
                          others.isEmpty ? nil : "카탈로그 \(others.count)"].compactMap { $0 }.joined(separator: " · "))
                        .font(.dense(.caption))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                if !entries.isEmpty {
                    SongCardRow(entries: Array(entries.prefix(30)), width: sizeClass == .regular ? 200 : 150,
                                onListen: onListen, onOpen: onOpen)
                }
                if let catalog, !others.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(showsAll ? others : Array(others.prefix(Self.firstRows))) { song in
                            catalogRow(song, catalog)
                            Divider().padding(.leading, 16)
                        }
                        if others.count > Self.firstRows {
                            Button(showsAll ? "접기" : "카탈로그에서 \(others.count - Self.firstRows)곡 더") { showsAll.toggle() }
                                .font(.dense(.caption))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .onChange(of: text) { _, _ in showsAll = false }
        }
    }

    private func catalogRow(_ song: SongCatalog.Song, _ catalog: SongCatalog) -> some View {
        let video = catalog.video(song)
        let facts = [catalog.bookLabels(song).first, song.by?.first,
                     song.originalKey.map { "원키 \($0)" } ?? song.keys?.first.map { "\($0) 키" }]
            .compactMap { $0 }
        return HStack(spacing: 10) {
            Button { onCatalog(song) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.dense(.subheadline))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    if !facts.isEmpty {
                        Text(facts.joined(separator: " · "))
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let video {
                Button { onPlayCatalog(song, video) } label: {
                    Image(systemName: "play.circle").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel("\(song.title) 듣기")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// A song card as the 찬양 tab's lenses show it. A tap plays it, as a
/// video card does under 최신 — every lens's card going to the player,
/// not some to the player and some to the song page (user, 2026-11-20) —
/// with the song's other versions queued after. The song page is the ⓘ
/// in the corner, or a long press.
struct SongCardButton: View {
    let entry: SongIndex.Entry
    let width: CGFloat
    let onListen: () -> Void
    let onOpen: () -> Void

    @ObservedObject private var store = SongIndexStore.shared

    var body: some View {
        Button(action: onListen) {
            SongCard(entry: entry, thumbnail: store.thumbnail(entry), width: width)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button(action: onOpen) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color.black.opacity(0.55))
                    .padding(6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.title) 곡 화면")
        }
        .contextMenu {
            Button(action: onListen) { Label("듣기", systemImage: "play.fill") }
            Button(action: onOpen) { Label("곡 화면", systemImage: "info.circle") }
        }
    }
}

/// A row of song cards that scrolls sideways, each card made as the row
/// comes to it.
///
/// As tall as its tallest card can be, said before any card is made. A
/// lazy row by itself is as tall as the cards it has made so far: a first
/// card of one line cut 「영상 N개」 off the cards with themes after it,
/// and the list the row stood in was told a height that could change as
/// the row was scrolled — a lazy list inside a lazy list, each guessing at
/// the other. That shape, in the search results, is where the Mac placed
/// three sections four million times and never drew again (2026-11-27;
/// WorshipFeedView.searchScroll). The cards keep their own height, tops
/// in a line; what is reserved is under the shorter ones.
struct SongCardRow: View {
    let entries: [SongIndex.Entry]
    let width: CGFloat
    let onListen: (SongIndex.Entry) -> Void
    let onOpen: (SongIndex.Entry) -> Void

    var body: some View {
        SongCard.Tallest(width: width, themes: entries.contains { !$0.themes.isEmpty })
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(entries) { entry in
                            SongCardButton(entry: entry, width: width,
                                           onListen: { onListen(entry) },
                                           onOpen: { onOpen(entry) })
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
    }
}

/// 「beta」 in a dashed capsule: a feature kept only if it proves useful —
/// said beside its name rather than as words in a title (user, 2026-11-19).
struct BetaChip: View {
    var body: some View {
        Text("beta")
            .font(.dense(.caption2).weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2])))
            .accessibilityLabel("베타")
    }
}

/// 「빠른 G 감사」: what was asked, as chips to take off one by one, and the
/// songs that answer it — above the title search, which still runs.
struct SongFinderSection: View {
    let query: SongQuery
    let onChange: (String) -> Void
    let onOpen: (SongIndex.Entry) -> Void
    /// A card tapped: the song's versions played.
    let onListen: (SongIndex.Entry) -> Void

    @ObservedObject private var store = SongIndexStore.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let (found, unknown) = store.built.answer(query)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle.magnifyingglass")
                    .foregroundStyle(.tint)
                Text("곡 찾기")
                    .font(.dense(.headline))
                Text("\(found.count)곡")
                    .font(.dense(.caption))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(query.parts.enumerated()), id: \.offset) { index, part in
                        // A word no title has was left out: drawn struck through.
                        let ignored = unknown.contains(part.label)
                        Button { onChange(query.text(without: index)) } label: {
                            HStack(spacing: 3) {
                                Text(part.label).strikethrough(ignored)
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            }
                            .font(.dense(.caption).weight(.medium))
                            .foregroundStyle(ignored ? Color.secondary : Color.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(ignored ? Color.secondary.opacity(0.15) : Color.accentColor))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(ignored ? "\(part.label), 뺀 말, 지우기" : "\(part.label) 빼기")
                    }
                }
                .padding(.horizontal, 16)
            }
            if !unknown.isEmpty {
                Text("「\(unknown.joined(separator: "」 「"))」은 어느 곡 제목에도 없어 빼고 찾았습니다.")
                    .font(.dense(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
            if found.isEmpty {
                Text(store.isBuilding ? "곡을 모으는 중…" : "이 조건에 맞는 곡이 아직 없습니다. 칩을 하나 빼 보세요. 곡 화면이나 「주제·빠르기 정하기」에서 원키·빠르기·태그를 정해 두면 더 많이 찾습니다.")
                    .font(.dense(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                SongCardRow(entries: Array(found.prefix(40)), width: sizeClass == .regular ? 200 : 150,
                            onListen: onListen, onOpen: onOpen)
            }
        }
    }
}
