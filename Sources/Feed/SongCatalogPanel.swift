//
//  SongCatalogPanel.swift
//  SolaPraise
//
//  What the song catalog (SongCatalog) knows of one song, under its
//  별자리: its other and English titles, who wrote and translated it,
//  where a songbook numbers it, the keys its charts are in, the scripture
//  printed over it, the teams and albums that sang it — and the songs the
//  catalog connects it to: one medley, one album, one original, one
//  chapter, one composer.
//
//  WHY: the 별자리's lines come from the team's own history and the
//  leader's tags; a song the team has sung twice has few. The catalog
//  knows the song from outside — the songbooks and the worship teams —
//  and its lines reach songs the team has not sung yet.
//
//  Shows nothing when the build has no catalog (a fresh clone) or the
//  catalog does not know the song: it adds to a screen, never empties one.
//  The same on iPhone and iPad: a block of text and rows, as wide as the
//  screen it is on.
//

import SwiftUI

struct SongCatalogPanel: View {
    let title: String
    /// The catalog's song, when the caller already knows it — the index
    /// matched it under the team's title (SongIndex.Entry.catalogID).
    var songID: String? = nil
    /// A song it connects to was tapped.
    var onOpen: (SongCatalog.Song) -> Void = { _ in }
    /// Play a video of the song: its id and the song's title.
    var onPlay: ((String, String) -> Void)? = nil
    var catalog: SongCatalog? = SongCatalog.bundled

    var body: some View {
        if let catalog, let song = songID.flatMap(catalog.song) ?? catalog.match(title)?.song {
            content(catalog, song)
        }
    }

    private func content(_ catalog: SongCatalog, _ song: SongCatalog.Song) -> some View {
        let related = catalog.related(to: song, limit: 14)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical").foregroundStyle(.secondary)
                Text("찬양 카탈로그").font(.dense(.headline))
                Spacer()
                if let onPlay, let video = catalog.video(song) {
                    Button { onPlay(video, song.title) } label: {
                        Label("팀 영상", systemImage: "play.circle")
                    }
                    .buttonStyle(.bordered)
                    .font(.dense(.subheadline))
                }
            }
            facts(catalog, song)
            keys(song)
            if !related.isEmpty { links(related) }
            Text(sourceLine(catalog, song))
                .font(.dense(.caption2))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Facts

    @ViewBuilder
    private func facts(_ catalog: SongCatalog, _ song: SongCatalog.Song) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if SongCatalog.key(song.title) != SongCatalog.key(title) {
                row("제목", song.title)
            }
            let others = (song.variants ?? []).filter { SongCatalog.key($0) != SongCatalog.key(title) }
            if !others.isEmpty { row("다른 제목", others.prefix(4).joined(separator: " · ")) }
            if let english = song.english, !english.isEmpty { row("영어", english.prefix(2).joined(separator: " · ")) }
            if let by = song.by, !by.isEmpty { row("작사·작곡", by.prefix(4).joined(separator: ", ")) }
            if let translated = song.translated, !translated.isEmpty { row("번역", translated.joined(separator: ", ")) }
            let books = catalog.bookLabels(song) + (song.hymn.map { $0 > 0 ? ["찬송가 \($0)장"] : ["찬송가"] } ?? [])
            if !books.isEmpty { row("찬양집", books.joined(separator: " · ")) }
            let passages = catalog.passages(song)
            if !passages.isEmpty { row("말씀", passages.prefix(3).map(\.display).joined(separator: " · ")) }
            let teams = catalog.teams(song)
            if !teams.isEmpty { row("부른 팀", teams.prefix(4).joined(separator: " · ")) }
            let albums = catalog.albumLabels(song)
            if !albums.isEmpty { row("앨범", albums.prefix(2).joined(separator: "\n")) }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.dense(.subheadline))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    // MARK: - Keys and chords

    @ViewBuilder
    private func keys(_ song: SongCatalog.Song) -> some View {
        let original = song.originalKey.flatMap(SongKey.init)
        let charted = (song.keys ?? []).compactMap(SongKey.init).filter { $0 != original }
        if original != nil || !charted.isEmpty || song.harmony != nil {
            ChipFlow(spacing: 6) {
                if let original { SongTag(text: "원키 \(original.name)", tint: .accentColor) }
                ForEach(Array(charted.prefix(6).enumerated()), id: \.offset) { _, key in
                    SongTag(text: "악보 \(key.name)")
                }
                if let harmony = song.harmony {
                    SongTag(text: Self.level(harmony), tint: .purple)
                    ForEach(harmony.flavours.compactMap(Self.flavour), id: \.self) { SongTag(text: $0, tint: .purple) }
                }
            }
        }
    }

    /// From the chord drafts, so a guide: how many chords, how far from
    /// the plain ones.
    static func level(_ harmony: SongCatalog.Harmony) -> String {
        switch harmony.level {
        case "easy": return "쉬운 코드 \(harmony.distinct)개"
        case "rich": return "화성 풍부 \(harmony.distinct)개"
        default: return "코드 \(harmony.distinct)개"
        }
    }

    static func flavour(_ name: String) -> String? {
        switch name {
        case "sus": return "sus"
        case "maj7": return "maj7"
        case "m7": return "m7"
        case "7": return "7th"
        case "slash": return "분수코드"
        case "add": return "add"
        case "dim": return "dim"
        case "aug": return "aug"
        case "borrowed": return "차용화음"
        case "secondary": return "부속화음"
        default: return nil
        }
    }

    // MARK: - Links

    private func links(_ related: [SongCatalog.Related]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("카탈로그로 이어진 곡")
                .font(.dense(.subheadline).weight(.semibold))
                .padding(.top, 2)
            ForEach(related) { item in
                Button { onOpen(item.song) } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.song.title)
                                .font(.dense(.subheadline))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                SongTag(text: item.link.rawValue, tint: item.link.tint)
                                if !item.reason.isEmpty {
                                    Text(item.reason)
                                        .font(.dense(.caption2))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sourceLine(_ catalog: SongCatalog, _ song: SongCatalog.Song) -> String {
        let counts = catalog.chartCounts(song)
        var parts: [String] = []
        if counts.posts > 0 { parts.append("모은 악보 \(counts.posts)개") }
        if counts.books > 0 { parts.append("찬양집 \(counts.books)권") }
        if let sung = song.sung, !sung.isEmpty { parts.append("찬양팀 \(sung.count)곳") }
        return (parts + ["카탈로그 \(catalog.made)"]).joined(separator: " · ")
    }
}

extension SongCatalog.Link {
    var tint: Color {
        switch self {
        case .medley: return .accentColor
        case .album: return .orange
        case .original: return .green
        case .scripture: return .brown
        case .composer: return .teal
        }
    }
}

/// A catalog song the team's index does not have — reached from a
/// catalog link — on a sheet of its own, its own links followed in place.
struct SongCatalogSheet: View {
    let title: String
    var onPlay: ((String, String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    /// The catalog songs followed from it, by id: a title two songs share
    /// would open the wrong one again.
    @State private var trail: [SongCatalog.Song] = []

    private var current: String { trail.last?.title ?? title }

    var body: some View {
        NavigationStack {
            ScrollView {
                SongCatalogPanel(title: current, songID: trail.last?.id, onOpen: { trail.append($0) }, onPlay: onPlay)
                    .padding(.vertical, 12)
            }
            .navigationTitle(current)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if trail.isEmpty {
                        Button("닫기") { dismiss() }
                    } else {
                        Button { trail.removeLast() } label: { Label("이전 곡", systemImage: "chevron.backward") }
                    }
                }
            }
        }
    }
}
