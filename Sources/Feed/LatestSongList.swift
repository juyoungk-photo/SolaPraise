//
//  LatestSongList.swift
//  SolaPraise
//
//  최신 as songs, not thumbnails (user, 2026-11-20: 「지금 그리드
//  배치는 어떤 카드를 봐야할지 굉장히 헷갈려. 썸네일을 훑어보는게 최신
//  찬양을 훑어보는 것이 되는 것 같아」; tried on a branch, then kept:
//  「새로 바뀐 화면이 훨씬 좋다」).
//
//  Two things, both meant to put more 찬양 in front of people with less
//  choosing:
//  - one bar at the top that plays the new songs one after another, so
//    nothing has to be picked at all;
//  - a list whose rows lead with the song's title, where every thumbnail in
//    the grid shouted its own art, so that reading down it is reading songs.
//  A song uploaded by several teams is one row, its newest upload; anything
//  the song index does not read as a song (a talk, a promo) is left out.
//

import SwiftUI

struct LatestSong: Identifiable {
    /// The newest upload of the song in the feed.
    let video: CachedVideo
    let title: String
    let key: String?
    /// Its uploads in the feed.
    let uploads: Int
    var id: String { video.videoId }

    /// The feed's videos as songs, newest first: one row per song, and only
    /// what is a song (SongIndex.feedPlace) — by the index once there is
    /// one, by the title alone until then, so the same talks and notices
    /// are out from the first draw. A set, when the length chip lets sets
    /// in, stands as itself.
    @MainActor
    static func from(_ videos: [CachedVideo], index: SongIndex.Built) -> (songs: [LatestSong], left: Int) {
        let (byVideo, medleys) = songs(of: index)
        let hasIndex = !byVideo.isEmpty
        var order: [String] = []
        var groups: [String: (video: CachedVideo, entry: SongIndex.Entry?, title: String?, count: Int)] = [:]
        var left = 0
        for video in videos {
            let songs = byVideo[video.videoId] ?? []
            if songs.count > 1 {
                let sung = medleys[video.videoId] ?? []
                let titles = songs.sorted { (sung.firstIndex(of: $0.id) ?? .max) < (sung.firstIndex(of: $1.id) ?? .max) }
                    .map(\.title)
                let group = "m:" + video.videoId
                groups[group] = (video, nil, titles.joined(separator: " + "), 1)
                order.append(group)
                continue
            }
            let entry = songs.first
            let group: String
            var read: String?
            switch place(video, entry: entry, hasIndex: hasIndex) {
            // Not lost: they stand under 「소식·기타」 (others).
            case .left: left += 1; continue
            case .song(let id): group = id
            case .set: group = "v:" + video.videoId
            case .read(let title):
                // One row for a song's uploads here too, by its letters.
                group = "t:" + SongIndex.identity(title)
                read = title
            }
            if let seen = groups[group] {
                // A whole video before a clip standing in, though the
                // clip is newer: the row is the song to hear.
                let whole = index.standIns.contains(seen.video.videoId) && !index.standIns.contains(video.videoId)
                groups[group] = (whole ? video : seen.video, seen.entry, seen.title, seen.count + 1)
            } else {
                groups[group] = (video, entry, read, 1)
                order.append(group)
            }
        }
        let songs = order.compactMap { id -> LatestSong? in
            guard let g = groups[id] else { return nil }
            let title = g.entry?.title ?? g.title
                ?? PlanSongTitle.forSheet(g.video.title, channel: g.video.channelTitle).title
            return LatestSong(video: g.video, title: title.isEmpty ? g.video.title : title,
                              key: g.entry?.key?.name, uploads: g.count)
        }
        return (songs, left)
    }

    /// 소식·기타: the feed's videos that are no song and no set, newest
    /// first, each as itself under its own title — what `from` leaves out.
    @MainActor
    static func others(_ videos: [CachedVideo], index: SongIndex.Built, limit: Int) -> [LatestSong] {
        let indexed = songs(of: index).byVideo
        let hasIndex = !indexed.isEmpty
        var out: [LatestSong] = []
        for video in videos where indexed[video.videoId] == nil {
            guard case .left = place(video, entry: nil, hasIndex: hasIndex) else { continue }
            out.append(LatestSong(video: video, title: video.title, key: nil, uploads: 1))
            if out.count >= limit { break }
        }
        return out
    }

