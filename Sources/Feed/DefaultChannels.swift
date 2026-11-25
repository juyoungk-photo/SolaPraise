//
//  DefaultChannels.swift
//  SolaPraise
//
//  The channels the app starts with.
//
//  Their UC… ids are baked in rather than resolved at runtime, which means
//  adding them costs ZERO quota and works with no Google account at all —
//  the feeds are plain RSS. Resolving a @handle would need channels.list and
//  therefore a signed-in user.
//

import Foundation
import SwiftData

struct SuggestedChannel: Identifiable, Hashable {
    let channelId: String
    let title: String
    let handle: String
    let purpose: Purpose
    let isPinned: Bool

    var id: String { channelId }
}

enum DefaultChannels {

    /// Verified against each channel's own page, which advertises exactly
    /// these ids in its RSS link, and each feed checked for entries — a
    /// channel whose RSS returns nothing is indistinguishable in the app from
    /// one that was never added.
    static let all: [SuggestedChannel] = [
        // ── 말씀 ──────────────────────────────────────────────
        SuggestedChannel(channelId: "UCr1z2X_zyeC8GMbLv4swMVA",
                         title: "⛪ 코너스톤교회", handle: "@c3sfbay",
                         purpose: .word, isPinned: true),
        SuggestedChannel(channelId: "UCroCQn7T3UZsE8N5oyaIP1w",
                         title: "성서유니온 (매일성경)", handle: "@scriptureunionKR",
                         purpose: .word, isPinned: false),
        SuggestedChannel(channelId: "UCISl2wEDnzYeg-k_kElfN4Q",
                         title: "공동체성경읽기", handle: "@PRS",
                         purpose: .word, isPinned: false),
        SuggestedChannel(channelId: "UCKKIJZpEm8lF_RCVXMHVIVA",
                         title: "말씀PT", handle: "@english_bible",
                         purpose: .word, isPinned: false),

        // ── 찬양 ──────────────────────────────────────────────
        SuggestedChannel(channelId: "UCrnxDS-QclED-ej-MFxr8tA",
                         title: "MARKERS WORSHIP", handle: "@MarkersWorship",
                         purpose: .worship, isPinned: true),
        SuggestedChannel(channelId: "UCCJMY5J7tSmopE6kuRNs1Zw",
                         title: "아이자야씩스티원", handle: "@i6tyone",
                         purpose: .worship, isPinned: false),
        SuggestedChannel(channelId: "UCmDCtLeqOzF7_uf_UXoNiYA",
                         title: "F.I.A WORSHIP", handle: "@FIAWORSHIP",
                         purpose: .worship, isPinned: false),
        SuggestedChannel(channelId: "UCqZ6R9Js2HG-6ZNP71soeUg",
                         title: "어노인팅", handle: "@anointingworship",
                         purpose: .worship, isPinned: false),
        SuggestedChannel(channelId: "UCwmy8BC5ng0a0PWKDuRH08Q",
                         title: "ALL THAT HYMN 올댓힘", handle: "@ALLTHATHYMN645",
                         purpose: .worship, isPinned: false),
        SuggestedChannel(channelId: "UCjYmM82SWsjck55t1e6rzpQ",
                         title: "Delivery Project", handle: "@deliveryproject_korea",
                         purpose: .worship, isPinned: false),
        SuggestedChannel(channelId: "UCn5qdSP9lz6BIl4bPwM41qg",
                         title: "YWAM Worship Korea", handle: "@ywamworshipkorea",
                         purpose: .worship, isPinned: false),
        SuggestedChannel(channelId: "UCL_9gxbprEhZm8btBdGq3Yw",
                         title: "더라이트 The Light", handle: "@TheLight_Worship",
                         purpose: .worship, isPinned: false),
        SuggestedChannel(channelId: "UCza_wp_z20ERwgV6NvheyOw",
                         title: "WECCLESIA 위클레시아", handle: "@wecclesia",
                         purpose: .worship, isPinned: false),

        // ── 교제 ──────────────────────────────────────────────
        // Id read off @c3sfbay-tv's own page. Its RSS feed 404s, which is the
        // usual flakiness rather than a wrong id — the API path serves it.
        SuggestedChannel(channelId: "UCkgmi4DRdECaM2N_ErJANPw",
                         title: "📺 Cornerstone TV", handle: "@c3sfbay-tv",
                         purpose: .fellowship, isPinned: false)
    ] + catalogTeams

