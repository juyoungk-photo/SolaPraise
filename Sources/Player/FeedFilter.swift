//
//  FeedFilter.swift
//  SolaPraise
//
//  What a feed's 「next」 and a 찬양 search show, and what they leave out.
//  Shown and switched in 설정 › 피드·찬양 검색.
//
//  Two rules, both in plain sight:
//
//  - 안내·공지·예고편 are left out: not something to listen to.
//  - A Short is shown as its ORIGINAL when that is at hand — the same song
//    from the same channel, at full length. Never just dropped: a Short
//    may be the only upload of a song, and the first version of this,
//    which dropped anything up to 70 seconds and any title with 「shorts」
//    in it, also played a team's three-song 콘티 as two.
//
//  The video actually chosen always plays as it is, and a playlist or a 콘티
//  is never touched (PlayerHost.play curated:).
//
//  Foundation only: Tools/check-feed-filter.swift runs it.
//

import Foundation

enum FeedFilter {
    static let noticesKey = "feed.skipNotices"
    static let originalsKey = "feed.shortsToOriginal"

    /// Matched in a title in any case.
    static let noticeWords = ["안내", "공지", "예고", "teaser", "trailer"]
    /// A Short is a minute or less, or says so in its title. Sixty-one,
    /// not sixty: YouTube gives a Short of the full minute as 1:01. Of nine
    /// worship channels' 1,606 uploads (2026-11-24), 96 were 60 s and 26
    /// were 61 s — every one of the 26 a clip, an invitation or a notice,
    /// and all of them were standing in 최신 as songs.
    static let shortsSeconds = 61

    static var skipsNotices: Bool {
        UserDefaults.standard.object(forKey: noticesKey) as? Bool ?? true
    }

    static var prefersOriginals: Bool {
        UserDefaults.standard.object(forKey: originalsKey) as? Bool ?? true
    }

    struct Item: Equatable {
        let id: String
        let title: String
        let seconds: Int?
        let channel: String?
    }

    static func isNotice(_ title: String) -> Bool {
        let lower = title.lowercased()
        return noticeWords.contains { lower.contains($0) }
    }

    static func isShort(_ item: Item) -> Bool {
        if let seconds = item.seconds, seconds <= shortsSeconds { return true }
        return saysShort(item.title)
    }

    /// 「곡 #Shorts」: the channel's own word that this is a clip, whatever
    /// its length — a Short may run to three minutes now. And a title that
    /// is nothing but hashtags, 「#새벽의노래 #morningsong」: how one team
    /// names every clip it cuts from its weekly meeting, a minute and a
    /// little of one song (user, 2026-11-24: 「빼자. 대부분 있는 노래의
    /// 짧은 버전」).
    static func saysShort(_ title: String) -> Bool {
        title.lowercased().contains("#shorts") || isHashtagsOnly(title)
    }

    /// A song's backing track or its instruments alone — 「곡 (MR)」
    /// 「★MR」 「(MR+Chord)」 「(inst.)」 「Instrumental」 「반주」 「(Drums /
    /// 누구 연주)」. It is a video of its song, not a song of its own; and
    /// where the song is to be heard — a flow, a team's songs, an album's
    /// track — a sung one comes before it (user, 2026-11-29: 「MR 노래는
    /// 그냥 카탈로그의 곡에 연결할 뿐 … 흐름 보여줄 때는 MR을 고르지 말아
    /// 줘」). By words, not a pattern: it is asked of every title read.
    static func isBackingTrack(_ title: String) -> Bool {
        let lower = title.lowercased()
        if lower.contains("반주") || lower.contains("연주") || lower.contains("instrumental") || lower.contains("karaoke") {
            return true
        }
        // 「MR」 and 「inst」 as words of their own: 「Mr」 in a longer
        // word is somebody's name.
        return lower.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).contains { $0 == "mr" || $0 == "inst" }
    }

    /// The same videos, the sung ones first — each kind in the order it
    /// came in. What picks one video of a song picks the first of these.
    static func sungFirst<Video>(_ videos: [Video], title: (Video) -> String?) -> [Video] {
        let backing = videos.map { title($0).map(isBackingTrack) ?? false }
        guard backing.contains(true), backing.contains(false) else { return videos }
        return videos.indices.filter { !backing[$0] }.map { videos[$0] } + videos.indices.filter { backing[$0] }.map { videos[$0] }
    }

    static func isHashtagsOnly(_ title: String) -> Bool {
        let words = title.split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.allSatisfy { $0.hasPrefix("#") }
    }

    /// A clip that may stand for a team's version of a song where the team
    /// has no whole video of it (SongIndex.build): a Short by its length or by 「#shorts」,
    /// with a title to read the song from — not a set, and not a title of
    /// hashtags alone, which the user chose to leave out whatever it is of.
    static func isSongClip(seconds: Int?, title: String) -> Bool {
        guard !isSongLength(seconds: seconds, title: title), !isHashtagsOnly(title) else { return false }
        return (seconds ?? 0) <= longestSongSeconds
    }

    /// A song's length for the 찬양 tab (WorshipLength.song): over a
    /// Short's, twenty minutes at most, and not a clip by its own title.
    /// Unknown counts as a song: a missing length usually means the
    /// metadata has not caught up, and hiding it would empty the feed.
    static func isSongLength(seconds: Int?, title: String) -> Bool {
        guard !saysShort(title) else { return false }
        guard let seconds else { return true }
        return seconds > shortsSeconds && seconds <= longestSongSeconds
    }

    /// 20 minutes: longer than any single worship song, shorter than any
    /// compilation worth calling one.
    static let longestSongSeconds = 20 * 60

    /// The full-length upload a Short was cut from: the same song, from the
    /// same channel, not itself a Short.
    static func original(of short: Item, among pool: [Item]) -> Item? {
        guard let channel = short.channel, !channel.isEmpty else { return nil }
        return pool.first { candidate in
            candidate.id != short.id && candidate.channel == channel && !isShort(candidate)
                && PlanSongTitle.sameSong(candidate.title, short.title)
        }
    }

    /// `items` as shown: notices out, each Short as its original when that
    /// is in `items` or `pool` — once, where the Short stood or where the
    /// original already was. `chosen`: the video picked by hand, kept as it
    /// is.
    static func arrange(_ items: [Item], pool: [Item] = [], keeping chosen: String? = nil,
                        skippingNotices: Bool = skipsNotices,
                        preferringOriginals: Bool = prefersOriginals) -> [Item] {
        let everything = items + pool
        let listed = Set(items.map(\.id))
        var out: [Item] = []
        var seen = Set<String>()
        for item in items {
            if item.id == chosen {
                if seen.insert(item.id).inserted { out.append(item) }
                continue
            }
            if skippingNotices, isNotice(item.title) { continue }
            if preferringOriginals, isShort(item), let original = original(of: item, among: everything) {
                // Already further down the list: it stands there, once.
                if listed.contains(original.id) { continue }
                if seen.insert(original.id).inserted { out.append(original) }
                continue
            }
            if seen.insert(item.id).inserted { out.append(item) }
        }
        return out
    }
}