    /// The index's songs by video, and its medleys' songs in the order
    /// sung — a medley is a video of several songs: a row of its own, named
    /// by all of them, not one of them, whichever the index came to last.
    ///
    /// Worked out once for a build (its stamp), not on every draw: the list
    /// is drawn again with every row a refresh saves, and going through
    /// every song's every video each time was a fifth of what opening 찬양
    /// cost on an iPad (measured 2026-11-27).
    @MainActor
    private static func songs(of index: SongIndex.Built) -> (byVideo: [String: [SongIndex.Entry]], medleys: [String: [String]]) {
        if let kept, kept.stamp == index.stamp { return (kept.byVideo, kept.medleys) }
        var byVideo: [String: [SongIndex.Entry]] = [:]
        for entry in index.entries { for id in entry.videos { byVideo[id, default: []].append(entry) } }
        var medleys: [String: [String]] = [:]
        for set in index.sets where set.kind == .medley { medleys[set.videoId] = set.songs.map(\.id) }
        kept = (index.stamp, byVideo, medleys)
        return (byVideo, medleys)
    }

    @MainActor private static var kept: (stamp: UUID, byVideo: [String: [SongIndex.Entry]], medleys: [String: [String]])?

    /// Where a video stands, remembered while there is no index: the list
    /// is drawn again with every row the refresh saves, and reading a
    /// title is several patterns.
    @MainActor
    private static func place(_ video: CachedVideo, entry: SongIndex.Entry?, hasIndex: Bool) -> SongIndex.FeedPlace {
        let isSet = WorshipLength.set.matches(seconds: video.durationSeconds, title: video.title)
        if entry != nil || isSet || hasIndex {
            return SongIndex.feedPlace(entry: entry?.id, hasIndex: hasIndex, isSet: isSet,
                                       title: video.title, channel: video.channelTitle,
                                       published: video.publishedAt)
        }
        let key = video.title + "\u{1F}" + (video.channelTitle ?? "")
        if let known = readPlaces[key] { return known }
        let place = SongIndex.feedPlace(entry: nil, hasIndex: false, isSet: false,
                                        title: video.title, channel: video.channelTitle,
                                        published: video.publishedAt)
        if readPlaces.count > 4_000 { readPlaces.removeAll() }
        readPlaces[key] = place
        return place
    }

    @MainActor private static var readPlaces: [String: SongIndex.FeedPlace] = [:]
}

/// 「▶ 새 찬양 이어 듣기」: every song of the list, one after another.
struct LatestPlayBar: View {
    let count: Int
    /// The CCC 예배 lens's bar says its own (user, 2026-11-23).
    var title = "새 찬양 이어 듣기"
    var order = "최신 순으로 계속"

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.fill")
                .font(.dense(.subheadline))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.dense(.subheadline).weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(count)곡 · \(order)")
                    .font(.dense(.caption))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// 「▶ 담아 둔 곡 이어 듣기」 and its 「목록」: one's own list, played in the
/// versions picked when kept; the list opens to reorder, take out, or put
/// into a 콘티.
struct DraftPlayBar: View {
    let count: Int
    let play: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: play) {
                HStack(spacing: 10) {
                    Image(systemName: "tray.full.fill")
                        .font(.dense(.subheadline))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.accentColor.opacity(0.75)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("담아 둔 곡 이어 듣기")
                            .font(.dense(.subheadline).weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("\(count)곡 · 담을 때 고른 영상으로")
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button("목록", action: open)
                .font(.dense(.subheadline))
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// One song: a small picture, the title first, then whose and when.
struct LatestSongRow: View {
    let song: LatestSong
    var hasSheet = false

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(url: song.video.thumbnailURL, width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(song.title)
                        .font(.dense(.body).weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if hasSheet {
                        Image(systemName: "music.quarternote.3")
                            .font(.dense(.caption2))
                            .foregroundStyle(.tint)
                    }
                }
                HStack(spacing: 6) {
                    if let key = song.key { SongTag(text: key, tint: .accentColor) }
                    Text(song.video.channelTitle ?? "")
                        .lineLimit(1)
                    if song.uploads > 1 {
                        Text("· 영상 \(song.uploads)")
                    }
                    if let published = song.video.publishedAt {
                        Text(published, format: .relative(presentation: .named))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
