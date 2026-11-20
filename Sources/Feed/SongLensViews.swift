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
            if !entry.confirmedThemes.isEmpty || !entry.suggestedThemes.isEmpty {
                HStack(spacing: 3) {
                    ForEach(entry.confirmedThemes.prefix(2), id: \.self) { SongTag(text: $0) }
                    ForEach(entry.suggestedThemes.prefix(max(0, 2 - entry.confirmedThemes.count)), id: \.self) {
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
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(shelves) { shelf in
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
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(shelf.entries.prefix(Self.perShelf)) { entry in
                                    SongCardButton(entry: entry, width: sizeClass == .regular ? 200 : 150,
                                                   onListen: { onListen(entry) },
                                                   onOpen: { onOpen(entry) })
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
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
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(found.prefix(40)) { entry in
                            SongCardButton(entry: entry, width: sizeClass == .regular ? 200 : 150,
                                           onListen: { onListen(entry) },
                                           onOpen: { onOpen(entry) })
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }
}
