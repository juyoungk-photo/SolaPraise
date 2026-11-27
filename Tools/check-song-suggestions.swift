//
//  check-song-suggestions.swift
//  SolaPraise
//
//  Checks what the player suggests searching next.
//
//  WHY THIS EXISTS: every part of this is a heuristic over text that teams
//  format however they like, and each part fails quietly. A title cleaned
//  too little searches for one upload instead of the song. A credit line
//  taken for a lyric suggests searching "Vocal 김은혜". A hook found where
//  there is none invents a confession the song does not make. None of these
//  throws; they just make the suggestions useless.
//
//  The main case is the one the feature was described with: 「어려운 일 당할
//  때」, whose hook is 「예수 의지합니다」 and whose first line is its title.
//
//  Run:
//      swiftc -O -o /tmp/suggestcheck \
//          Sources/Feed/SongSearchSuggestions.swift Tools/check-song-suggestions.swift
//      /tmp/suggestcheck
//

import Foundation

@main
struct CheckSongSuggestions {

    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok {
            let text = detail()
            if !text.isEmpty { print("       \(text)") }
            failures += 1
        }
    }

    static func main() {
        // A description shaped like a real worship upload: credits, a link,
        // a set list, then the lyrics with the chorus repeated.
        let description = """
        찬송가 543장 어려운 일 당할 때 (통일 342장)
        Vocal 김은혜 · Piano 박주영
        작사: Arthur Simpson / 편곡: 피아워십
        https://www.instagram.com/fiaworship
        #찬송가 #어려운일당할때

        00:00 어려운 일 당할 때
        03:12 기도

        어려운 일 당할 때
        나의 믿음 적으나
        의지하는 내 주님
        더욱 의지합니다
        예수 의지합니다
        예수 의지합니다
        어려운 일 당할 때
        예수 의지합니다
        """

        let title = "어려운 일 당할 때 (피아버전) / SIMPLY TRUSTING EVERY DAY (FIA.Ver) - 피아워십"
        let suggestions = SongSearchSuggestions.make(title: title, description: description)
        let byKind = Dictionary(grouping: suggestions, by: \.kind)
        print("suggested:", suggestions.map { "\($0.caption)=\($0.query)" })

        check("title is cleaned to the song's name",
              byKind[.title]?.first?.query == "어려운 일 당할 때",
              "got \(byKind[.title]?.first?.query ?? "nil")")
        check("the hymn number is found",
              byKind[.hymn]?.first?.query == "찬송가 543장",
              "got \(byKind[.hymn]?.first?.query ?? "nil")")
        check("the hook is the repeated line",
              byKind[.hook]?.first?.query == "예수 의지합니다",
              "got \(byKind[.hook]?.first?.query ?? "nil")")
        check("the first line is dropped because it IS the title",
              byKind[.firstLine] == nil,
              "got \(byKind[.firstLine]?.first?.query ?? "nil")")
        check("no credit line is taken for a lyric",
              !suggestions.contains { $0.query.contains("Vocal") || $0.query.contains("작사") })
        check("no two suggestions search the same thing",
              Set(suggestions.map { SongSearchSuggestions.normalised($0.query) }).count
              == suggestions.count)

        // Title cleaning on its own, across the shapes uploads take.
        let titles: [(String, String)] = [
            ("주님 뜻대로 살기로 했네 No Turning Back | 더라이트 워십 Live", "주님 뜻대로 살기로 했네"),
            ("[4k] 나의 믿음 주께 있네 (Solo. 범키) - 피아워십", "나의 믿음 주께 있네"),
            ("주의 약속하신 말씀 위에 서 Standing On The Promises", "주의 약속하신 말씀 위에 서"),
            ("【MV】 은혜", "은혜")
        ]
        for (raw, want) in titles {
            let got = SongSearchSuggestions.clean(raw)
            check("clean: \(want)", got == want, "got \"\(got)\"")
        }

        // Scripture, and the bare "N장" that is NOT a hymn.
        check("a psalm is found",
              ScriptureReferenceText.passage(in: "오늘의 말씀 시편 23편 묵상") == "시편 23편",
              "got \(ScriptureReferenceText.passage(in: "오늘의 말씀 시편 23편 묵상") ?? "nil")")
        check("a verse range is found",
              ScriptureReferenceText.passage(in: "본문: 요한복음 3:16") == "요한복음 3:16",
              "got \(ScriptureReferenceText.passage(in: "본문: 요한복음 3:16") ?? "nil")")
        check("시편 23장 is a chapter, not hymn 23",
              SongSearchSuggestions.hymnNumber(in: "시편 23장 낭독") == nil,
              "got \(SongSearchSuggestions.hymnNumber(in: "시편 23장 낭독").map(String.init) ?? "nil")")

        // THE CASE THAT SHIPPED BROKEN: English role, then a Korean name.
        // Every one of these contains Hangul, and 「Lyrics 김작사」 was offered
        // as the song's first line. Names here are placeholders.
        let credits = """
        Lyrics 김작사
        Music 김작곡
        Worship Leader 박인도, 이찬양
        Vocals 최보컬, 정보컬
        Piano 한건반
        B.Guitar 윤베이스 ( https://www.youtube.com/@example )
        Color graded by 오영상
        Mixed by 서믹스 @Studio
        Arrangement by 예시워십
        Location 예시교회 (서울)
        Special Thanks to 후원자들
        *목요 예배 영상은 매주 목요일에 업로드 됩니다.
        """
        let fromCredits = SongSearchSuggestions.lyricLines(in: credits)
        check("a credit block yields no lyric lines",
              fromCredits.isEmpty, "got \(fromCredits)")
        let creditSuggestions = SongSearchSuggestions.make(
            title: "주님께 영광 높이 드리세 / GLORY TO THE LORD MOST HIGH - 예시워십",
            description: credits)
        check("credits never become 첫소절 or 중심 가사",
              !creditSuggestions.contains { $0.kind == .firstLine || $0.kind == .hook },
              "got \(creditSuggestions.map { "\($0.caption)=\($0.query)" })")

        // THE SECOND CASE THAT SHIPPED BROKEN: once credits were caught, a
        // contact line became the 첫소절. It has Hangul and is not a credit.
        let contact = """
        Location 예시교회
        *사역 및 후원 문의
        ☎️032-000-0000 (오전 9시  - 오후 6시)
        📞010-0000-0000 (오전 9시  - 오후 6시)
        매주 목요일 저녁에 업로드 됩니다
        """
        let fromContact = SongSearchSuggestions.make(title: "은혜 | 예시", description: contact)
        check("a contact block yields no 첫소절 or 중심 가사",
              !fromContact.contains { $0.kind == .firstLine || $0.kind == .hook },
              "got \(fromContact.map { "\($0.caption)=\($0.query)" })")
        check("a phone line is never a lyric",
              !SongSearchSuggestions.lyricLines(in: contact).contains { $0.contains("오전") })
        check("one stray Korean sentence is not a lyric block",
              SongSearchSuggestions.lyricBlock(in: contact).isEmpty,
              "got \(SongSearchSuggestions.lyricBlock(in: contact))")

        // And a real lyric block, with no title collision, does give 첫소절.
        let verse = """
        크신 주께 영광돌리세
        날 위해 십자가 지신 주
        그 사랑 끝이 없도다
        """
        let withVerse = SongSearchSuggestions.make(title: "영광의 찬송 | 예시", description: verse)
        check("a genuine lyric block gives its first line",
              withVerse.first { $0.kind == .firstLine }?.query == "크신 주께 영광돌리세",
              "got \(withVerse.map { "\($0.caption)=\($0.query)" })")

        // A song with no lyrics in its description offers what it has and
        // invents nothing.
        let bare = SongSearchSuggestions.make(title: "은혜 | 손경민", description: "Live at 2026")
        check("no lyrics → no hook and no first line",
              !bare.contains { $0.kind == .hook || $0.kind == .firstLine },
              "got \(bare.map(\.caption))")
        check("no lyrics → still offers the title",
              bare.first?.query == "은혜", "got \(bare.first?.query ?? "nil")")

        // REAL TITLE SHAPES, measured on 96 recent uploads from the app's
        // worship channels. Person names are placeholders.
        func titleSuggestions(_ title: String, _ description: String = "", channel: String? = nil) -> [String] {
            SongSearchSuggestions.make(title: title, description: description, channel: channel)
                .filter { $0.kind == .title }.map(\.query)
        }
        let shapes: [(String, String, String?, [String])] = [
            // Singer first: the song is the OTHER part; the singer is in the credits.
            ("가수명 - 너 근심 걱정 말아라  |  Delivery Project",
             "[Credit]\n🎙️ Voc | 가수명", "Delivery Project", ["너 근심 걱정 말아라"]),
            // A headline first; the description's hashtag names the song.
            ("출근길에 딱 - 선하신 목자", "#선하신목자 #복음성가", "ALL THAT HYMNㅣ올댓힘", ["선하신 목자"]),
            // A hymn number marks the song part.
            ("해와 달이 아무리 빛나도 - 만유의 주재 32장", "", nil, ["만유의 주재"]),
            // 「ㅣ」 as a bar, the team after it.
            ("은밀한 곳 조용한 곳에ㅣANOINTING CLIP", "", "ANOINTING", ["은밀한 곳 조용한 곳에"]),
            // A service stream names no song.
            ("2026_1001ㅣ어노인팅목요예배ㅣ인도_ 인도자", "", "ANOINTING", []),
            ("2026-10-06ㅣ예수전도단 화요모임", "", "예수전도단 화요모임 YWAM Worship Korea", []),
            ("2027 FIC Winter Camp - Teaser", "", "F.I.A", []),
            // A track number is not part of the title.
            ("01. 은혜 | 예시워십", "", nil, ["은혜"]),
            ("Track 3 주님 뜻대로 살기로 했네", "", nil, ["주님 뜻대로 살기로 했네"]),
            // A medley is two songs.
            ("예수 우리 왕이여 + 나는 찬양하리라", "", nil, ["예수 우리 왕이여", "나는 찬양하리라"]),
            // An English title must survive a channel named 「… The Light」.
            ("나의 갈 길 다 가도록 All the Way My Savior Leads Me | 찬송가 384장 | 더라이트 워십 Live",
             "", "더라이트 The Light", ["나의 갈 길 다 가도록"]),
            // Bold Unicode letters in the packaging, and a key.
            ("임재 Come Holy Spirit - 마커스워십 𝑳𝒊𝒗𝒆 𝑪𝒍𝒊𝒑 | A Key", "", "MARKERS WORSHIP", ["임재"]),
        ]
        for (title, description, channel, want) in shapes {
            let got = titleSuggestions(title, description, channel: channel)
            check("title: \(title.prefix(34))", got == want, "got \(got), want \(want)")
        }

        // 첫소절 must be a lyric, never names, a team or prose.
        let names = "Vocal\n김기현 조성민\n곽세아, 김다솜, 김서희\n이다혜 이서연 정은용"
        check("a list of names is not 첫소절",
              !SongSearchSuggestions.make(title: "예시 | 팀", description: names)
                .contains { $0.kind == .firstLine })
        let prose = "이 시간을 통해 조용히 주님 앞에 머물며,\n고통하는 영혼들의 멍에가 끊어지고\n북한 땅에 하나님의 자유가 임하도록\n함께 기도해 주시길 바랍니다."
        check("a prose paragraph is not 첫소절",
              !SongSearchSuggestions.make(title: "예시 | 팀", description: prose)
                .contains { $0.kind == .firstLine })
        let hymnVerse = "[1절]\n나의 갈 길 다 가도록\n예수 인도하시니\n내 주 안에 있는 긍휼\n어찌 의심하리요"
        check("「인도하시니」 is a lyric, not a credit",
              SongSearchSuggestions.lyricBlock(in: hymnVerse).first == "나의 갈 길 다 가도록",
              "got \(SongSearchSuggestions.lyricBlock(in: hymnVerse))")
        check("a hymn range in a channel blurb is not this hymn",
              SongSearchSuggestions.make(title: "선하신 목자 | 예시",
                                         description: "찬송가 1장부터 645장까지 매주 한 곡씩")
                .allSatisfy { $0.kind != .hymn })

        // An upload whose description opens with the album: the Korean
        // song name is still the one 「다른 버전」 searches.
        let albumFirst = SongSearchSuggestions.songTitles(
            title: "새 노래 | NEW SONG | 어느 워십 | Album Name",
            description: "Album Name | 어느 워십\n새 노래 [NEW SONG]", channel: "어느 워십")
        check("the album opening a description is not the song", albumFirst.first == "새 노래", "got \(albumFirst)")

        // MARK: The song among the rest of a title — shapes real feeds
        // had read as the singer, the church or nothing. Made-up titles.

        func read(_ title: String, _ channel: String) -> [String] {
            SongSearchSuggestions.songTitles(title: title, description: "", channel: channel)
        }
        for (title, channel, want) in [
            // The singer in brackets beside the song threw the song out whole.
            ("고요한 들판 (홍길동 찬송가 3집)", "홍길동 공식 유튜브", ["고요한 들판"]),
            ("'고요한 들판 (with. 누구)' Live Clip", "어느 크리에이티브", ["고요한 들판"]),
            ("고요한 들판 feat. 누구", "다른 채널", ["고요한 들판"]),
            // 「worship」 in the song's own English title.
            ("마음의 노래 the Heart of Worship | Some Writer - 하늘워십 Sky Worship", "하늘워십 Sky Worship", ["마음의 노래"]),
            // Where it was filmed, after the episode.
            ("[4k] Sky Maker 스카이메이커  |  배달 프로젝트 Ep.27 - 가나시 다라교회", "배달 프로젝트", ["Sky Maker 스카이메이커"]),
            ("우리는 주의 교회 | 하늘워십", "하늘워십", ["우리는 주의 교회"]),
            // The team by the front of its name; the occasion; the kind.
            ("옹기쟁이 - 고요한 들판 | 라이브", "옹기쟁이선교단 Official", ["고요한 들판"]),
            ("찬양 - 고요한 들판", "홍길동 Official", ["고요한 들판"]),
            ("입례ㅣ고요한 들판 [하늘워십]", "하늘워십", ["고요한 들판"]),
            ("고난주간 | 고요한 들판 | 하늘워십 Sky Worship", "하늘워십 Sky Worship", ["고요한 들판"]),
            // A hyphen set tight: the singer, or the kind.
            ("고요한 들판-홍길동 Quiet Field", "어느 노래공방", ["고요한 들판"]),
            ("고요한 들판-반주음악 / Quiet Field-Accompaniment", "어느 노래공방", ["고요한 들판"]),
            ("고요한 들판 (원곡-홍길동)", "다른 채널", ["고요한 들판"]),
            // Medleys: with a dot, and three songs.
            ("고요한 들판 (Quiet Field) · 새 아침 (New Morning) | 하늘 라이브 워십", "하늘워십", ["고요한 들판", "새 아침"]),
            ("새벽의 노래 + 아침의 노래 + 저녁의 노래 - 하늘워십", "하늘워십", ["새벽의 노래", "아침의 노래", "저녁의 노래"]),
            // The Korean title in parentheses, beside one in another script
            // that the index takes out before reading.
            ("어느팀 '? (고요한 들판)' (, )", "어느팀 Official", ["고요한 들판"]),
            // The team's Korean name beside its hyphened one.
            ("SKY SONG | 케이어스 K-US | 2026 (KOR / ENG)", "K-US Ministry", ["SKY SONG"]),
            // A name with 「가사」 in it is not the word.
            ("나가사와의 노래 | 하늘워십", "하늘워십", ["나가사와의 노래"]),
            // What stands in brackets is not cut in the middle.
            ("고요한 들판 (Full band ver - Solo.길동) - ep.8 가나 교회", "배달 프로젝트", ["고요한 들판"]),
            ("고요한 들판 [곡. 홍길동 / 바이올린. 김가나 / 노래. 이다라] - 하늘워십 (SKYWORSHIP)", "하늘워십SkyWorship", ["고요한 들판"]),
            ("[사순절 연주] 고요한 들판    (하늘 정규 6집 /      Pf. Quiet'Own)", "하늘선교단", ["고요한 들판"]),
            ("고요한 들판 | Quiet Field [하늘시아 | skysia]", "SKYSIA 하늘시아", ["고요한 들판"]),
            // A quoted album inside the brackets is not the song.
            ("고요한 들판 (홍길동 3집 \"오늘,아침\")", "홍길동 공식 유튜브", ["고요한 들판"]),
            // Who made the video, and who else sings.
            ("[MV] 고요한 들판 (Quiet Field) by. 하늘워십(Sky Worship)", "하늘워십SkyWorship", ["고요한 들판"]),
            ("고요한 들판 by.하늘워십 (SKYWORSHIP)", "하늘워십SkyWorship", ["고요한 들판"]),
            ("[MV, Chord Video] 고요한 들판 feat.홍길동 (Quiet Field)", "하늘워십SkyWorship", ["고요한 들판"]),
            // 「가수 - 곡」: one short word, then a title of several words.
            ("[4k] 길동 - 고요한 들판  |  배달 프로젝트 Ep.23 - 가나 다라교회", "배달 프로젝트", ["고요한 들판"]),
            // — not across a bar, and not before one word.
            ("소원 | 고요한 들판 | 하늘워십", "하늘워십", ["소원"]),
            ("소원 - 길동", "어느 채널", ["소원"]),
            // A Korean title in brackets beside the English one.
            ("Quiet Field (고요한 들판) - 식탁워십 Table Worship", "TABLE WORSHIP", ["고요한 들판"]),
            ("Quiet Field (한국어 공식 번안)", "어느 채널", ["Quiet Field"]),
            ("고요한 들판 / QUIET FIELD (어느 미니스트리) - 하늘워십", "하늘워십", ["고요한 들판"]),
            // 「 _」 separates; 「인도_ 누구」 does not become a song.
            ("[worship session] 고요한 들판 _ Live remix Version", "어느 공장", ["고요한 들판"]),
            ("2026_1001ㅣ하늘목요예배ㅣ인도_ 홍길동", "하늘워십", []),
            // An emoji drawn as a symbol separates too.
            ("고요한 들판 ✝ 지나간 것은 지나갔네 (새 아침으로)", "어느 뮤직", ["고요한 들판"]),
            // A title that opens with an emoji opens with a headline.
            ("🔥 \"온 들판이 주를 노래하네\" | 고요한 들판", "어느 뮤직", ["고요한 들판"]),
            ("👑 주의 사랑은 영원히 나를 붙드십니다 | 고요한 들판", "어느 뮤직", ["고요한 들판"]),
            // Across a slash, a title of several words is the next song.
            ("[SKY Worship] 고요한 들판 / 새 아침의 노래", "Sky Worship", ["고요한 들판", "새 아침의 노래"]),
            ("고요한 들판 / QUIET FIELD - 하늘워십", "하늘워십", ["고요한 들판"]),
            ("고요한 들판 | 묵상 / 기도에 어울리는 찬양 - Quiet Field (가사포함)", "어느 찬송", ["고요한 들판"]),
            // How it is played, what it is for, hashtags left in the title.
            ("고요한 들판 라이브(guitar solo 홍길동)", "어느 채널", ["고요한 들판"]),
            ("고요한 들판 피아노 ver 🎹 | ccm 피아노 찬양 연주", "하늘선교단", ["고요한 들판"]),
            ("고요한 들판 MR(반주음악) 교회에서 자유롭게 사용하세요.", "어느 채널", ["고요한 들판"]),
            ("고요한 들판 #하늘 #노래 #ccm#어느특집", "하늘선교단", ["고요한 들판"]),
            ("찬양Live 고요한 들판 - 홍길동 (with.김가나,이다라)", "홍길동", ["고요한 들판"]),
            // People by what they do; who sings with whom; a gathering.
            ("노래 - Part2. 이야기 /  홍길동 작곡가", "어느 채널", ["노래"]),
            ("홍길동 x 하늘플로우 (SKYFLOW) _고요한 들판 Quiet Field", "어느 공장", ["고요한 들판"]),
            ("[MV] Masterpiece | 아침을 여는 모임 by.하늘워십 (SKYWORSHIP)", "하늘워십SkyWorship", ["Masterpiece"]),
        ] {
            check("「\(title)」 is \(want)", read(title, channel) == want, "got \(read(title, channel))")
        }

        // Where songs are known apart from the video (the catalog), the
        // known one is the song.
        let knownSongs = Set(["푸른 언덕", "바람의 기도", "시편 139편", "아침", "Green Hill", "주님의 선하심", "rise", "shout",
                              "Solus Verbum: 푸른 언덕"].map(SongSearchSuggestions.normalised))
        SongSearchSuggestions.isKnownSong = { knownSongs.contains(SongSearchSuggestions.normalised($0)) }
        for (title, channel, want) in [
            ("기타 한 대로 경쾌하게 - 푸른 언덕", "어느 찬송", ["푸른 언덕"]),
            ("김가수 - 푸른 언덕  |  배달 프로젝트", "배달 프로젝트", ["푸른 언덕"]),
            ("[어느 주간 6일] 우리를 위해 지신 그 길의 무게 — 푸른 언덕", "어느 선교단", ["푸른 언덕"]),
            ("푸른 언덕 | 바람의 기도 | 2026 어느 Conference", "어느 컨퍼런스", ["푸른 언덕", "바람의 기도"]),
            ("[4k] 시편 139편 (Psalm 139)  |  배달 프로젝트 Ep.14 - 가나구 다라교회", "배달 프로젝트", ["시편 139편"]),
            // A medley's other songs need not be known to be sung.
            ("모르는 노래 + 푸른 언덕 + 또 모르는 노래 - 하늘워십", "하늘워십", ["모르는 노래", "푸른 언덕", "또 모르는 노래"]),
            // Its English title beside it is the same song, not a second.
            ("푸른 언덕 | Green Hill | 하늘워십", "하늘워십", ["푸른 언덕"]),
            // 「곡-가수」: after a tight hyphen stands the singer, though
            // the catalog has a song of that name.
            ("서곡-아침 Prologue", "어느 노래공방", ["서곡"]),
            ("푸른 언덕-바람의 기도 (Shout) |  배달 프로젝트", "배달 프로젝트", ["푸른 언덕", "바람의 기도"]),
            // Known by the name in its brackets: this part is the song.
            ("길동 - 그린힐 (Green Hill)  |  배달 프로젝트", "배달 프로젝트", ["그린힐"]),
            // The Korean title in brackets, though it reads as two names.
            ("[예배실황] Wind Prayer (주님의 선하심) - 길동  |  Welcome Day", "배달 프로젝트", ["주님의 선하심"]),
            ("[입례 ] (푸른 언덕) | SKYLOVE 하늘러브 - 식탁워십 Table Worship", "TABLE WORSHIP", ["푸른 언덕"]),
            ("어느팀 ' (아침)' ()", "어느팀 Official", ["아침"]),
            // A song the catalog has in English, standing first.
            ("green hill - 내니 두려워말아라", "어느 공장", ["green hill"]),
            ("푸른 들 / GREEN HILL - 하늘워십", "하늘워십", ["푸른 들"]),
            ("👑 오직 주만이 내 삶의 노래이십니다 | Green Hill", "어느 뮤직", ["Green Hill"]),
            // Across a slash and across commas.
            ("[SKY Worship] 모르는 노래 하나 / 푸른 언덕", "Sky Worship", ["모르는 노래 하나", "푸른 언덕"]),
            ("푸른 언덕, 아침 / Green Hill, Morning l SKY WORSHIP X 한밤의 노래", "Sky Worship", ["푸른 언덕", "아침"]),
            ("봄, 그 바람 l SKY WORSHIP", "Sky Worship", ["봄, 그 바람"]),
            // A list by its commas, where the catalog has one of its
            // songs by a title of several words — and the title is no
            // caption, and nothing else in it could be the song.
            ("모르는 노래 하나, 푸른 언덕 | SKY CLIP", "Sky Worship", ["모르는 노래 하나", "푸른 언덕"]),
            ("푸른 언덕(바람이 분다), 저 들에 뛰놀리 l SKY WORSHIP X 한밤의 노래", "Sky Worship", ["푸른 언덕", "저 들에 뛰놀리"]),
            ("푸른 언덕, Deep Water Calls, 바람의 기도 l SKY WORSHIP X 한밤의 노래", "Sky Worship",
             ["푸른 언덕", "Deep Water Calls", "바람의 기도"]),
            ("하늘빛, 날 세우는 손, 푸른 언덕 / Skylight, Wake, Hill l SKY WORSHIP", "Sky Worship", ["하늘빛", "날 세우는 손", "푸른 언덕"]),
            ("모르는 노래 하나, 또 모르는 노래 메들리  |  배달 프로젝트 Ep.2 - 가나구 다라교회", "배달 프로젝트",
             ["모르는 노래 하나", "또 모르는 노래"]),
            // One word the catalog has is no anchor: one song's name.
            ("아침, 우리의 노래 (Official) | 하늘워십", "하늘워십", ["아침, 우리의 노래"]),
            ("낮엔 푸른 언덕, 밤엔 달처럼 | 어느 찬송, 대림절", "어느 찬송", ["낮엔 푸른 언덕, 밤엔 달처럼"]),
            // A headline before the song, and an English title's comma.
            ("[어느 주간 3일] 푸른 언덕, 우리를 위해 흘리신 눈물 — 바람의 기도", "어느 선교단", ["바람의 기도"]),
            ("푸른 언덕 I Love Your Hill, Lord | 하늘워십", "하늘워십", ["푸른 언덕"]),
            // An album of two words, each of them some song's name.
            ("02 Keep on Running | 케이어스 K-US | RISE, Shout (KOR / ENG Sub)", "K-US Ministry", ["Keep on Running"]),
            // The quoted words name the concert; the catalog has the song.
            ("하늘 / 푸른 언덕 / 어느 평화를 위한 릴레이 콘서트 \"샬롬! 가나다\"", "하늘선교단", ["푸른 언덕"]),
            // A theme with a colon is not the song, though the catalog
            // took it for one.
            ("What I Know (Some Worship) | 2026 Some Conference | Solus Verbum: 푸른 언덕", "어느 컨퍼런스", ["What I Know"]),
        ] {
            check("known: 「\(title)」 is \(want)", read(title, channel) == want, "got \(read(title, channel))")
        }
        SongSearchSuggestions.isKnownSong = nil

        // A song a person named (곡 제목 확인, a 순서's title) is searched
        // for in place of the reading — which took the series for the song.
        // Made-up titles.
        let named = SongSearchSuggestions.make(title: "새벽 기도회 시리즈 | 빛의 노래 | 하늘팀",
                                               description: nil, song: "빛의 노래")
        let namedTitles = named.filter { $0.kind == .title }.map(\.query)
        check("a named song is the title suggestion, alone", namedTitles == ["빛의 노래"], "\(namedTitles)")
        let unnamed = SongSearchSuggestions.make(title: "빛의 노래 | 하늘팀", description: nil, song: "  ")
        check("a blank name leaves the reading", unnamed.contains { $0.kind == .title && $0.query == "빛의 노래" },
              "\(unnamed.map(\.query))")

        print(failures == 0 ? "\nall suggestion checks passed" : "\n\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
