//
//  ScriptureLensView.swift
//  SolaPraise
//
//  The 찬양 tab's 「말씀」 lens: songs made from a passage (SongScripture),
//  chosen by book and then chapter — 시편 → 18편 — and played along as
//  they stand, the songs of one passage one after another.
//
//  Like the 찬송가 lens it shows the catalog's songs, sung by the team or
//  not: a song is chosen by the passage it sings, not by what the feed
//  happens to hold. A song the index has opens its page; one it does not,
//  the catalog's page of it.
//
//  The chips: on iPhone a row that scrolls sideways, on iPad wrapped. The
//  chapter row comes only with a book picked, so the songs below never
//  move when a chapter is picked or cleared. No animation.
//

import SwiftUI

extension SongScripture {
    /// The bundled catalog's, read once: the catalog does not change while
    /// the app runs.
    static let bundled: SongScripture? = SongCatalog.bundled.map(SongScripture.init)
}

struct ScriptureLensView: View {
    let scripture: SongScripture
    let catalog: SongCatalog
    let built: SongIndex.Built
    /// A video to play of a song: the feed's, else a team's in the catalog.
    let video: (SongCatalog.Song) -> String?
    let onOpen: (SongIndex.Entry) -> Void
    let onCatalog: (SongCatalog.Song) -> Void
    /// The songs shown that have something to play, in order: (title, video).
    let onPlay: ([(title: String, video: String)]) -> Void

    @State private var book: String?
    @State private var chapter: Int?
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let songs = scripture.songs(book: book, chapter: chapter)
        let playable = songs.compactMap { pair in video(pair.item.song).map { (title: pair.item.song.title, video: $0) } }
        VStack(alignment: .leading, spacing: 10) {
            chips(scripture.books.map { ($0.code, $0.name, $0.songs) }, picked: book) { code in
                book = book == code ? nil : code
                chapter = nil
            }
            if let book {
                let psalm = book == "PSA"
                chips(scripture.chapters(of: book).map { (String($0.number), $0.title(psalm: psalm), $0.songs) },
                      picked: chapter.map(String.init), all: "모든 \(psalm ? "편" : "장")") { number in
                    let n = number.flatMap(Int.init)
                    chapter = chapter == n ? nil : n
                }
            }

            // Only of a book or a chapter picked. Over every passage at
            // once — 「말씀으로 만든 찬양 이어 듣기」, 440 songs from Genesis
            // on — it was a queue nobody chooses (user, 2026-11-29:
            // 「필요없는 기능. 없애」).
            if book != nil {
                playBar(count: playable.count, total: songs.count) { onPlay(playable) }
                    .padding(.horizontal, 16)
            }

            if songs.isEmpty {
                Text("이 빌드의 찬양집에는 말씀이 적힌 곡이 없습니다.")
                    .font(.dense(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(songs, id: \.item.id) { pair in
                    row(pair.item, passage: pair.passage)
                    Divider().padding(.leading, 88)
                }
            }

            Text("악보에 적힌 말씀과, 가사나 모티브가 된 말씀입니다. 추정일 뿐인 것은 곡 화면에만 나옵니다.")
                .font(.dense(.caption))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 16)
        }
    }

    // MARK: - Chips

    /// One row of chips with their counts; `all` first when given, picking
    /// nothing. Tapping the picked chip again clears it.
    @ViewBuilder
    private func chips(_ items: [(id: String, title: String, count: Int)], picked: String?,
                       all: String? = nil, pick: @escaping (String?) -> Void) -> some View {
        let content = Group {
            if let all { chip(all, count: nil, on: picked == nil) { pick(nil) } }
            ForEach(items, id: \.id) { item in
                chip(item.title, count: item.count, on: picked == item.id) { pick(item.id) }
            }
        }
        if sizeClass == .regular {
            ChipFlow(spacing: 6, lineSpacing: 6) { content }
                .padding(.horizontal, 16)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { content }
                    .padding(.horizontal, 16)
            }
        }
    }

    private func chip(_ title: String, count: Int?, on: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                Text(title).font(.dense(.caption).weight(.medium))
                if let count {
                    Text("\(count)")
                        .font(.dense(.caption2).monospacedDigit())
                        .foregroundStyle(on ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(on ? Color.accentColor : Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - Play along

    private func playBar(count: Int, total: Int, play: @escaping () -> Void) -> some View {
        Button(action: play) {
            HStack(spacing: 10) {
                Image(systemName: "play.fill")
                    .font(.dense(.subheadline))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(count > 0 ? Color.accentColor : Color.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.dense(.subheadline).weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(count == total ? "\(count)곡 · 말씀 순서로" : "\(count)곡 · 말씀 순서로 · 영상 없는 \(total - count)곡은 건너뜀")
                        .font(.dense(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
    }

    /// 「시편 18편의 찬양 이어 듣기」, 「시편의 찬양…」.
    private var title: String {
        guard let book, let name = scripture.books.first(where: { $0.code == book })?.name else {
            return "찬양 이어 듣기"
        }
        guard let chapter else { return "\(name)의 찬양 이어 듣기" }
        return "\(name) \(chapter)\(book == "PSA" ? "편" : "장")의 찬양 이어 듣기"
    }

    // MARK: - Rows

    private func row(_ item: SongScripture.Item, passage: ScriptureReference.Passage) -> some View {
        let entry = built.entry(catalog: item.song.id)
        let sung = entry?.timesSung(before: Date()) ?? 0
        return Button {
            if let entry { onOpen(entry) } else { onCatalog(item.song) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(SongScripture.short(passage))
                    .font(.dense(.caption).monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 60, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.song.title)
                        .font(.dense(.body))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    let line = details(item, entry: entry, shown: passage)
                    if !line.isEmpty {
                        Text(line)
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if sung > 0 {
                    SongTag(text: "팀 \(sung)번", tint: .accentColor)
                } else if video(item.song) != nil {
                    Image(systemName: "play.rectangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("영상 있음")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 「A · 찬송가 23장 · 송영 · 사 6:3」: its key, hymn number, first
    /// theme, and the other passages it sings.
    private func details(_ item: SongScripture.Item, entry: SongIndex.Entry?, shown: ScriptureReference.Passage) -> String {
        var parts: [String] = []
        if let key = entry?.key ?? catalog.lentKey(item.song).flatMap(SongKey.init) { parts.append(key.name) }
        if let number = catalog.hymnalNumber(item.song) { parts.append("찬송가 \(number)장") }
        // The app's theme — the team's, else the catalog's topic as one
        // (「Comfort」 is 위로) — else a hymnal topic as printed (「어린이」).
        let topics = item.song.themes ?? []
        let mapped = PassageThemes.themes(fromTopics: topics)
        if let theme = entry?.themes.first ?? (mapped.facts + mapped.read).first
            ?? topics.first(where: { !$0.unicodeScalars.allSatisfy(\.isASCII) }) {
            parts.append(theme)
        }
        let others = item.passages.filter { $0 != shown }.prefix(2).map(SongScripture.short)
        parts.append(contentsOf: others)
        return parts.joined(separator: " · ")
    }
}
