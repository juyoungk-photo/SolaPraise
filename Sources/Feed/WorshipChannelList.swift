//
//  WorshipChannelList.swift
//  SolaPraise
//
//  The worship channels the app starts with — in a file of its own, with
//  nothing in it but the list, so the tools read the same one:
//  DefaultChannels seeds these on a device (`all`), and the catalog's
//  videos (VideoIndex) are read from these channels' uploads (`read`,
//  Tools/build-video-index.sh). One file, so a channel added here is both
//  followed on a device and read into the catalog — or, in `catalogOnly`,
//  read into the catalog alone. Taken off a device, a channel leaves its
//  최신; its videos stay on the catalog's songs.
//
//  Each id was read off the channel's own page, which advertises it in its
//  RSS link, and its feed checked for entries.
//

import Foundation

enum WorshipChannelList {

    struct Item {
        let id: String
        let title: String
        let handle: String
        /// What the titles of its song videos have, where the channel
        /// uploads much that is no song: only a video whose title has one
        /// of these is taken from it (`keeps`). Empty for a channel taken
        /// whole.
        var only: [String] = []
        /// What the titles of its videos that are no song have, among the
        /// ones `only` lets in: a teaser, a review, a talk under the same
        /// heading as the songs. A video whose title has one of these is
        /// not taken.
        var except: [String] = []
    }

    /// The channel whose newest upload gets the big card on a new device.
    static let pinned = "UCrnxDS-QclED-ej-MFxr8tA"

    /// The channels the team chose.
    static let chosen: [Item] = [
        Item(id: "UCrnxDS-QclED-ej-MFxr8tA", title: "MARKERS WORSHIP", handle: "@MarkersWorship"),
        Item(id: "UCCJMY5J7tSmopE6kuRNs1Zw", title: "아이자야씩스티원", handle: "@i6tyone"),
        Item(id: "UCmDCtLeqOzF7_uf_UXoNiYA", title: "F.I.A WORSHIP", handle: "@FIAWORSHIP"),
        Item(id: "UCqZ6R9Js2HG-6ZNP71soeUg", title: "어노인팅", handle: "@anointingworship"),
        Item(id: "UCwmy8BC5ng0a0PWKDuRH08Q", title: "ALL THAT HYMN 올댓힘", handle: "@ALLTHATHYMN645"),
        Item(id: "UCjYmM82SWsjck55t1e6rzpQ", title: "Delivery Project", handle: "@deliveryproject_korea"),
        Item(id: "UCn5qdSP9lz6BIl4bPwM41qg", title: "YWAM Worship Korea", handle: "@ywamworshipkorea"),
        Item(id: "UCL_9gxbprEhZm8btBdGq3Yw", title: "더라이트 The Light", handle: "@TheLight_Worship"),
        Item(id: "UCza_wp_z20ERwgV6NvheyOw", title: "WECCLESIA 위클레시아", handle: "@wecclesia"),
    ]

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
    static let catalogTeams: [Item] = [
        Item(id: "UCvD9bnpjlzv2gVA_cQ1ESNg", title: "제이어스 J-US", handle: "@JUSministry"),
        Item(id: "UCP7ZxuXP4w6TODC_np5Q_IA", title: "위러브 WELOVE", handle: "@WELOVECREATIVETEAM"),
        Item(id: "UCVG-20zhW75ieBd7SB3jlBw", title: "아가파오 워십", handle: "@AgapaoWorship"),
        Item(id: "UCWgyCh92781HaX_ue0r8Vng", title: "예람워십", handle: "@yeramworship"),
        Item(id: "UCky3SPg9kg32B-jdZ8VVWpA", title: "히즈윌", handle: "@hiswillccm"),
        // 레위지파 and 다윗의장막 both: Scott Brenner's one channel.
        Item(id: "UCaTL5Hq8WdrGKibZ0qNY-LA", title: "리바이츠 뮤직", handle: "@Levites"),
        Item(id: "UCIyvPLWipoYrkutcssIoJnA", title: "손경민", handle: "@SonKyungminOfficial"),
        Item(id: "UCujB5Oh0mCufksAmtdl-DBw", title: "옹기장이선교단", handle: "@ongijange_official"),
        Item(id: "UCs8bogrlfyKhAOTywkR9o6w", title: "팀룩워십", handle: "@teamlukeworship"),
        Item(id: "UC1daTrINYy6Vq6hDThJzJLA", title: "송정미", handle: "@songjungmee"),
        // 꿈이있는자유 has no channel; this is 한웅재's own.
        Item(id: "UCabV6VVaf-1HMYtagk0DLeg", title: "한웅재", handle: "@한웅재공식유튜브"),
        Item(id: "UC0VvfP8f7DVWfju4pLEYZog", title: "올네이션스 경배와찬양", handle: "@allnations.inspirational"),
        // 최덕신's, and 주찬양선교단's by its own description.
        Item(id: "UCtqqF7EGBRC0aoIglOX44Hw", title: "최덕신 · 주찬양", handle: "@davidchoemusicofficial"),
        // 부흥한국's songs; its own channel is weekly services.
        Item(id: "UCfRbL6yLKl-PPCeMu6Fya2A", title: "고형원의 노래공방", handle: "@songstudiokoh5631"),
        Item(id: "UCWqaXaKNiYUjvywA-t0fIhw", title: "브라운워십", handle: "@BrownWorship"),
        Item(id: "UCakbrm-QQqBkLtZ2mgxwV7Q", title: "좋은씨앗", handle: "@Official-kj8ey"),
        // The catalog already read these two for their albums.
        Item(id: "UCsJm59R51PTyckE5-JjzvTw", title: "TABLE WORSHIP", handle: "@TableWorship"),
        Item(id: "UCZgYQLAmYQS8UP16OB9gtug", title: "김도현의 나비공장", handle: "@nabigongjang"),
    ]