    /// The worship teams of the song catalog, by their own channels — so
    /// 찬양 is not only the channels someone named (user, 2026-11-23: 「내가
    /// 지정한 그룹의 노래만 보여주니까」). The catalog has these teams'
    /// albums; this is where their songs can be heard.
    ///
    /// Which teams: the list the user chose from on 2026-11-24 — a team's
    /// own channel that is mostly songs. Left out on purpose: channels that
    /// are mostly services, sermons or notices (E-Cove, 부흥한국, 다윗과
    /// 요나단 TV, 박종호 TV…), and teams with no channel of their own
    /// (강명식, 유은성, 시와그림). 홍이삭's channel is not 찬양.
    ///
    /// Each id was read off the channel's own page and its feed checked for
    /// entries, as above. They are seeded like any default — once a device,
    /// and a channel taken off stays off.
    static let catalogTeams: [SuggestedChannel] = [
        ("UCvD9bnpjlzv2gVA_cQ1ESNg", "제이어스 J-US", "@JUSministry"),
        ("UCP7ZxuXP4w6TODC_np5Q_IA", "위러브 WELOVE", "@WELOVECREATIVETEAM"),
        ("UCVG-20zhW75ieBd7SB3jlBw", "아가파오 워십", "@AgapaoWorship"),
        ("UCWgyCh92781HaX_ue0r8Vng", "예람워십", "@yeramworship"),
        ("UCky3SPg9kg32B-jdZ8VVWpA", "히즈윌", "@hiswillccm"),
        // 레위지파 and 다윗의장막 both: Scott Brenner's one channel.
        ("UCaTL5Hq8WdrGKibZ0qNY-LA", "리바이츠 뮤직", "@Levites"),
        ("UCIyvPLWipoYrkutcssIoJnA", "손경민", "@SonKyungminOfficial"),
        ("UCujB5Oh0mCufksAmtdl-DBw", "옹기장이선교단", "@ongijange_official"),
        ("UCs8bogrlfyKhAOTywkR9o6w", "팀룩워십", "@teamlukeworship"),
        ("UC1daTrINYy6Vq6hDThJzJLA", "송정미", "@songjungmee"),
        // 꿈이있는자유 has no channel; this is 한웅재's own.
        ("UCabV6VVaf-1HMYtagk0DLeg", "한웅재", "@한웅재공식유튜브"),
        ("UC0VvfP8f7DVWfju4pLEYZog", "올네이션스 경배와찬양", "@allnations.inspirational"),
        // 최덕신's, and 주찬양선교단's by its own description.
        ("UCtqqF7EGBRC0aoIglOX44Hw", "최덕신 · 주찬양", "@davidchoemusicofficial"),
        // 부흥한국's songs; its own channel is weekly services.
        ("UCfRbL6yLKl-PPCeMu6Fya2A", "고형원의 노래공방", "@songstudiokoh5631"),
        ("UCWqaXaKNiYUjvywA-t0fIhw", "브라운워십", "@BrownWorship"),
        ("UCakbrm-QQqBkLtZ2mgxwV7Q", "좋은씨앗", "@Official-kj8ey"),
        // The catalog already read these two for their albums.
        ("UCsJm59R51PTyckE5-JjzvTw", "TABLE WORSHIP", "@TableWorship"),
        ("UCZgYQLAmYQS8UP16OB9gtug", "김도현의 나비공장", "@nabigongjang"),
    ].map {
        SuggestedChannel(channelId: $0.0, title: $0.1, handle: $0.2, purpose: .worship, isPinned: false)
    }

    /// Playlists the app starts with, pinned to a feed by hand.
    ///
    /// A church posts its sermons and its worship from one account, so channel
    /// purpose cannot separate them — 코너스톤교회 is filed under 말씀, but its
    /// Sunday livestreams open with the worship team playing, which is 찬양 and
    /// is what the team itself wants to review afterwards.
    ///
    /// The id is YouTube's own auto-generated "Live streams" playlist:
    /// every channel has one at UULV + the channel id minus its UC prefix. It
    /// needs no lookup and no maintenance — new services appear in it on their
    /// own.
    /// `titleFilter` is not decoration here. Each of these playlists holds
    /// far more than the thing it is pinned for, and the channel's own title
    /// conventions are what separate them:
    ///
    ///   [2부예배] 9.20.2026 "…" @박요셉 목사      ← Sunday service, full
    ///   [토요예배] 9.19.2026 …                    ← Saturday service
    ///   [모닝워십] 금, 9.25.2026 …                ← weekday devotional
    ///   09/20/2026 "…" 코너스톤교회-박요셉 목사   ← the sermon, cut out
    ///
    /// 찬양 wants the first: the full second service, because that is where
    /// the worship team plays and what the team reviews afterwards.
    ///
    /// 말씀 wants the last: the same Sunday, trimmed to the preaching. Those
    /// are ordinary uploads rather than streams, so they come from the
    /// uploads playlist and not the Live one, and "코너스톤교회-" is what
    /// marks them — the livestream titles never carry it.
    static let defaultPlaylists: [(playlistId: String, title: String, purpose: Purpose, titleFilter: String?)] = [
        (
            "UULV" + "r1z2X_zyeC8GMbLv4swMVA",
            "코너스톤교회 주일 2부예배",
            .worship,
            "2부예배"
        ),
        (
            // The team's shared 콘티. Only the id lives here — an invite's
            // `jct` token is what lets someone join as a collaborator, and
            // that belongs in a message to a teammate, never in source.
            "PLAMZz0bkBBUA",
            "CCC 찬양콘티",
            .worship,
            nil
        ),
        (
            "UU" + "r1z2X_zyeC8GMbLv4swMVA",
            "코너스톤교회 주일 말씀",
            .word,
            "코너스톤교회-"
        )
    ]

