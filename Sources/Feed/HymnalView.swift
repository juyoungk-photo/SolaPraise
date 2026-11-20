//
//  HymnalView.swift
//  SolaPraise
//
//  The 찬양 tab's 「찬송가」 lens: every hymn of the 새찬송가 by number,
//  sung by the team or not — narrowed by the hymnal's own topics, or by a
//  number or a word typed — each with its key, its 통일 number, and
//  whether the team has sung it or a video of it is here.
//
//  WHY: a hymn is chosen from the hymnal — 「성탄 찬송」, 「288장」 —
//  not from what the feed happens to hold. The other lenses show the
//  songs the app has met; a 찬송가 the team has never sung is still one
//  to choose (user, 2026-11-19: 「찬송가는 가끔 선택하여 볼 필요가 있어 —
//  어떤 찬송가가 있는지」). Other sources stay attributes of a song, not
//  lists of their own.
//
//  The same on iPhone and iPad: rows as wide as the column, the topics a
//  row of chips above them that scrolls sideways.
//

import SwiftUI

struct HymnalView: View {
    let catalog: SongCatalog
    let built: SongIndex.Built
    /// A hymn the index has: its 별자리.
    let onOpen: (SongIndex.Entry) -> Void
    /// A hymn it does not: the catalog's page of it.
    let onCatalog: (SongCatalog.Song) -> Void

    @State private var topic: String?
    @State private var text = ""

    var body: some View {
        let hymns = shown
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("장 번호·제목", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !text.isEmpty {
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("지우기")
                }
            }
            .font(.dense(.subheadline))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
            .padding(.horizontal, 16)

            // One row that scrolls sideways: the hymnal has some sixty
            // topics, and wrapped they pushed every hymn off the screen.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                ForEach(topics, id: \.name) { item in
                    let on = topic == item.name
                    Button { topic = on ? nil : item.name } label: {
                        Text(item.name)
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
            }

            Text(hymns.isEmpty ? "맞는 찬송가가 없습니다." : "새찬송가 \(hymns.count)장")
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(hymns) { hymn in
                    row(hymn)
                    Divider().padding(.leading, 64)
                }
            }
        }
    }

    /// The hymnal's topics that hold a few hymns — 「탄생」, 「부활」 — in
    /// the hymnal's order; one hymn's topic is no way to choose.
    private var topics: [(name: String, count: Int)] {
        catalog.hymnalTopics.filter { $0.count >= 5 }
    }

    private var shown: [SongCatalog.Hymn] {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        let number = Int(wanted.replacingOccurrences(of: "장", with: ""))
        let words = SongSearchSuggestions.normalised(wanted)
        return catalog.hymnal.filter { hymn in
            if let topic, !(hymn.song.themes ?? []).contains(topic) { return false }
            guard !wanted.isEmpty else { return true }
            if let number { return String(hymn.number).hasPrefix(String(number)) }
            return hymn.song.names.contains { SongSearchSuggestions.normalised($0).contains(words) }
        }
    }

    private func entry(_ song: SongCatalog.Song) -> SongIndex.Entry? {
        built.entry(catalog: song.id)
    }

    private func row(_ hymn: SongCatalog.Hymn) -> some View {
        let entry = entry(hymn.song)
        let sung = entry?.timesSung(before: Date()) ?? 0
        return Button {
            if let entry { onOpen(entry) } else { onCatalog(hymn.song) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(hymn.number)")
                    .font(.dense(.subheadline).monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    Text(hymn.song.title)
                        .font(.dense(.body))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Text(details(hymn, entry: entry))
                        .font(.dense(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if sung > 0 {
                    SongTag(text: "팀 \(sung)번", tint: .accentColor)
                } else if entry?.videos.isEmpty == false || catalog.video(hymn.song) != nil {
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

    /// 「G · 통일 204 · 성도의 생애」.
    private func details(_ hymn: SongCatalog.Hymn, entry: SongIndex.Entry?) -> String {
        var parts: [String] = []
        if let key = entry?.key ?? catalog.lentKey(hymn.song).flatMap(SongKey.init) { parts.append(key.name) }
        if let unified = catalog.unifiedNumber(hymn.song) { parts.append("통일 \(unified)") }
        if let theme = hymn.song.themes?.first { parts.append(theme) }
        return parts.joined(separator: " · ")
    }
}
