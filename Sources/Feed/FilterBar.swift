//
//  FilterBar.swift
//  SolaPraise
//
//  찬양's way of looking, pinned over the feed: every lens as a chip you
//  can see and tap — 최신, 주제, 말씀, 키, 찬송가, CCC 예배, 카탈로그
//  (SongIndex.Built.Lens.shown; 빠르기 and 자리 are down).
//  What narrows the 최신 feed — its length and one channel or saved
//  topic, each a menu — is a row of its own, under the pinned sets, just
//  over the feed it narrows (WorshipFeedFilters).
//
//  WHY: the lenses were in a 「보기」 menu, one tap and a read away, and
//  each is a way of choosing a song a leader reaches for often; the
//  channels were a long row of chips that pushed everything else out of
//  sight (user, 2026-11-19: 「각각을 빠르게 toggle할 수 있도록 보이게 —
//  채널 chip들은 한쪽으로 모으거나 dropbox처럼」). Now the lenses are the
//  row, and the channels gather into one menu beside the length. One topic
//  or one channel at a time — choosing either clears the other — and the
//  menu's chip says which.
//
//  The lens row never changes with the lens (user, 2026-11-20): the two
//  menus came and went with 최신, beside it on iPad and under it on
//  iPhone, so every lens tap moved the chips and the page. They belong to
//  the feed, not to the lenses.
//
//  The genre filter stays gone. It matched keywords in titles — "피아노",
//  "찬송가" — which worship uploads do not reliably put there. A saved topic
//  is the user's own words, and its results were fetched for it.
//
//  The same on iPhone and iPad: the lens row scrolls sideways where it
//  does not fit.
//

import SwiftUI

