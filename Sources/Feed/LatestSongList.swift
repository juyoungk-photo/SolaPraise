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
    /// what the index reads as a song — unless the index is not there yet,
    /// when every video stands as its own song rather than an empty list.
    static func from(_ videos: [CachedVideo], index: SongIndex.Built, ready: Bool) -> (songs: [LatestSong], left: Int) {
        var byVideo: [String: SongIndex.Entry] = [:]
        for entry in index.entries { for id in entry.videos { byVideo[id] = entry } }
        let judges = ready && !byVideo.isEmpty
        var order: [String] = []
        var groups: [String: (video: CachedVideo, entry: SongIndex.Entry?, count: Int)] = [:]
        var left = 0
        for video in videos {
            let entry = byVideo[video.videoId]
            if judges && entry == nil { left += 1; continue }
            let group = entry?.id ?? "v:" + video.videoId
            if let seen = groups[group] {
                groups[group] = (seen.video, seen.entry, seen.count + 1)
            } else {
                groups[group] = (video, entry, 1)
                order.append(group)
            }
        }
        let songs = order.compactMap { id -> LatestSong? in
            guard let g = groups[id] else { return nil }
            let title = g.entry?.title
                ?? PlanSongTitle.forSheet(g.video.title, channel: g.video.channelTitle).title
            return LatestSong(video: g.video, title: title.isEmpty ? g.video.title : title,
                              key: g.entry?.key?.name, uploads: g.count)
        }
        return (songs, left)
    }
}

/// 「▶ 새 찬양 이어 듣기」: every song of the list, one after another.
struct LatestPlayBar: View {
    let count: Int
    /// The 부른 곡 lens's bar says its own (user, 2026-11-23).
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