    /// Teams someone refers to for how they sing a song, though they
    /// write no new ones: a church's worship team, a singer's hymns (user,
    /// 2026-11-27: 「새로운 예배곡, 찬양곡을 만들지는 않지만, 자주 참조하게
    /// 되」). Chosen by the user from the channels of their own list of
    /// worship songs, counted. These two are followed on a device too.
    static let referred: [Item] = [
        // A church's Sunday worship, a song or two a video (쉐키나). Not
        // its lectures, its vlogs, or one instrument's camera.
        Item(id: "UCBKGRXFLLf4zYwlw-W3kLlQ", title: "SaGA Music", handle: "@sagamusic3662",
             only: ["【쉐키나 주일찬양】", "【쉐키나 라이브】"]),
        // Hymns and songs sung, each signed so. Not the half-hours of piano.
        Item(id: "UCXrHUng3QOT9g0JnIYUT7AQ", title: "Gina", handle: "@ginaworship", only: ["by Gina"]),
        // Worship leaders gathered in one city after another, a song or
        // two a video (user, 2026-12-01: 「여기에 찬양 꽤 있어」) — some
        // forty of its ninety-five. Not its lectures, interviews and
        // notices, and not what stands under a city's name without being
        // a song: the teaser, the review, a talk.
        Item(id: "UCOUdyBF8YrG8HOyHyVQ0nmw", title: "워.리.커", handle: "@w.l.community",
             only: ["in SEOUL |", "in GWANGJU |", "in DAEGU |", "in BUSAN |", "in JEJU |", "in JEJU Full",
                    "Dear,Worship Leaders | #2"],
             except: ["Teaser", "Review", "워십리더 커뮤니티 | Worship Leader Community", "Flip the table", "할까요"]),
    ]

    /// Referred to the same way, but read into the catalog only — their
    /// videos stand on a song's page and in 듣기, and the channel is not
    /// put on a device: a church's channel uploads every week, and 최신
    /// is for the teams' new songs (the same choice, 2026-11-27). Possible
    /// since the catalog's videos show whatever channels a device has
    /// (VideoIndex). Someone who wants one in 최신 adds it like any channel.
    static let catalogOnly: [Item] = [
        Item(id: "UCWgFhLyaWep3mH3TecxjIJQ", title: "FAITH WORSHIP", handle: "@faithworship"),
        Item(id: "UCZb0kqrQd47-D6ZpEdNY1bw", title: "찬양의 빛", handle: "@찬양의빛"),
        Item(id: "UCaEvxatHSuWQ9YtlNUH95kw", title: "은혜로워십", handle: "@passage-grace"),
        Item(id: "UC56veFHRO58k6-FkBt8rc1Q", title: "Pneuma Worship", handle: "@pneumaworship"),
        // A songwriter's three albums and a single (user, 2026-12-01: 「내가
        // 예전에 많이 듣던 채널. 앨범 3개」). The channel is YouTube's own
        // for the artist (「- Topic」): it has no uploads list and its feed
        // is empty, so no device can follow it and the weekly reading
        // finds nothing there — its tracks were put among the kept uploads
        // by hand (37, 2026-12-01), and a new album is put there the same
        // way.
        Item(id: "UC7o-xjzclYRy3j2M5o5DSVA", title: "김민영 KIM MIN YOUNG", handle: ""),
    ]

    /// The channels a device starts with.
    static var all: [Item] { chosen + catalogTeams + referred }

    /// The channels the catalog's videos are read from: a device's, and
    /// the ones read for the catalog alone.
    static var read: [Item] { all + catalogOnly }

    private static let marks: [String: (only: [String], except: [String])] = Dictionary(
        read.filter { !$0.only.isEmpty || !$0.except.isEmpty }.map { ($0.id, ($0.only, $0.except)) },
        uniquingKeysWith: { a, _ in a })

    /// Whether a video of this channel is taken at all — by a device into
    /// its feed (FeedStore), and by the catalog into its videos
    /// (Tools/build-video-index.swift): one rule for both. Every video of
    /// a channel taken whole, and of a channel not on the list; of one
    /// with `only`, the videos whose titles are marked as its songs (user,
    /// 2026-11-27: 「찬양곡 영상들만」).
    static func keeps(title: String, of channelId: String?) -> Bool {
        guard let channelId, let mark = marks[channelId] else { return true }
        func has(_ words: [String]) -> Bool { words.contains { title.range(of: $0, options: .caseInsensitive) != nil } }
        return (mark.only.isEmpty || has(mark.only)) && !has(mark.except)
    }
}