struct WorshipFilterRow: View {
    @Binding var lens: SongIndex.Built.Lens
    var draftCount = 0
    var openFlow: () -> Void = {}

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) { lenses() }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
        // The page ends under the row softly, not cut through the middle
        // of a line right under the chips (user, 2026-11-23: 「검색바와
        // 렌즈들 밑으로 지나가는 것이 이상해」). Drawn below the row's own
        // bounds, over the gap the page leaves there at rest — so nothing
        // shows until something scrolls up to it. The row itself is not
        // part of the page (WorshipFeedView.browseScroll): it does not
        // move with it, and nothing of the page shows through the chips.
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [Color(.systemBackground), Color(.systemBackground).opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fade)
                .offset(y: Self.fade)
                .allowsHitTesting(false)
        }
    }

    static let fade: CGFloat = 16

    /// The lens chips, then 담아 둔 곡 when there is any.
    @ViewBuilder
    private func lenses() -> some View {
        ForEach(SongIndex.Built.Lens.shown) { option in lensChip(option) }
        if draftCount > 0 {
            Divider().frame(height: 18).padding(.horizontal, 2)
            Button(action: openFlow) {
                Label("담아 둔 곡 \(draftCount)", systemImage: "tray.full")
                    .font(.dense(.caption2).weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("담아 둔 곡 \(draftCount)곡 흐름 보기")
        }
    }

    private func lensChip(_ option: SongIndex.Built.Lens) -> some View {
        let on = lens == option
        return Button { lens = option } label: {
            HStack(spacing: 4) {
                Image(systemName: option.symbol)
                Text(option.title)
                if option == .catalog { BetaChip() }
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

/// What narrows the 최신 feed: one channel or saved topic, and the length.
/// Over the feed, under the pinned sets — not in the lens row, which stays
/// the same whatever the lens (user, 2026-11-20).
struct WorshipFeedFilters: View {
    let channels: [Channel]
    let topics: [TopicSearch]
    /// A channel's id; nil for all.
    @Binding var channelFilter: String?
    /// A topic's query; nil for none.
    @Binding var topicFilter: String?
    @Binding var length: WorshipLength
    let addTopic: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            channelMenu
            lengthMenu
            Spacer(minLength: 0)
        }
    }

    /// 「전체」, a saved topic or a channel — one menu whose chip names what
    /// is on, filled when the feed is narrowed.
    private var channelMenu: some View {
        let channel = channels.first { $0.youtubeChannelId == channelFilter }
        let topic = topics.first { $0.query == topicFilter }
        let narrowed = channel != nil || topic != nil
        return Menu {
            Button {
                channelFilter = nil
                topicFilter = nil
            } label: {
                if narrowed { Text("전체") } else { Label("전체", systemImage: "checkmark") }
            }
            if !topics.isEmpty {
                Section("주제") {
                    ForEach(topics) { item in
                        Button {
                            topicFilter = item.query
                            channelFilter = nil
                        } label: {
                            if topicFilter == item.query { Label("# " + item.label, systemImage: "checkmark") }
                            else { Text("# " + item.label) }
                        }
                    }
                }
            }
            Section("채널") {
                ForEach(channels) { item in
                    Button {
                        channelFilter = item.youtubeChannelId
                        topicFilter = nil
                    } label: {
                        if channelFilter == item.youtubeChannelId { Label(item.shortTitle, systemImage: "checkmark") }
                        else { Text(item.shortTitle) }
                    }
                }
            }
            Button(action: addTopic) { Label("주제 추가", systemImage: "plus") }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: topic != nil ? "number" : "person.2")
                Text(channel?.shortTitle ?? topic.map { "# " + $0.label } ?? "모든 채널")
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
            }
            .font(.dense(.caption2).weight(.medium))
            .foregroundStyle(narrowed ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(narrowed ? Color.accentColor : Color(.secondarySystemBackground)))
            .overlay(Capsule().strokeBorder(narrowed ? .clear : Color.primary.opacity(0.12), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("채널: \(channel?.shortTitle ?? topic?.label ?? "모든 채널")")
    }

    /// Length is not one of a kind with the others — it narrows the 최신
    /// feed to songs, or to long sets — so it is a menu, filled when it is
    /// set to anything but 찬양곡.
    private var lengthMenu: some View {
        Menu {
            ForEach(WorshipLength.allCases) { option in
                Button {
                    length = option
                } label: {
                    if length == option { Label(option.title, systemImage: "checkmark") }
                    else { Label(option.title, systemImage: option.symbol) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: length.symbol)
                Text(length.title)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
            }
            // Plain on 곡, the usual; filled when it is set to something
            // else, so a feed of only long sets says why.
            .font(.dense(.caption2).weight(.medium))
            .foregroundStyle(length == .song ? Color.primary : Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(length == .song ? Color(.secondarySystemBackground) : Color.accentColor))
            .overlay(Capsule().strokeBorder(length == .song ? Color.primary.opacity(0.12) : .clear, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// How long a video runs, as a thing you can ask for.
///
/// The 찬양 feed carries both four-minute songs and three-hour continuous
/// sets, and they are wanted at different moments: one to learn or rehearse,
/// the other to leave playing. Read from the video's own duration, so unlike
/// the genre filter it does not depend on an uploader having written the
/// right word in the title.
enum WorshipLength: String, CaseIterable, Identifiable {
    /// 찬양곡 first: the usual, and the menu's top line (user, 2026-11-20).
    /// 소식·기타 last: what the channels put up that is no song — a
    /// conference's invitation, an arrangement's tutorial, a sermon clip.
    /// Out of the songs, and kept where they can be found (user,
    /// 2026-11-25).
    case song, all, set, news

    var id: String { rawValue }

    var title: String {
        switch self {
        case .song: return "찬양곡"
        case .all:  return "모든 길이"
        case .set:  return "긴 묶음"
        case .news: return "소식·기타"
        }
    }

    /// What the menu's chip shows: a song, everything, a long set — not a
    /// clock, as it chooses what kind of video rather than a time.
    var symbol: String {
        switch self {
        case .song: return "music.note"
        case .all:  return "square.grid.2x2"
        case .set:  return "music.note.list"
        case .news: return "megaphone"
        }
    }

    /// A song, a set, or anything, by the video's length — and for a
    /// song by its title too: a clip that says 「#shorts」 is not a song to
    /// sing, a minute long or two (FeedFilter.isSongLength).
    func matches(seconds: Int?, title: String) -> Bool {
        switch self {
        case .all:  return true
        case .song: return FeedFilter.isSongLength(seconds: seconds, title: title)
        case .set:  return (seconds ?? 0) > FeedFilter.longestSongSeconds
        // Any length but a Short's: a Short is a song's clip, not news.
        // Which of them is no song is the index's to say (LatestSong.others).
        case .news: return (seconds ?? .max) > FeedFilter.shortsSeconds && !FeedFilter.saysShort(title)
        }
    }
}