    /// Long-form sets that were pinned to 찬양 out of the box — a three-hour
    /// 찬송가 연속 듣기 and a 54-song medley. Not any more (user,
    /// 2026-11-14): the pinned list is the team's 콘티 and what each person
    /// pins. A device that was given them has them taken off once
    /// (`unpinRetiredDefaults`); pinned again by hand, they stay.
    static let retiredPinnedVideoIds = ["EwY1Z6_6H3I", "Xsnhus5FkKw"]

    /// The channel whose psalm readings pair with the 시편 screen.
    static let psalmAudioChannelId = "UCISl2wEDnzYeg-k_kElfN4Q"   // 공동체성경읽기

    /// Adds any default channel that has never been seeded on this device.
    ///
    /// Not "only when empty": that left every device stuck with whichever
    /// defaults existed at first launch, so later additions — the worship
    /// channels, 교제 — could never arrive. A per-channel record means a
    /// channel you delete stays deleted rather than reappearing.
    @MainActor
    static func seedIfEmpty(context: ModelContext) {
        let defaults = UserDefaults.standard
        let seededKey = "channels.seededIds"
        var seeded = Set(defaults.stringArray(forKey: seededKey) ?? [])

        let existing = (try? context.fetch(FetchDescriptor<Channel>())) ?? []
        let present = Set(existing.map(\.youtubeChannelId))
        var order = (existing.map(\.sortOrder).max() ?? -1) + 1

        var added = 0
        for suggestion in all {
            guard !present.contains(suggestion.channelId),
                  !seeded.contains(suggestion.channelId) else { continue }
            context.insert(Channel(
                youtubeChannelId: suggestion.channelId,
                title: suggestion.title,
                handle: suggestion.handle,
                purpose: suggestion.purpose,
                sortOrder: existing.isEmpty ? all.firstIndex(where: { $0.channelId == suggestion.channelId }) ?? order : order,
                isPinned: existing.isEmpty && suggestion.isPinned
            ))
            seeded.insert(suggestion.channelId)
            order += 1
            added += 1
        }

        seedPlaylists(context: context, defaults: defaults)
        unpinRetiredDefaults(context: context, defaults: defaults)
        refilePreachingSeries(context: context, defaults: defaults)

        guard added > 0 else { return }
        defaults.set(Array(seeded), forKey: seededKey)
        try? context.save()
        #if DEBUG
        print("[SolaPraise] seeded \(added) new default channels")
        #endif
    }

    @MainActor
    private static func unpinRetiredDefaults(context: ModelContext, defaults: UserDefaults) {
        let key = "videos.retiredDefaultPins"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        // Only where the app pinned them: a device never given them keeps
        // whatever its person chose.
        let given = Set(defaults.stringArray(forKey: "videos.seededPinned") ?? [])
        let videos = (try? context.fetch(FetchDescriptor<CachedVideo>())) ?? []
        for video in videos where retiredPinnedVideoIds.contains(video.videoId) && given.contains(video.videoId) {
            video.isPinned = false
        }
        try? context.save()
    }

    /// R.T. 켄달's series is preaching, and it was pinned under 찬양 from a
    /// home card. Once per device, so moving it back with 찬양으로 옮기기 stays.
    @MainActor
    private static func refilePreachingSeries(context: ModelContext, defaults: UserDefaults) {
        let key = "playlists.refiledKendall"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        let playlists = (try? context.fetch(FetchDescriptor<CachedPlaylist>())) ?? []
        for playlist in playlists where playlist.purposeRaw == Purpose.worship.rawValue
            && (playlist.title.contains("켄달") || playlist.title.localizedCaseInsensitiveContains("Kendall")) {
            playlist.purposeRaw = Purpose.word.rawValue
        }
        try? context.save()
    }

    /// Same per-item record as the channels, so a playlist you remove stays
    /// removed rather than coming back on the next launch.
    @MainActor
    private static func seedPlaylists(context: ModelContext, defaults: UserDefaults) {
        let key = "playlists.seededIds"
        var seeded = Set(defaults.stringArray(forKey: key) ?? [])

        let existing = (try? context.fetch(FetchDescriptor<CachedPlaylist>())) ?? []
        let present = Set(existing.map(\.playlistId))

        var added = 0
        for entry in defaultPlaylists {
            // Correct one already seeded rather than leaving a device stuck
            // with an earlier, wrong definition of the same playlist.
            if let existing = existing.first(where: { $0.playlistId == entry.playlistId }) {
                if existing.titleFilter != entry.titleFilter || existing.title != entry.title {
                    existing.title = entry.title
                    existing.titleFilter = entry.titleFilter
                    added += 1
                }
                seeded.insert(entry.playlistId)
                continue
            }
            guard !present.contains(entry.playlistId),
                  !seeded.contains(entry.playlistId) else { continue }
            context.insert(CachedPlaylist(
                playlistId: entry.playlistId,
                channelId: "",
                title: entry.title,
                purpose: entry.purpose,
                titleFilter: entry.titleFilter
            ))
            seeded.insert(entry.playlistId)
            added += 1
        }

        guard added > 0 else { return }
        defaults.set(Array(seeded), forKey: key)
        try? context.save()
    }
}
