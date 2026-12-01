//
//  check-song-index.swift
//  SolaPraise
//
//  Checks the song index behind the 찬양 tab's lenses, search, 별자리,
//  흐름 and 지도: one song from three sources is one entry, the leader's
//  tags beat what is read, a channel's sign-off is not read as lyrics, keys
//  move as a musician would say, and a typed 「빠른 G 감사」 is three chips.
//  Titles, lyrics and channels here are made up.
//
//  WHY THIS EXISTS: every one of these fails quietly — a song split in two
//  is a shelf with half its history; a theme read from boilerplate puts a
//  whole channel under 경배; a key step named wrong is a 콘티 that stumbles.
//
//  Run:
//      swiftc -O -o /tmp/songindex \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Feed/SongKey.swift Sources/Feed/SongNote.swift \
//          Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
//          Sources/Feed/SongFlowMap.swift Sources/Feed/PassageThemes.swift \
//          Sources/Chords/WorshipSetParser.swift Sources/Feed/SongIndexJoin.swift \
//          Tools/check-song-index.swift
//      /tmp/songindex
//

import Foundation

@main
enum CheckSongIndex {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }
    static func day(_ text: String) -> Date {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
        return f.date(from: text)!
    }

    static func main() {
        // MARK: Themes

        expect(SongThemes.inTitle("감사의 노래") == ["감사"], "감사 in a title")
        expect(SongThemes.inTitle("Making Waves").isEmpty, "「king」 is not read inside 「making」")
        expect(SongThemes.inTitle("King of Kings").contains("영광"), "「king of kings」 is 영광")
        expect(SongThemes.inTitle("피아노 연주").isEmpty, "피아노 is not 피")
        expect(SongThemes.theme(forTag: "#결단")?.name == "헌신", "결단 is 헌신")
        expect(SongThemes.theme(forTag: "보혈")?.name == "십자가", "보혈 is 십자가")
        expect(SongThemes.theme(forTag: "찬송가") == nil, "찬송가 is not a theme")
        let lines = SongThemes.lyricLines("""
        아침 햇살 속에 감사의 노래
        Vocal: 누군가 / Piano: 누군가
        https://example.com/give
        #감사 #예배
        감사로 오늘을 열어요
        """)
        expect(lines == ["아침 햇살 속에 감사의 노래", "감사로 오늘을 열어요"], "lyric lines keep the lyrics only: \(lines)")
        expect((SongThemes.mood(["기쁨"]) ?? 0) > 0.5 && (SongThemes.mood(["회개"]) ?? 0) < -0.5, "mood runs 고백 to 선포")

        // MARK: Keys

        expect(KeyMove(from: SongKey("G"), to: SongKey("A"))?.label == "온음 위", "G→A is a whole step up")
        expect(KeyMove(from: SongKey("G"), to: SongKey("A"))?.ease == 1, "a whole step is a usual lift")
        expect(KeyMove(from: SongKey("G"), to: SongKey("Em"))?.relative == true, "G→Em is the relative minor")
        expect(KeyMove(from: SongKey("Em"), to: SongKey("G"))?.ease == 2, "Em→G needs no seam")
        expect(KeyMove(from: SongKey("G"), to: SongKey("Eb"))?.label == "장3도 아래", "G→E♭ is a major third down")
        expect(KeyMove(from: SongKey("G"), to: SongKey("Eb"))?.ease == 0, "G→E♭ wants a bridge")
        expect(KeyMove(from: SongKey("D"), to: SongKey("G"))?.label == "4도 위", "D→G is a fourth up")
        expect(KeyMove(from: nil, to: SongKey("G")) == nil, "no key, no move")

        // MARK: Building

        let notes = [
            SongNote(title: "새벽의 노래", key: "G", tempo: "빠름", tags: SongNote.tags("입례, #감사, 찬송가")),
            SongNote(title: "고요한 들판", key: "D", tempo: "느림", tags: ["결단"]),
            SongNote(title: "푸른 언덕", key: "A", tempo: "보통"),
            SongNote(title: "아무 말 없는 곡")
        ]
        expect(SongNote.tags("입례, #감사, 찬송가 #감사") == ["입례", "감사", "찬송가"], "tags read once each")
        let services = [
            SongIndex.Service(date: day("2026-03-01"), songs: [
                .init(title: "새벽의 노래", key: "G"), .init(title: "푸른 언덕", key: "A"),
                .init(title: "고요한 들판", key: "D", slot: .offering)
            ]),
            SongIndex.Service(date: day("2026-10-04"), songs: [
                .init(title: "새벽의 노래", key: "A"), .init(title: "푸른 언덕", key: "A"), .init(title: "강가의 아침", key: "Eb")
            ]),
            SongIndex.Service(date: day("2026-12-06"), songs: [.init(title: "푸른 언덕 + 강가의 아침", key: "A")])
        ]
        let signOff = "함께 예배합니다 Example Worship\n후원: https://example.com"
        let videos = [
            SongIndex.Video(videoId: "v1", title: "[Live] 새벽의 노래 | Example Worship", channel: "Example Worship",
                            channelId: "C1", description: "새벽 빛 속에\n" + signOff, published: day("2026-09-01")),
            SongIndex.Video(videoId: "v2", title: "강가의 아침 (Official MV) | Example Worship", channel: "Example Worship",
                            channelId: "C1", description: "기쁨으로 춤추며\n기뻐하며 노래해\n기쁨이 넘치네\n" + signOff,
                            published: day("2026-09-02")),
            SongIndex.Video(videoId: "v3", title: "별빛 아래서 | Example Worship", channel: "Example Worship",
                            channelId: "C1", description: "고요히 머물러\n" + signOff, published: day("2026-09-03")),
            SongIndex.Video(videoId: "v4", title: "새벽의 노래 - 피아노 커버", channel: "다른 채널",
                            channelId: "C2", published: day("2026-09-04"))
        ]
        let built = SongIndex.build(notes: notes, services: services, videos: videos)
        let now = day("2026-11-18")

        let dawn = built.entry(titled: "새벽의 노래")
        expect(dawn != nil, "the song is in the index")
        expect(built.entries.filter { $0.title.contains("새벽의 노래") }.count == 1, "one song from three sources is one entry")
        expect(dawn?.videos.sorted() == ["v1", "v4"], "both its videos are on it: \(dawn?.videos ?? [])")
        expect(dawn?.confirmedThemes == ["감사"], "the tag's theme is confirmed")
        expect(dawn?.otherTags == ["찬송가"], "a tag that is no theme is kept as it is")
        expect(dawn?.slots.contains(.opening) == true, "입례 and being sung first both say 여는 찬양")
        expect(dawn?.originalKey == SongKey("G") && dawn?.teamKey == SongKey("A"), "원키 G, last played in A")
        expect(dawn?.key == SongKey("A"), "the team's key is the one to choose by")
        expect(dawn?.tempo == .fast, "빠르기 from the leader's note")
        expect(dawn?.timesSung(before: now) == 2, "sung twice")

        let quiet = built.entry(titled: "고요한 들판")
        expect(quiet?.confirmedThemes == ["헌신"], "결단 confirmed as 헌신")
        expect(quiet?.slots.contains(.offering) == true, "헌금 from the 순서's mark")
        expect(quiet?.slots.contains(.closing) == false, "a 헌금 song last in the 순서 is 헌금, not 마무리")

        let river = built.entry(titled: "강가의 아침")
        expect(river?.suggestedThemes.contains("기쁨") == true, "lyrics suggest 기쁨: \(river?.suggestedThemes ?? [])")
        expect(river?.suggestedThemes.contains("경배") == false, "the channel's sign-off is not read as lyrics")
        expect(river?.isComing(after: now) == true, "a medley's songs are each in the service")
        expect(built.entry(titled: "별빛 아래서")?.themes.isEmpty == true, "one line of lyrics suggests nothing")

        let hill = built.entry(titled: "푸른 언덕")!
        expect(built.together[dawn!.id]?[hill.id] == 2, "sung together twice")
        expect(built.followed[dawn!.id]?[hill.id] == 2, "followed it twice")
        expect(built.followed[hill.id]?[river!.id] == 2, "a medley's songs follow one another")

        // MARK: Neighbours, flow

        let together = built.neighbours(of: dawn!.id, by: .together)
        expect(together.first?.entry.id == hill.id, "the song sung beside it most comes first")
        expect(together.first?.reasons.contains("바로 다음 2번") == true, "and says it followed")
        let next = built.neighbours(of: dawn!.id, by: .next)
        expect(next.first?.entry.id == hill.id, "the team's habit leads 「이어 부르기」")
        var flat = river!
        flat.teamKey = SongKey("Eb")
        let seams = built.seams([hill, flat])
        expect(seams.first?.move?.label == "증4도" && seams.first?.note != nil, "A→E♭ is a tritone, to prepare: \(seams.first?.move?.label ?? "-")")
        let smooth = built.seams([dawn!, hill])
        expect(smooth.first?.move?.label == "같은 키" && smooth.first?.note == nil, "A→A needs nothing said")
        let bridges = built.bridges(after: dawn, before: river, excluding: [dawn!.id, river!.id])
        expect(!bridges.isEmpty, "something is offered between them")
        expect(bridges.allSatisfy { $0.entry.key == nil || $0.reasons.first?.contains(" → ") == true },
               "a bridge says its keys as a path: \(bridges.first?.reasons ?? [])")

        // MARK: Shelves, map

        let themeShelves = built.shelves(.theme, now: now)
        expect(themeShelves.contains { $0.title == "감사" && $0.entries.contains { $0.id == dawn!.id } }, "감사 shelf has it")
        expect(themeShelves.contains { $0.title == "찬송가" }, "a plain tag is a shelf too")
        let keyShelves = built.shelves(.key, now: now)
        expect(keyShelves.first?.title == "A", "A has the most songs: \(keyShelves.map(\.title))")
        let memory = built.shelves(.memory, now: now)
        expect(memory.contains { $0.title == "곧 부를 곡" }, "coming songs shelf")
        expect(memory.first { $0.title == "한동안 안 부른 곡" }?.entries.contains { $0.id == quiet!.id } == true,
               "a song last sung in March is resting by November")
        // 부른 찬양 이어 듣기: the latest service first, and in a service
        // the order sung — not by title, which put 강가의 아침 first. A
        // song sung twice stands at the later service; one still to come
        // (the December medley) is not placed by it.
        expect(built.everSung(now: now).map(\.title) == ["새벽의 노래", "푸른 언덕", "강가의 아침", "고요한 들판"],
               "ever sung, in the order of each service: \(built.everSung(now: now).map(\.title))")
        expect(built.everSung(now: day("2026-09-01")).map(\.title) == ["새벽의 노래", "푸른 언덕", "고요한 들판"],
               "and before October, March's order alone: \(built.everSung(now: day("2026-09-01")).map(\.title))")
        // Song Map: a theme split by key, every song in a column.
        let choices = built.mapChoices(.theme)
        expect(choices.contains { $0.name == "감사" }, "감사 is a choice: \(choices.map(\.name))")
        let byKey = built.mapColumns(.theme, "감사", by: .key)
        expect(byKey.flatMap(\.entries).contains { $0.id == dawn!.id }, "a 감사 song is in a key column")
        expect(built.mapColumns(.key, "G", by: .theme).allSatisfy { !$0.entries.isEmpty }, "no empty column")
        expect(built.mapChoices(.tempo).map(\.name).filter { $0 != "모름" } == built.mapChoices(.tempo).map(\.name).filter { $0 != "모름" }
            .sorted { (Tempo.allCases.map(\.rawValue).firstIndex(of: $0) ?? 9) < (Tempo.allCases.map(\.rawValue).firstIndex(of: $1) ?? 9) },
               "빠르기 in its own order")

        // MARK: Queries

        let q = SongQuery.parse("빠른 G 감사 찬양")
        expect(q.tempo == .fast && q.key == SongKey("G") && q.themes == ["감사"] && q.words.isEmpty, "빠른 G 감사 찬양: \(q.chips)")
        expect(SongQuery.parse("감사찬양").themes == ["감사"], "감사찬양 is 감사")
        expect(SongQuery.parse("십자가의").themes == ["십자가"], "십자가의 is 십자가")
        let resting = SongQuery.parse("오래 안 부른 헌금")
        expect(resting.resting && resting.slot == .offering && resting.words.isEmpty, "오래 안 부른 헌금: \(resting.chips)")
        expect(SongQuery.parse("느린 Em").key == SongKey("Em"), "Em is a key")
        for place in SongIndex.Slot.allCases {
            var asked = SongQuery(); asked.slot = place; asked.tempo = .slow
            expect(SongQuery.parse(asked.text(without: 0)).slot == place, "\(place.rawValue) survives a chip taken off")
        }
        expect(SongQuery.parse(q.text(without: 0)) == { var x = q; x.key = nil; return x }(), "taking G off leaves 빠름 감사")
        expect(built.entry(titled: "강가의 아침")?.slots.contains(.closing) == true, "last of three is 마무리")
        let plain = SongQuery.parse("새벽의 노래")
        expect(!plain.isFaceted, "a title is no facet: \(plain.chips)")
        expect(!SongQuery.parse("Way Maker").isFaceted, "an English title is not a key")
        let a = SongQuery.parse("A 감사")
        expect(built.search(a, now: now).map(\.id) == [dawn!.id], "A 감사 finds the song played in A")
        expect(built.search(SongQuery.parse("G 감사"), now: now).map(\.id) == [dawn!.id], "and by its 원키 G")
        expect(built.search(SongQuery.parse("느린 감사"), now: now).isEmpty, "not when it is fast")
        expect(built.search(SongQuery.parse("오래 안 부른"), now: now).map(\.id) == [quiet!.id], "resting finds March's song")

        // MARK: Said more ways (2026-11-18)

        let last = SongQuery.parse("주일 마지막에 부를 잔잔한 곡")
        expect(last.slot == .closing && last.tempo == .slow && last.words.isEmpty, "주일 마지막에 부를 잔잔한 곡: \(last.chips)")
        expect(SongQuery.parse("신나는 축제 같은 곡").words.isEmpty, "같은 asks for nothing")
        expect(SongQuery.parse("성찬식 찬양").themes == ["십자가"], "성찬 is 십자가")
        expect(SongQuery.parse("감사를").themes == ["감사"], "감사를 is 감사")
        expect(SongQuery.parse("G키로").key == SongKey("G"), "G키로 is G")
        expect(SongQuery.parse("주의 은혜").words == ["주의"], "주의 stays a title word, not 주 + 의")
        let often = SongQuery.parse("요즘 많이 부른 곡")
        expect(often.often && !often.resting && often.words.isEmpty, "요즘 많이 부른: \(often.chips)")
        let never = SongQuery.parse("한번도 안 부른 G키 찬양")
        expect(never.unsung && !never.resting && never.key == SongKey("G"), "한번도 안 부른 is not 오래 안 부른: \(never.chips)")
        expect(SongQuery.parse(often.text(without: 0)) == SongQuery(), "taking 요즘 많이 부른 off leaves nothing")
        let december = day("2026-12-10")
        expect(Set(built.search(often, now: december).map(\.title)) == ["푸른 언덕", "강가의 아침"],
               "often: twice in six months — \(built.search(often, now: december).map(\.title))")
        let unsung = built.search(SongQuery.parse("안 불러본"), now: now).map(\.title)
        expect(unsung.contains("별빛 아래서") && !unsung.contains("새벽의 노래"), "안 불러본 is video-only songs: \(unsung)")
        let (found, unknown) = built.answer(SongQuery.parse("빠른 감사 축복송"), now: now)
        expect(unknown == ["축복송"] && found.map(\.id) == [dawn!.id], "a word no title has is left out, not a wall: \(unknown)")
        expect(built.answer(SongQuery.parse("빠른 새벽"), now: now).unknown.isEmpty, "a word a title has is kept")

        // MARK: The leader's notes (2026-11-19: on the device, not a sheet)

        expect(built.entry(titled: "아무 말 없는 곡") == nil, "a note that says nothing makes no song")
        expect(built.entry(titled: "강가의 아침")?.isNoted == false && dawn?.isNoted == true, "noted is the leader's songs only")

        expect(SongThemes.tags(["입례", "보혈"], adding: "십자가") == ["입례", "보혈"], "보혈 already says 십자가")
        expect(SongThemes.tags(["입례"], adding: "감사") == ["입례", "감사"], "a theme taken is a tag")
        expect(SongThemes.tags(["입례", "#감사", "감사절"], removing: "감사") == ["입례"], "every tag meaning 감사 goes")
        expect(SongThemes.tags(["입례"], adding: "없는주제") == ["입례"], "only a theme the app knows")


        // MARK: Not every upload is a song (2026-11-18)

        let uploads = ["2026-07-28ㅣ예시워십 화요모임", "16. 새벽의 노래  #예시팀 #예배캠프2025",
                       "화목제 : 하나님과 더욱 친밀하게 💌 예시 목요예배 | 26.07.30",
                       "우리 함께 찬양하며 걸어갈 이 길을, 기쁨과 믿음으로 함께 갑시다",
                       "푸른 언덕 + 바람의 기도 - 예시워십"]
        let read = SongIndex.build( services: [], videos: uploads.enumerated().map { i, title in
            SongIndex.Video(videoId: "u\(i)", title: title, channel: "예시팀")
        })
        expect(Set(read.entries.map(\.title)) == ["새벽의 노래", "푸른 언덕", "바람의 기도"],
               "a dated meeting, a theme and a caption are not songs; hashtags are not a title: \(read.entries.map(\.title))")

        // MARK: Keys from more places (2026-11-18)

        expect(SongIndex.statedKey(title: "새벽의 노래 (G key) | 예시팀") == SongKey("G"), "(G key) in a title")
        expect(SongIndex.statedKey(title: "[Bb] 고요한 들판") == SongKey("Bb"), "[Bb] in a title")
        expect(SongIndex.statedKey(title: "푸른 언덕 E키 반주") == SongKey("E"), "E키 in a title")
        expect(SongIndex.statedKey(title: "Way Maker (Live)") == nil, "(Live) is no key")
        expect(SongIndex.statedKey(title: "별빛 아래서 (C) 2024 예시팀") == nil, "(C) 2024 is a copyright")
        expect(SongIndex.statedKey(title: "Amazing Grace") == nil, "a word starting with A is no key")
        expect(SongIndex.statedKey(description: "가사\n주님 나를 부르시네\n\nKey : A\nKeyboard 김예시") == SongKey("A"), "Key : A line")
        expect(SongIndex.statedKey(description: "Keyboard : Daniel\nKeys - Esther\n(C) 2024 예시팀") == nil,
               "credits and a copyright are no key")
        expect(SongIndex.statedKey(description: "원키 F#m · 예배용") == SongKey("F#m"), "원키 F#m")
        expect(SongIndex.statedKey(title: "새벽의 노래 - 예시워십 | E-F Key") == SongKey("E"), "E-F Key starts in E")
        expect(SongIndex.statedKey(title: "고요한 들판 | F-Gb-G Key") == SongKey("F"), "F-Gb-G Key starts in F")
        expect(SongIndex.statedKey(title: "[반주MR] 푸른 언덕 MRㅣAb keyㅣGreen Hill") == SongKey("Ab"), "ㅣAb keyㅣ")
        let marked = WorshipSetParser.parse("02:20 - 1. 새벽의 노래 (Dawn) | Key: D\n07:09 - 2. 바람의 기도 | Key: E-F\n12:00 - 3. 푸른 언덕 | Key: D–E ")
        expect(marked.map(\.key) == ["D", "E", "D"], "| Key: D and | Key: E-F set lists: \(marked.map(\.key))")
        expect(marked.map(\.title) == ["새벽의 노래 (Dawn)", "바람의 기도", "푸른 언덕"], "their titles without the key: \(marked.map(\.title))")
        let tracks = WorshipSetParser.parse("00:00 / 01 새벽의 노래 (예시 사, 곡)\nㅣ노래 누군가\n01:59 / 02 바람의 기도 (예시 사, 곡)\n06:46 /04  푸른 언덕")
        expect(tracks.map(\.title) == ["새벽의 노래 (예시 사, 곡)", "바람의 기도 (예시 사, 곡)", "푸른 언덕"],
               "「/ 01」 track numbers are not the title: \(tracks.map(\.title))")
        expect(SongIndex.build( services: [], videos: [SongIndex.Video(videoId: "s", title: "새노래 전곡",
                description: "00:00 / 01 새벽의 노래 (예시 사, 곡)\n01:59 / 02 바람의 기도", isSong: false)])
                .entries.map(\.title) == ["새벽의 노래", "바람의 기도"], "and the index reads the songs without credits")

        let set = SongIndex.Video(videoId: "set1", title: "주일 예배 실황 2026", channel: "예시팀",
                                  description: "00:00 오프닝\n04:45 - 1. 새벽의 노래 | E\n10:15 - 2. 바람의 기도 | D\n",
                                  published: day("2026-10-01"), isSong: false)
        let lyric = SongIndex.Video(videoId: "lv1", title: "별빛 아래서 (A키) 가사", channel: "예시팀",
                                    description: "별빛 아래서\nKey: Bb", published: day("2026-10-02"))
        let keyed = SongIndex.build(notes: notes, services: services, videos: [set, lyric], known: [
            .init(title: "고요한 들판", key: SongKey("C")!, source: .chart),
            .init(title: "바람의 기도", key: SongKey("Eb")!, source: .studio),
            .init(title: "아무도 모르는 곡", key: SongKey("F")!, source: .chart),
        ])
        let wind = keyed.entry(titled: "바람의 기도")
        expect(wind?.key == SongKey("D") && wind?.keyFact?.source == .video,
               "a set list's song, in the key it gives: \(String(describing: wind?.keys))")
        expect(wind?.keys.map(\.source) == [.video, .studio], "작업실's key kept beside it")
        expect(keyed.entry(titled: "새벽의 노래")?.keyFact?.source == .team, "the team's key outranks the set list's")
        expect(keyed.entry(titled: "새벽의 노래")?.keys.contains { $0.key == SongKey("E") && $0.source == .video } == true,
               "and the set list's is kept")
        expect(keyed.entry(titled: "별빛 아래서")?.key == SongKey("A"), "a title's key before its description's")
        expect(keyed.entry(titled: "주일 예배 실황") == nil, "a set is not a song")
        expect(keyed.entry(titled: "아무도 모르는 곡") == nil, "a known key makes no song")
        let field2 = keyed.entry(titled: "고요한 들판")
        expect(field2?.key == SongKey("D") && field2?.keys.count == 2, "원키 D first, the chart's C beside it: \(String(describing: field2?.keys))")
        expect(keyed.search(SongQuery.parse("C"), now: now).contains { $0.id == field2?.id },
               "searching C finds the song whose chart is in C")
        expect(keyed.search(SongQuery.parse("D"), now: now).contains { $0.id == wind?.id },
               "searching D finds the set list's song")

        // MARK: What a set list names that is not a song

        for line in ["광고", "축도", "중보기도", "곽예시 목사", "Speaker. 김예시 목사", "소예시 인도", "MESSAGE",
                     "여호수아가 실패한 이유", "영광이란 무엇일까", "분위기 너무 좋아~~"] {
            expect(SongIndex.songParts(line, channel: nil).isEmpty, "「\(line)」 is not a song")
        }
        // MARK: A video about the ministry is not a song
        //
        // Each of these shapes stood in 최신 as a song on real feeds: a
        // sermon clip as 「항상」, a camp's page as 「자주 묻는 질문」.

        for title in ["🗣️\"낙심하지 마세요\" - 겨울 캠프 김예시 목사 설교中",
                      "2027 겨울 캠프 - 자주 묻는 질문",
                      "LINE UP | 2026 여름 컨퍼런스 | 2026.07.20-07.22",
                      "함께 걷는 까닭 | Conference Behind Story 🎬 | Part2",
                      "어느 팀 미주 예배인도자리트릿 Day02",
                      "Thank You & Creditㅣ여름캠프2026",
                      "📢 어느 팀 청소년 찬양 집회 - 새벽",
                      "🎹 어느 팀 연주곡 시리즈 Vol.3 - 소망 전곡",
                      "[SONG STORY] 새벽의 노래 | 어느 팀",
                      "예배를 다시 배우는 자리 | 온라인 워십 교육 플랫폼",
                      "하늘의 영광, 구별된 예배자 | 2025 예배 세미나",
                      "#새벽의노래 커버챌린지 함께해요!",
                      "2월 11일 발매되는 새 앨범의 첫 곡 ‘새벽의 노래’",
                      "살면서 낙심하지 않는 방법"] {
            expect(SongIndex.songParts(title, channel: "어느 팀").isEmpty,
                   "「\(title)」 is not a song: \(SongIndex.songParts(title, channel: "어느 팀"))")
        }
        for title in ["어느 가수와 함께 읽는 시편 (23편)", "새 노래 모음 1 | New Songs 1 | Full Album | 어느 팀",
                      "어느 팀 라방 11 \"잠시 다녀오겠습니다\"", "부산의 예배자들을 초청합니다"] {
            expect(SongIndex.songParts(title, channel: "어느 팀").isEmpty,
                   "「\(title)」 is not a song: \(SongIndex.songParts(title, channel: "어느 팀"))")
        }
        // A talk, a broadcast, a lesson, a call for members, a rehearsal,
        // a list of songs — read as songs on real feeds (2026-11-25).
        for title in ["[새벽] 어느 팀 Message | 새벽은 쌍방 - 김예시 목사",
                      "2026 어느예배학교 5기를 모집합니다! 08.07-08.08 어느교회",
                      "어느 팀 편파방송(보이는라디오)-세번째 이야기",
                      "어느 팀 해외사역 2023 가나 투어 사역보고",
                      "[여름캠프2025] RECAP VIDEO / 2025.7.31~8.2 어느대학교",
                      "새벽의 노래 | 숨겨진 악기와 음색 | Official Tutorial",
                      "노래이야기#1 - '새벽의 노래' 김예시 작곡가",
                      "김예시 이예시 음악회 첫 리허설 _ 피아노 스케치 하기#1",
                      "[어느 팀 | CCM PLAYLIST] 새벽에 기도하시는 분들을 위해",
                      "2025 #어느정기예배 #새벽과아침 #메시지 김예시목사"] {
            expect(SongIndex.songParts(title, channel: "어느 팀").isEmpty,
                   "「\(title)」 is not a song: \(SongIndex.songParts(title, channel: "어느 팀"))")
        }
        // — but a playlist that names its songs is a medley, and a song
        // with a word to it is a song.
        expect(SongIndex.songParts("[고난주간 Playlist] 새벽의 노래+아침의 노래+저녁의 노래", channel: "어느 팀")
                == ["새벽의 노래", "아침의 노래", "저녁의 노래"],
               "a playlist of named songs is a medley: \(SongIndex.songParts("[고난주간 Playlist] 새벽의 노래+아침의 노래+저녁의 노래", channel: "어느 팀"))")
        expect(SongIndex.songParts("[김예시의 노래 메시지] 새벽", channel: "김예시") == ["새벽"],
               "「노래 메시지」 is a song: \(SongIndex.songParts("[김예시의 노래 메시지] 새벽", channel: "김예시"))")
        // A series number inside brackets goes with its brackets.
        expect(SongIndex.songParts("[찬송과 새벽 #54] 새벽의 노래 Where Dawn Is 통일찬송가 495장", channel: "어느 공장") == ["새벽의 노래"],
               "a bracketed series is not part of the song: \(SongIndex.songParts("[찬송과 새벽 #54] 새벽의 노래 Where Dawn Is 통일찬송가 495장", channel: "어느 공장"))")
        // Marked as the song's own release, a title that ends as a
        // question is a song.
        expect(SongIndex.songParts("김예시 - 누가 새벽을 따라 깨우려는가 [Official Audio]", channel: "김예시 song") == ["누가 새벽을 따라 깨우려는가"],
               "an official audio is a song though it asks: \(SongIndex.songParts("김예시 - 누가 새벽을 따라 깨우려는가 [Official Audio]", channel: "김예시 song"))")
        expect(SongIndex.songParts("누가 새벽을 따라 깨우려는가", channel: "어느 팀").isEmpty, "a bare question is still a caption")

        // About what is coming: a title naming a year after the one it
        // went up in is the conference's invitation, not a song sung there.
        let midMonth: (Int, Int) -> Date = { year, month in
            Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: 15, hour: 12))!
        }
        let invitation = "다음 세대, 이 새벽을 위해 기도하다 | 2027 어느 Conference"
        expect(SongIndex.songParts(invitation, channel: "어느 팀", published: midMonth(2026, 11)).isEmpty,
               "a coming conference's invitation is not a song: \(SongIndex.songParts(invitation, channel: "어느 팀", published: midMonth(2026, 11)))")
        expect(SongIndex.songParts("새벽의 노래 | 2026 어느 Conference", channel: "어느 팀", published: midMonth(2026, 11)) == ["새벽의 노래"],
               "a song sung at this year's conference is a song")
        expect(SongIndex.songParts("새벽의 노래 | 2025 어느 Conference", channel: "어느 팀", published: midMonth(2026, 2)) == ["새벽의 노래"],
               "and one from last year's, uploaded since")
        expect(!SongIndex.songParts(invitation, channel: "어느 팀").isEmpty, "with no upload date there is nothing to compare")
        expect(SongIndex.feedPlace(entry: nil, hasIndex: false, isSet: false, title: invitation, channel: "어느 팀",
                                   published: midMonth(2026, 11)) == .left, "the invitation is left out of the songs before the index too")
        let coming = SongIndex.build(services: [], videos: [
            .init(videoId: "inv", title: invitation, channel: "어느 팀", published: midMonth(2026, 11)),
            .init(videoId: "sung", title: "새벽의 노래 | 2026 어느 Conference", channel: "어느 팀", published: midMonth(2026, 11)),
        ])
        expect(coming.entries.map(\.title) == ["새벽의 노래"], "the index takes the song and not the invitation: \(coming.entries.map(\.title))")

        // A title written in separate jamo (as some uploads are) reads as
        // the same title written whole.
        let jamo = "어느팀 9집 '새벽의 노래' (가사)".decomposedStringWithCanonicalMapping
        expect(SongIndex.songParts(jamo, channel: "어느팀 Official") == ["새벽의 노래"],
               "a decomposed title reads as its composed one: \(SongIndex.songParts(jamo, channel: "어느팀 Official"))")
        // A title YouTube cut at a hundred letters, inside a bracket: the
        // song before it is still the song.
        let cut = "고요한 들판에서 부르는 노래 (Feat. 어느 가수, 다른 가수) A Song Sung In The Quiet Field, Again (Feat...."
        expect(SongIndex.songParts(cut, channel: "어느 가수") == ["고요한 들판에서 부르는 노래"],
               "a title cut inside its last bracket reads as its song: \(SongIndex.songParts(cut, channel: "어느 가수"))")
        expect(SongIndex.withoutCutBracket("새벽의 노래 (Live) ...") == "새벽의 노래 (Live) ..."
               && SongIndex.withoutCutBracket("새벽의 노래 (Feat. 누구…") == "새벽의 노래"
               && SongIndex.withoutCutBracket("새벽의 노래 (Feat. 누구)") == "새벽의 노래 (Feat. 누구)",
               "only a bracket left open before the dots is dropped")
        // A track of a numbered volume: 「9-2 곡」.
        expect(SongIndex.songParts("9-2 새벽의 노래ㅣSome Instrumental Series Vol.9", channel: "어느 팀") == ["새벽의 노래"],
               "a volume's track number is not the song: \(SongIndex.songParts("9-2 새벽의 노래ㅣSome Instrumental Series Vol.9", channel: "어느 팀"))")

        // A title the catalog has is not judged by how it ends — but a
        // theme with a colon is no song for being listed as one.
        SongSearchSuggestions.isKnownSong = { ["거기너있었는가", "말씀:광야에서"].contains(SongSearchSuggestions.normalised($0)) }
        expect(SongIndex.songParts("Window Session '거기 너 있었는가'", channel: "어느 가수") == ["거기 너 있었는가"],
               "a known hymn that ends as a question is a song: \(SongIndex.songParts("Window Session '거기 너 있었는가'", channel: "어느 가수"))")
        expect(SongIndex.isSentence("말씀 : 광야에서", known: true), "a theme with a colon is not a song, known or not")
        // A list written with commas is its songs, where the catalog has
        // one of them; a caption with a comma in it is still a caption.
        SongSearchSuggestions.isKnownSong = { SongSearchSuggestions.normalised($0) == "함께걷는길" }
        expect(SongIndex.songParts("나는 들판에 선 자, 함께 걷는 길 | SKY CLIP", channel: "Sky Worship") == ["나는 들판에 선 자", "함께 걷는 길"],
               "a comma list with one known song is two songs: \(SongIndex.songParts("나는 들판에 선 자, 함께 걷는 길 | SKY CLIP", channel: "Sky Worship"))")
        expect(SongIndex.songParts("우리 마음의 단 하나의 외침, 함께 걷는 길 🙌", channel: "어느 뮤직").isEmpty,
               "a caption that ends on a known song is no list: \(SongIndex.songParts("우리 마음의 단 하나의 외침, 함께 걷는 길 🙌", channel: "어느 뮤직"))")
        let listed = SongIndex.build(services: [], videos: [
            .init(videoId: "medley", title: "나는 들판에 선 자, 함께 걷는 길 | SKY CLIP", channel: "Sky Worship",
                  published: day("2026-11-01"), isSong: true)
        ], isKnownSong: { $0 == "함께 걷는 길" })
        expect(listed.entries.map(\.title).sorted() == ["나는 들판에 선 자", "함께 걷는 길"]
                && listed.entries.allSatisfy { $0.videos == ["medley"] }
                && listed.sets.contains { $0.kind == .medley && $0.videoId == "medley" && $0.songs.count == 2 },
               "a comma medley is each of its songs, with the video on both and a set of the two: \(listed.entries.map { ($0.title, $0.videos) }), sets \(listed.sets.count)")
        // Two songs the catalog has apart are not one for beginning alike:
        // the longer title's videos stood under the shorter song, and the
        // catalog's own song of the longer name had none.
        let alike: [SongIndex.Video] = [
            .init(videoId: "short", title: "고요한 들판에서 | 어느 팀", channel: "어느 팀", published: day("2026-11-03"), isSong: true),
            .init(videoId: "long", title: "고요한 들판에서 부르는 노래 Song In The Field | 다른 팀", channel: "다른 팀",
                  published: day("2026-11-02"), isSong: true),
            .init(videoId: "long-medley", title: "고요한 들판에서 부르는 노래 + 바람의 기도 | 다른 팀", channel: "다른 팀",
                  published: day("2026-11-01"), isSong: true),
            .init(videoId: "short-english", title: "고요한 들판에서 In The Quiet Field | 셋째 팀", channel: "셋째 팀",
                  published: day("2026-10-30"), isSong: true),
        ]
        SongSearchSuggestions.isKnownSong = {
            ["고요한들판에서", "고요한들판에서부르는노래"].contains(SongSearchSuggestions.normalised($0))
        }
        let apart = SongIndex.build(services: [], videos: alike)
        expect(apart.entry(titled: "고요한 들판에서")?.videos == ["short", "short-english"],
               "the shorter song keeps its own videos, its English-titled one too: \(String(describing: apart.entry(titled: "고요한 들판에서")?.videos))")
        expect(apart.entries.first { $0.videos.contains("long") }.map { ($0.videos, SongIndex.identity($0.title).hasPrefix("고요한들판에서부르는노래")) }
                .map { $0.0 == ["long", "long-medley"] && $0.1 } == true,
               "the longer song the catalog has is its own, with its video and its medley: \(apart.entries.map { ($0.title, $0.videos) })")
        // The catalog knowing only the shorter one, the longer title is
        // that song with more written after it — one song, as before.
        SongSearchSuggestions.isKnownSong = { SongSearchSuggestions.normalised($0) == "고요한들판에서" }
        let joined = SongIndex.build(services: [], videos: alike)
        expect(joined.entry(titled: "고요한 들판에서")?.videos.contains("long") == true,
               "a longer title the catalog does not know joins the song it begins with: \(joined.entries.map { ($0.title, $0.videos) })")
        // The song is called by the title the catalog has, whichever
        // upload is newest: one that writes a church after the song gave
        // the song a name the catalog has none for.
        SongSearchSuggestions.isKnownSong = { SongSearchSuggestions.normalised($0) == "고요한들판에서" }
        for newestFirst in [true, false] {
            let named = SongIndex.build(services: [], videos: [
                .init(videoId: "church", title: "고요한 들판에서 새벽마을 | 넷째 팀", channel: "넷째 팀",
                      published: day(newestFirst ? "2026-11-09" : "2026-10-01"), isSong: true),
                .init(videoId: "plain", title: "고요한 들판에서 | 어느 팀", channel: "어느 팀", published: day("2026-11-03"), isSong: true),
            ])
            expect(named.entries.count == 1 && named.entries[0].title == "고요한 들판에서"
                   && Set(named.entries[0].videos) == ["church", "plain"],
                   "the catalog's title names the song, the longer one's video with it (longer one \(newestFirst ? "newer" : "older")): \(named.entries.map { ($0.title, $0.videos) })")
        }
        // Not the other way: a shorter title is not called by a longer
        // one the catalog has — that is another song's name.
        SongSearchSuggestions.isKnownSong = { SongSearchSuggestions.normalised($0) == "고요한들판에서부르는노래" }
        let shorter = SongIndex.build(services: [], videos: [
            .init(videoId: "short", title: "고요한 들판에서 | 어느 팀", channel: "어느 팀", published: day("2026-11-03"), isSong: true),
            .init(videoId: "long", title: "고요한 들판에서 부르는 노래 | 다른 팀", channel: "다른 팀", published: day("2026-11-02"), isSong: true),
        ])
        expect(shorter.entries.first { $0.videos.contains("short") }?.title == "고요한 들판에서",
               "a shorter title keeps its name beside a longer one the catalog has: \(shorter.entries.map { ($0.title, $0.videos) })")
        SongSearchSuggestions.isKnownSong = { SongSearchSuggestions.normalised($0) == "고요한들판에서" }
        // The team's own title stays theirs.
        let teams = SongIndex.build(services: [
            SongIndex.Service(date: day("2026-03-01"), songs: [.init(title: "고요한 들판에서 새벽마을")]),
        ], videos: [
            .init(videoId: "plain", title: "고요한 들판에서 | 어느 팀", channel: "어느 팀", published: day("2026-11-03"), isSong: true),
        ])
        expect(teams.entries.count == 1 && teams.entries[0].title == "고요한 들판에서 새벽마을",
               "a title the team sang it under is kept: \(teams.entries.map(\.title))")
        // And knowing neither, as before too.
        SongSearchSuggestions.isKnownSong = nil
        let neither = SongIndex.build(services: [], videos: alike)
        expect(neither.entries.first { $0.videos.contains("short") }?.videos.contains("long") == true,
               "titles the catalog knows nothing of join by how they begin: \(neither.entries.map { ($0.title, $0.videos) })")
        SongSearchSuggestions.isKnownSong = nil
        // A short title that two longer ones begin with joins the one that
        // was there first — the newer video's — and the same one on every
        // launch: it used to be whichever a dictionary gave first.
        let near = SongIndex.build(services: [], videos: [
            .init(videoId: "long-old", title: "green hill! Song of Dawn", channel: "어느 공장", published: day("2026-09-01")),
            .init(videoId: "long-new", title: "green hill green hill", channel: "어느 공장", published: day("2026-10-01")),
            .init(videoId: "short", title: "green hill", channel: "어느 공장", published: day("2026-08-01"))
        ])
        expect(near.entries.first { $0.videos.contains("short") }?.videos == ["long-new", "short"],
               "a title two songs begin with joins the first of them: \(near.entries.map { ($0.title, $0.videos) })")
        expect(SongIndex.songParts("Window Session '거기 너 있었는가'", channel: "어느 가수").isEmpty,
               "and unknown, a title that ends as a question is still a caption")
        expect(SongIndex.isServicePart("나가사와 타카후미 목사"), "a guest by a longer name is not a song")
        // An event's name beside a song, and words that only look alike.
        for (title, song) in [("새벽의 노래 | Morning Song | 2026 여름 Conference", "새벽의 노래"),
                              ("01 바람의 기도 | 새노래배우기ㅣ여름캠프2026", "바람의 기도"),
                              ("요단강의 노래", "요단강의 노래"),
                              ("목자 이야기 | The Story of a Shepherd | 어느 팀", "목자 이야기")] {
            let read = SongIndex.songParts(title, channel: "어느 팀")
            expect(read == [song], "「\(title)」 is 「\(song)」: \(read)")
        }

        // MARK: A clip stands for a known song that has no full upload

        let clipDay = { (n: Double) in Date(timeIntervalSince1970: 1_700_000_000 + n * 86_400) }
        let clipped = SongIndex.build(services: [], videos: [
            // A set names two songs; neither has an upload of its own.
            SongIndex.Video(videoId: "set", title: "금요 예배", channel: "어느 팀",
                            description: "00:00 새벽의 노래\n05:00 바람의 기도\n10:00 곽예시 목사", published: clipDay(1), isSong: false),
            SongIndex.Video(videoId: "clip-old", title: "새벽의 노래 / #shorts - 어느 팀", channel: "어느 팀",
                            published: clipDay(2), isSong: false, isClip: true),
            SongIndex.Video(videoId: "clip-new", title: "새벽의 노래 | 어느 팀", channel: "어느 팀",
                            published: clipDay(3), isSong: false, isClip: true),
            // A caption is no song anyone knows.
            SongIndex.Video(videoId: "caption", title: "잠시만요 할 말 있어요..!", channel: "어느 팀",
                            published: clipDay(4), isSong: false, isClip: true),
            // A song its own channel has whole: its clip adds nothing.
            SongIndex.Video(videoId: "full", title: "푸른 언덕 | 어느 팀", channel: "어느 팀", published: clipDay(5)),
            SongIndex.Video(videoId: "clip-of-full", title: "푸른 언덕 / #shorts - 어느 팀", channel: "어느 팀",
                            published: clipDay(6), isSong: false, isClip: true),
            // Another team's clip of that song is that team's version: no
            // whole video of theirs, and a medley is not the song alone.
            SongIndex.Video(videoId: "other-medley", title: "푸른 언덕 + 바람의 기도 | 다른 팀", channel: "다른 팀",
                            published: clipDay(5)),
            SongIndex.Video(videoId: "other-clip", title: "푸른 언덕 / #shorts - 다른 팀", channel: "다른 팀",
                            published: clipDay(6), isSong: false, isClip: true),
            // Known to the catalog alone.
            SongIndex.Video(videoId: "clip-catalog", title: "고요한 들판 | 어느 팀", channel: "어느 팀",
                            published: clipDay(7), isSong: false, isClip: true),
        ], isKnownSong: { $0 == "고요한 들판" })
        expect(clipped.entry(titled: "새벽의 노래")?.videos == ["clip-new"],
               "a set list's song with no upload of its own is heard in its newest clip, alone: \(String(describing: clipped.entry(titled: "새벽의 노래")?.videos))")
        expect(clipped.entry(titled: "바람의 기도")?.videos == ["other-medley"], "a song no clip is of takes none")
        expect(clipped.entry(titled: "잠시만요 할 말 있어요") == nil && !clipped.standIns.contains("caption"),
               "a clip's caption is not a song: nothing knows it")
        expect(clipped.entry(titled: "푸른 언덕")?.videos == ["full", "other-medley", "other-clip"],
               "a channel that has the song whole does not add its clip; another team's clip is its version: \(String(describing: clipped.entry(titled: "푸른 언덕")?.videos))")
        expect(clipped.entry(titled: "고요한 들판")?.videos == ["clip-catalog"], "a clip of a song the catalog knows stands for it")
        expect(clipped.standIns == ["clip-new", "other-clip", "clip-catalog"], "the clips that stand in: \(clipped.standIns.sorted())")
        let named = SongIndex.build(services: [], videos: [
            SongIndex.Video(videoId: "whole", title: "푸른 언덕 | 어느 팀", channel: "어느 팀", published: clipDay(1)),
            SongIndex.Video(videoId: "other-way", title: "푸른 언덕 / #shorts - 어느 팀", channel: "어느 팀",
                            published: clipDay(2), chosenTitle: "푸른 언덕", isSong: false, isClip: true)])
        expect(named.entry(titled: "푸른 언덕")?.videos == ["whole", "other-way"] && named.standIns == ["other-way"],
               "a clip someone named stands beside the whole video of the same team: another way of playing it")
        let unknownClip = SongIndex.build(services: [], videos: [
            SongIndex.Video(videoId: "c", title: "고요한 들판 | 어느 팀", channel: "어느 팀", isSong: false, isClip: true)])
        expect(unknownClip.entries.isEmpty, "with nothing to know the song by, a clip is no song")

        // MARK: A namesake on one channel (SongCatalog.isAnother)

        // Two songs of one title: on the channel said to hold the other,
        // the title is not this song's — a video, a medley's part, a clip.
        let namesakes: [SongIndex.Video] = [
            .init(videoId: "own", title: "먼 길 | 어느 팀", channel: "어느 팀", channelId: "UCown", published: clipDay(1)),
            .init(videoId: "theirs", title: "먼 길 - 다른 이", channel: "다른 이", channelId: "UCother", published: clipDay(2)),
            .init(videoId: "theirs-medley", title: "먼 길 + 푸른 언덕 | 다른 이", channel: "다른 이", channelId: "UCother", published: clipDay(3)),
            .init(videoId: "theirs-clip", title: "먼 길 #shorts", channel: "다른 이", channelId: "UCother",
                  published: clipDay(4), isSong: false, isClip: true),
            .init(videoId: "theirs-named", title: "먼 길 (다시 부름) - 다른 이", channel: "다른 이", channelId: "UCother",
                  published: clipDay(5), chosenTitle: "먼 길")
        ]
        let told = SongIndex.build(services: [], videos: namesakes, isKnownSong: { $0 == "먼 길" },
                                    isAnother: { $0 == "먼 길" && $1 == "UCother" })
        expect(told.entry(titled: "먼 길")?.videos == ["theirs-named", "own"],
               "a namesake's videos on its channel are not the song's — but one someone named is: \(told.entry(titled: "먼 길")?.videos ?? [])")
        expect(told.entry(titled: "푸른 언덕")?.videos == ["theirs-medley"] && !told.sets.contains { $0.videoId == "theirs-medley" },
               "the other song of its medley keeps the video; a medley with a namesake is no set of the two")
        expect(!told.standIns.contains("theirs-clip"), "a namesake's clip stands in for nothing")
        let unsaid = SongIndex.build(services: [], videos: namesakes, isKnownSong: { $0 == "먼 길" })
        expect(Set(unsaid.entry(titled: "먼 길")?.videos ?? []) == ["own", "theirs", "theirs-medley", "theirs-named"],
               "(with nothing said, a title is one song wherever it is: \(unsaid.entry(titled: "먼 길")?.videos ?? []))")

        // MARK: Where a video stands in the 최신 list

        expect(SongIndex.feedPlace(entry: "새벽의노래", hasIndex: true, isSet: false, title: "새벽의 노래", channel: nil)
                   == .song("새벽의노래"), "a video the index has a song for is that song")
        expect(SongIndex.feedPlace(entry: nil, hasIndex: true, isSet: false, title: "새벽의 노래", channel: nil) == .left,
               "with an index, a song-length video it has no song for is left out")
        expect(SongIndex.feedPlace(entry: nil, hasIndex: true, isSet: true, title: "금요 예배 실황", channel: nil) == .set,
               "a set is not a song the index should have had: it stands as itself")
        expect(SongIndex.feedPlace(entry: nil, hasIndex: false, isSet: false, title: "새벽의 노래 | Morning Song | 어느 팀",
                                   channel: "어느 팀") == .read("새벽의 노래"),
               "before there is an index, a song is read from its title")
        expect(SongIndex.feedPlace(entry: nil, hasIndex: false, isSet: false, title: "2027 겨울 캠프 - 자주 묻는 질문",
                                   channel: nil) == .left,
               "and a notice is left out from the first draw, not shown until the index comes")

        expect(SongIndex.songParts("새벽의 노래+바람의 기도", channel: nil) == ["새벽의 노래", "바람의 기도"],
               "a medley joined with no spaces is two songs: \(SongIndex.songParts("새벽의 노래+바람의 기도", channel: nil))")
        expect(SongIndex.songParts("새벽의 노래 & 바람의 기도", channel: nil) == ["새벽의 노래", "바람의 기도"],
               "two Korean titles joined with & are two songs")
        expect(SongIndex.songParts("푸른 언덕 +", channel: nil) == ["푸른 언덕"], "a trailing + adds nothing")
        for (line, song) in [("Ending. 새벽의 노래", "새벽의 노래"), ("축복. 바람의 기도", "바람의 기도"),
                             ("결단찬양 푸른 언덕", "푸른 언덕"), ("새벽의 노래 夜明けの歌", "새벽의 노래"),
                             ("\u{FE0F} 바람의 기도", "바람의 기도"), ("새벽의 노래 찬송가 편곡", "새벽의 노래")] {
            let read = SongIndex.songParts(line, channel: nil)
            expect(read == [song], "「\(line)」 is 「\(song)」: \(read)")
        }
        expect(SongIndex.songParts("축복", channel: nil) == ["축복"], "「축복」 alone is a song's title")
        let medleySet = SongIndex.build( services: [], videos: [SongIndex.Video(videoId: "m", title: "금요 예배",
                description: "00:00 광고\n02:00 새벽의 노래+바람의 기도 | Key: D\n09:00 곽예시 목사", isSong: false)])
        expect(medleySet.entries.map(\.title) == ["새벽의 노래", "바람의 기도"] && medleySet.entries.allSatisfy { $0.key == nil },
               "a set's medley is its two songs, with no key said of either: \(medleySet.entries.map(\.title))")

        // MARK: 찬송가, a kind people choose by (2026-11-19)

        let hymnQuery = SongQuery.parse("찬송가 288")
        expect(hymnQuery.hymnal && hymnQuery.hymnNumber == 288 && hymnQuery.words.isEmpty, "「찬송가 288」 is the hymn: \(hymnQuery.chips)")
        expect(SongQuery.parse("288장").hymnNumber == 288, "「288장」 is a hymn number")
        expect(SongQuery.parse("288").hymnNumber == nil, "a bare number alone is not")
        let hymns = SongIndex.build(services: [], videos: [
            SongIndex.Video(videoId: "h1", title: "[찬송가 288장] 예시 찬송 | 예시팀", channel: "예시팀"),
            SongIndex.Video(videoId: "h2", title: "새벽의 노래 | 예시팀", channel: "예시팀")])
        expect(hymns.entries.first { $0.hymn == 288 } != nil, "a title's hymn number is kept: \(hymns.entries.map { "\($0.title) \($0.hymn ?? 0)" })")
        expect(hymns.search(SongQuery.parse("찬송가")).map(\.hymn) == [288], "「찬송가」 finds hymns only")
        expect(hymns.search(SongQuery.parse("288장")).count == 1, "「288장」 finds that hymn")

        // MARK: Six ways on from a song (2026-11-19)

        let setA = SongIndex.Video(videoId: "sA", title: "주일 예배 실황", channel: "가팀",
                                   description: "00:00 새벽의 노래 | G\n05:00 바람의 기도 | A\n10:00 푸른 언덕 | A", published: day("2026-05-01"), isSong: false)
        let setB = SongIndex.Video(videoId: "sB", title: "금요 예배", channel: "나팀",
                                   description: "00:00 새벽의 노래\n04:00 바람의 기도", published: day("2025-05-01"), isSong: false)
        let medley = SongIndex.Video(videoId: "m1", title: "푸른 언덕 + 강가의 아침 | 다팀", channel: "다팀", published: day("2026-01-01"))
        let heard = SongIndex.build(services: [], videos: [setA, setB, medley])
        let dawnID = SongIndex.identity("새벽의 노래"), windID = SongIndex.identity("바람의 기도")
        let after = heard.steps(.after, from: dawnID)
        expect(after.map(\.entry.id) == [windID], "another team's set says what came next: \(after.map(\.entry.title))")
        expect(after.first?.why == "가팀 외 1팀 · 2번", "with who: \(after.first?.why ?? "-")")
        expect(heard.steps(.before, from: windID).map(\.entry.id) == [dawnID], "and what came before")
        expect(heard.steps(.after, from: SongIndex.identity("푸른 언덕")).map(\.entry.title) == ["강가의 아침"], "a medley's order counts too")
        expect(heard.steps(.together, from: dawnID).map(\.entry.title) == ["푸른 언덕"],
               "in one set but not side by side: \(heard.steps(.together, from: dawnID).map(\.entry.title))")
        let with = heard.steps(.sungWith, from: windID)
        expect(with.first { $0.entry.id == dawnID }?.why == "이 곡 앞 2번 · 가팀 외 1팀",
               "sung with it, the order a detail: \(with.map(\.why))")
        expect(Set(with.map(\.entry.id)).count == with.count, "each song once")
expect(SongIndex.sameSong("새벽의 노래", SongKey("Bb"), "새벽에 노래", SongKey("Bb")), "one letter apart, same key: one song")
expect(!SongIndex.sameSong("새벽의 노래", SongKey("Bb"), "새벽에 노래", SongKey("G")), "different keys: two songs")
expect(!SongIndex.sameSong("주의 길", nil, "주의 집", nil), "too short to judge by a letter")
expect(!SongIndex.sameSong("새벽의 노래", nil, "바람의 기도", nil), "different songs")
        let twice = SongIndex.build(services: [], videos: [setA, SongIndex.Video(videoId: "sA2", title: "주일 예배 실황 (편집본)", channel: "가팀",
                                   description: setA.description, published: day("2026-05-02"), isSong: false)])
        expect(twice.sets.count == 1, "one set posted twice is one set: \(twice.sets.count)")
        // 소리로: a key with no seam, or the same pace — not a key alone.
        let sound = built.steps(.sound, from: dawn!.id)
        expect(sound.allSatisfy { $0.why.contains("→") }, "the sound way says the keys: \(sound.map(\.why))")
        expect(built.steps(.confession, from: dawn!.id).allSatisfy { !$0.why.isEmpty }, "the same confession names it")

        // MARK: The 곡정보 tab (2026-11-19)

        let saved = SongInfoTab.notes(from: [
            SongInfoTab.header,
            SongInfoTab.row(SongNote(title: "새벽의 노래", key: "G", tempo: "빠름"), songID: "새벽의노래", catalogID: "c1", by: "가", at: "1"),
            [],
            SongInfoTab.row(SongNote(title: "바람의 기도", tags: ["감사"]), songID: "바람의기도", catalogID: nil, by: "나", at: "2"),
            SongInfoTab.row(SongNote(title: "새벽의 노래", key: "A", tempo: "빠름", tags: ["감사", "기쁨"]), songID: "새벽의노래", catalogID: "c1", by: "나", at: "3"),
        ])
        expect(saved.map(\.songID) == ["새벽의노래", "바람의기도"], "each song once, header and blanks left out: \(saved.map(\.songID))")
        expect(saved.first?.note == SongNote(title: "새벽의 노래", key: "A", tempo: "빠름", tags: ["감사", "기쁨"]),
               "the latest save of a song is what it is")
        expect(saved.first?.catalogID == "c1" && saved.last?.catalogID == nil, "the catalog's id kept where there is one")

        // MARK: 흐름 지도 (2026-11-20)

        let flow = SongFlowMap(built: built, perColumn: 10)
        func id(_ title: String) -> String { built.entry(titled: title)?.id ?? title }
        expect(built.teamSets.count == 3, "each service with two songs or more is a set: \(built.teamSets.count)")
        expect(flow.nodes[id("새벽의 노래")]?.place == .opening, "sung first both times: an opening song")
        expect(flow.nodes[id("강가의 아침")]?.place == .closing, "sung last both times: a closing song")
        expect(flow.nodes[id("고요한 들판")] == nil, "sung in one set only: not placed")
        expect(flow.edge(id("새벽의 노래"), id("푸른 언덕"))?.count == 2, "sung in that order twice")
        expect(flow.edge(id("푸른 언덕"), id("강가의 아침"))?.count == 2, "a medley's songs follow each other too")
        expect(flow.edge(id("푸른 언덕"), id("새벽의 노래")) == nil, "a join has a direction")
        expect(flow.edge(id("새벽의 노래"), id("푸른 언덕"))?.ease == 2, "A to A: no seam")
        expect(flow.way(from: id("새벽의 노래")) == [id("새벽의 노래"), id("푸른 언덕"), id("강가의 아침")],
               "the way on follows what came next: \(flow.way(from: id("새벽의 노래")))")
        expect(flow.way(from: id("강가의 아침")) == [id("강가의 아침")], "nothing followed the last song: the way stops")
        let fork = SongIndex.build(services: [
            SongIndex.Service(date: day("2026-01-04"), songs: [.init(title: "새벽의 노래"), .init(title: "푸른 언덕")]),
            SongIndex.Service(date: day("2026-01-11"), songs: [.init(title: "새벽의 노래"), .init(title: "푸른 언덕")]),
            SongIndex.Service(date: day("2026-01-18"), songs: [.init(title: "새벽의 노래"), .init(title: "바람의 기도")]),
            SongIndex.Service(date: day("2026-01-25"), songs: [.init(title: "별빛 아래서"), .init(title: "바람의 기도")]),
            SongIndex.Service(date: day("2026-02-01"), songs: [.init(title: "별빛 아래서"), .init(title: "푸른 언덕")]),
        ], videos: [])
        let forkMap = SongFlowMap(built: fork, perColumn: 10)
        func fid(_ title: String) -> String { fork.entry(titled: title)?.id ?? title }
        expect(forkMap.way(from: fid("새벽의 노래"), length: 2) == [fid("새벽의 노래"), fid("푸른 언덕")],
               "the most sung next comes first")
        expect(forkMap.way(from: fid("새벽의 노래"), length: 2, playable: { $0 != fid("푸른 언덕") })
               == [fid("새벽의 노래"), fid("바람의 기도")], "but a song that can be played comes before one that cannot")
        expect(flow.columns[.opening]?.first?.title == "새벽의 노래", "the opening column shows it")
        expect(SongFlowMap(built: .empty, perColumn: 10).isEmpty, "no sets, an empty map")

        // Themes lent between songs of the same verses (PassageThemes).
        func at(_ chapter: String, _ verses: String?) -> PassageThemes.Passage {
            .init(chapter: chapter, verses: verses, display: chapter + (verses.map { " " + $0 } ?? ""))
        }
        let psalm = "시편 23편", rev = "요한계시록 5장"
        let lent = PassageThemes.lend([
            .init(id: "a", passages: [at(psalm, "1")], facts: ["신뢰"], suggested: []),
            .init(id: "b", passages: [at(psalm, "1-2")], facts: [], suggested: ["승리"]),
            .init(id: "c", passages: [at(psalm, "1,2")], facts: [], suggested: ["승리"]),
            .init(id: "d", passages: [at(psalm, "1-3")], facts: [], suggested: []),
            .init(id: "e", passages: [at(rev, "12")], facts: ["영광"], suggested: []),
            .init(id: "f", passages: [at(rev, "9-12"), at(psalm, "2")], facts: [], suggested: ["사랑"]),
            .init(id: "g", passages: [at(psalm, "4")], facts: ["위로"], suggested: []),
            .init(id: "h", passages: [at(psalm, nil)], facts: ["경배"], suggested: []),
            .init(id: "i", passages: [at(psalm, nil)], facts: [], suggested: []),
        ])
        func themes(_ id: String) -> [String] { lent[id]?.map(\.theme) ?? [] }
        expect(themes("d") == ["신뢰", "승리"],
               "one song's confirmed theme lends; a reading lends only when two say it — a fact first: \(themes("d"))")
        expect(PassageThemes.verses("1-3,5") == [1, 2, 3, 5] && PassageThemes.verses("11,14") == [11, 14]
               && PassageThemes.verses("가") == [], "verses as printed")
        expect(!themes("a").contains("위로") && !themes("g").contains("신뢰"),
               "one chapter, other verses: nothing lent (23:1 and 23:4) — \(themes("a")) \(themes("g"))")
        expect(themes("d").count == 2 && lent["d"]?.first?.passage == "시편 23편 1-3", "said with the song's own passage")
        expect(themes("c") == ["신뢰"] && themes("b") == ["신뢰"], "never a theme the song has already: \(themes("c"))")
        expect(themes("a") == ["승리"], "a song with a theme takes others: \(themes("a"))")
        expect(lent["e"] == nil, "one song's reading lends nothing")
        expect(themes("f") == ["영광", "승리"] && lent["f"]?.last?.passage == "시편 23편 2",
               "through each of its passages, each said with its own; 23:2 does not meet 23:1's 신뢰: \(lent["f"] ?? [])")
        expect(themes("i") == ["경배"] && !themes("d").contains("경배") && !themes("h").contains("신뢰"),
               "a whole chapter meets only a whole chapter: \(themes("i"))")
        expect(PassageThemes.lend([.init(id: "x", passages: [at(psalm, "1")], facts: ["신뢰"], suggested: [])]).isEmpty,
               "verses no other song is made from lend nothing")
        // What a song with no theme of its own takes: only what two songs agree on.
        expect(lent["i"]?.first?.weight == 2 && PassageThemes.taken(lent["i"]).isEmpty && PassageThemes.taken(lent["d"]).isEmpty
               && PassageThemes.taken(nil).isEmpty,
               "one song's theme, or two readings, is lent but is not all a song is known by — \(lent["d"] ?? [])")
        let agreed = PassageThemes.lend([
            .init(id: "a", passages: [at(psalm, "1")], facts: ["신뢰"], suggested: []),
            .init(id: "b", passages: [at(psalm, "1-2")], facts: [], suggested: ["신뢰", "승리"]),
            .init(id: "c", passages: [at(psalm, "1-6")], facts: ["신뢰"], suggested: ["승리"]),
            .init(id: "d", passages: [at(psalm, "1-3")], facts: [], suggested: []),
        ])
        expect(PassageThemes.taken(agreed["d"]) == ["신뢰"],
               "two songs known to be of a theme: the song with none takes it, and not the one only read — \(agreed["d"] ?? [])")
        expect(SongThemes.theme(forTopic: "탄생")?.name == "성탄" && SongThemes.theme(forTopic: "인도와 보호")?.name == "신뢰",
               "a hymnal topic as a theme")
        expect(SongThemes.theme(forTopic: "Atonement")?.name == "십자가" && SongThemes.theme(forTopic: "Love of God")?.name == "사랑",
               "a publisher's theme as one")
        expect(SongThemes.theme(forTopic: "송영")?.name == "영광", "a topic a tag already means")
        expect(SongThemes.theme(forTopic: "경배와 찬양") == nil && SongThemes.theme(forTopic: "예배") == nil
               && SongThemes.theme(forTag: "예배")?.name == "경배",
               "a songbook's section is no theme — though a leader's 태그 「예배」 is 경배")
        let few = PassageThemes.themes(fromTopics: ["탄생", "성도의 생애", "강림"])
        expect(few.facts == ["성탄"] && few.read.isEmpty, "a hymn's few topics are facts, each theme once")
        let many = PassageThemes.themes(fromTopics: ["Glory", "Love", "Cross", "Joy", "Easter"])
        expect(many.facts.isEmpty && many.read.count == 5, "a song filed under many lends only where another agrees")
        expect(SongThemes.theme(forTopic: "성도의 생애") == nil && SongThemes.theme(forTopic: "Praise") == nil,
               "a topic that says little is no theme")
        // The themes added from the catalog's topics and a passage's own.
        expect(SongThemes.theme(forTopic: "Humility")?.name == "겸손"
               && SongThemes.theme(forTopic: "Incarnation")?.name == "성육신"
               && SongThemes.theme(forTopic: "전도와 선교")?.name == "선교"
               && SongThemes.theme(forTopic: "구원")?.name == "구원"
               && SongThemes.theme(forTopic: "Heaven")?.name == "천국"
               && SongThemes.theme(forTopic: "창조주")?.name == "창조"
               && SongThemes.theme(forTopic: "기도와 간구")?.name == "기도"
               && SongThemes.theme(forTopic: "성도의 교제")?.name == "교회",
               "the added themes take the topics that say them")
        expect(SongThemes.theme(forTag: "#겸손")?.name == "겸손" && SongThemes.theme(forTag: "열방")?.name == "선교",
               "a leader's tag for an added theme")
        expect(SongThemes.inTitle("낮아지신 주") == ["겸손"] && SongThemes.inTitle("말씀이 육신이 되어") == ["성육신"],
               "an added theme read from a title")
        expect(SongThemes.inTitle("구주 예수").isEmpty && SongThemes.inTitle("온 땅이여").isEmpty,
               "구주 and 온 땅 alone say no theme — too many songs have them")
        expect(SongThemes.inTitle("새빛교회 주일예배").isEmpty && SongThemes.inTitle("Elevation Church").isEmpty
               && SongThemes.inTitle("우리 한 몸 되어") == ["교회"],
               "a church's name is not the theme 교회; the body is")
        expect(Set(SongThemes.all.map(\.name)).count == SongThemes.all.count, "each theme once")
        // What only a title says (SongThemes.titleSays).
        expect(SongThemes.inTitle("예배합니다") == ["경배"] && SongThemes.inTitle("마음의 예배") == ["경배"]
               && SongThemes.inTitle("나는 예배자입니다") == ["경배"],
               "예배 in a song's title is 경배, in the forms a title has it")
        expect(SongThemes.inTitle("나는 믿네") == ["신뢰"] && SongThemes.inTitle("나는 주만 높이리") == ["영광"]
               && SongThemes.inTitle("두려워 말라") == ["위로"] && SongThemes.inTitle("좋으신 하나님") == ["은혜"]
               && SongThemes.inTitle("Great Is Your Faithfulness") == ["신뢰"],
               "a theme said in a form the lyric words miss")
        expect(SongThemes.inTitle("주여 임하소서") == ["경배", "기도"] && SongThemes.inTitle("오셔서 다스리소서") == ["기도"]
               && SongThemes.inTitle("은혜 주소서").first == "은혜",
               "a title asked of God is 기도 — last, so it leads only where nothing else is said: \(SongThemes.inTitle("주여 임하소서"))")
        expect(SongThemes.inTitle("주를 찬양").isEmpty && SongThemes.inTitle("난 노래해").isEmpty
               && SongThemes.inTitle("온전하기 위하여").isEmpty && SongThemes.inTitle("시선").isEmpty,
               "찬양 and 노래 say no theme — every song is one; 온전하기 is not 전하")
        expect(SongThemes.hits(in: "오늘 주일예배를 드립니다 예배합니다 주여 임하소서 나는 믿네")["경배"] == nil
               && SongThemes.hits(in: "나는 믿네 주소서").isEmpty,
               "what only a title says is not read from a description: \(SongThemes.hits(in: "주일예배를 드립니다 주소서"))")
        // A reading of the song (SongThemes.Reading) over what its words suggested.
        var readOf = SongIndex.Entry(id: "시선", title: "시선")
        readOf.confirmedThemes = ["경배"]
        readOf.hymnThemes = ["위로"]
        readOf.suggestedThemes = ["사랑", "승리"]
        readOf.take(reading: ["신뢰", "경배", "위로", "신뢰"], how: .lyrics)
        expect(readOf.readThemes == ["신뢰"] && readOf.readHow == .lyrics && readOf.suggestedThemes.isEmpty,
               "a reading takes the place of the words' guess, and does not say again what is stated — \(readOf.readThemes)")
        expect(readOf.themes == ["경배", "위로", "신뢰"] && readOf.statedThemes == ["경배", "위로"]
               && readOf.proposedThemes == ["신뢰"] && readOf.unconfirmedThemes == ["신뢰"],
               "a reading is no one's word: after the leader's and the hymnal's, and put to the leader to confirm")
        expect(SongThemes.Reading(rawValue: "lyrics") == .lyrics && SongThemes.Reading(rawValue: "unknown") == nil
               && SongThemes.Reading.known.mark != SongThemes.Reading.lyrics.mark,
               "how a reading came: from the lyrics or as the reader knows the song — nothing else is one")
        expect(SongThemes.theme(forTopic: "창조와 섭리")?.name == "창조" && SongThemes.theme(forTopic: "시련과 극복")?.name == "위로"
               && SongThemes.theme(forTopic: "봉헌")?.name == "헌신" && SongThemes.theme(forTopic: "성자") == nil,
               "the hymnal's topics that say a theme; 성자 says none")
        var withLent = SongIndex.build(notes: [], services: [
            SongIndex.Service(date: day("2026-03-01"), songs: [.init(title: "새벽의 노래")]),
        ], videos: [])
        withLent.entries[0].passageThemes = [.init(theme: "신뢰", passage: "시편 23:1")]
        expect(withLent.entries[0].themes.contains("신뢰") && withLent.entries[0].unconfirmedThemes == ["신뢰"]
               && !withLent.entries[0].confirmedThemes.contains("신뢰"), "a lent theme is a theme, never a confirmed one")
        expect(withLent.shelves(.theme).first { $0.title == "신뢰" }?.subtitle?.contains("말씀으로 1") == true,
               "the 주제 shelf says how many came by a passage")
        var hymn = SongIndex.build(notes: [], services: [
            SongIndex.Service(date: day("2026-03-01"), songs: [.init(title: "새벽의 노래")]),
        ], videos: [])
        hymn.entries[0].hymnThemes = ["위로"]
        expect(hymn.entries[0].themes == ["위로"] && hymn.entries[0].statedThemes == ["위로"]
               && hymn.entries[0].unconfirmedThemes.isEmpty && hymn.entries[0].confirmedThemes.isEmpty,
               "a hymn's own topic is a theme said, neither the leader's nor a suggestion")
        expect(hymn.shelves(.theme).first { $0.title == "위로" }?.subtitle?.contains("찬송가 1") == true,
               "the 주제 shelf says how many the hymnal gave")

        joinedByCatalog()

        if failures == 0 { print("all song index checks passed") } else { print("\(failures) failed"); exit(1) }
    }

    /// One catalog song under several titles is one song in the index
    /// (SongIndexJoin): a lens showed it once for each title, its videos
    /// split between the cards.
    static func joinedByCatalog() {
        func built(team: Bool) -> SongIndex.Built {
            SongIndex.build(services: team ? [
                SongIndex.Service(date: day("2026-03-01"), songs: [.init(title: "별빛 아래 서서", key: "G"), .init(title: "강가의 아침")]),
                SongIndex.Service(date: day("2026-03-08"), songs: [.init(title: "새벽 별 노래"), .init(title: "강가의 아침")]),
            ] : [], videos: [
                .init(videoId: "own-1", title: "새벽 별 노래 | 어느 팀", channel: "어느 팀", published: day("2026-11-05"), isSong: true),
                .init(videoId: "english", title: "Morning Star Song | 다른 팀", channel: "다른 팀", published: day("2026-11-04"), isSong: true),
                .init(videoId: "second", title: "별빛 아래 서서 | 셋째 팀", channel: "셋째 팀", published: day("2026-11-03"), isSong: true),
                .init(videoId: "medley", title: "별빛 아래 서서 + 강가의 아침 | 셋째 팀", channel: "셋째 팀", published: day("2026-11-02"), isSong: true),
                .init(videoId: "itself", title: "새벽 별 노래 + Morning Star Song | 어느 팀", channel: "어느 팀", published: day("2026-11-01"), isSong: true),
                .init(videoId: "other", title: "푸른 언덕 | 어느 팀", channel: "어느 팀", published: day("2026-10-30"), isSong: true),
            ])
        }
        // The catalog's one song for three of the titles; 「새벽 별 노래」
        // is its own title.
        let star: Set<String> = ["새벽별노래", "morningstarsong", "별빛아래서서"]
        func same(_ index: SongIndex.Built) -> [String?] { index.entries.map { star.contains($0.id) ? "c1" : nil } }
        @discardableResult
        func join(_ index: inout SongIndex.Built) -> [Int] {
            let those = same(index)
            let own = Set(index.entries.indices.filter { index.entries[$0].id == "새벽별노래" })
            return index.join(same: those, isOwnTitle: own.contains)
        }

        var plain = built(team: false)
        let before = plain.entries.map(\.id)
        expect(Set(before).isSuperset(of: star) && before.count == 5, "the fixture reads three titles of one song: \(before)")
        let stayed = join(&plain)
        expect(plain.entries.count == 3 && stayed.count == 3 && stayed == stayed.sorted(),
               "three titles of one catalog song are one entry: \(plain.entries.map(\.title))")
        let one = plain.entries.first { star.contains($0.id) }
        expect(one?.id == "새벽별노래", "with no team, the catalog's own title is the one kept: \(String(describing: one?.title))")
        expect(Set(one?.videos ?? []) == ["own-1", "english", "second", "medley", "itself"] && one?.videos.count == 5,
               "its videos are all of theirs, a medley's once: \(one?.videos ?? [])")
        expect(plain.sets.contains { $0.videoId == "medley" && $0.songs.map(\.id) == ["새벽별노래", "강가의아침"] },
               "a medley names the song by the id it now has: \(plain.sets.map { ($0.videoId, $0.songs.map(\.id)) })")
        expect(!plain.sets.contains { $0.videoId == "itself" }, "a medley of one song's two titles is no set")
        expect(plain.setsWith["새벽별노래"]?.count == 1 && plain.setsWith["별빛아래서서"] == nil,
               "the sets are found under the id kept")
        expect(plain.positions["새벽별노래"].map { plain.entries[$0].id } == "새벽별노래" && plain.positions["morningstarsong"] == nil
               && plain.positions.count == 3, "places are of the entries that stayed")
        expect(plain.entry("푸른언덕")?.videos == ["other"], "a song that is no part of it is untouched")

        // The same build joined again changes nothing, and two builds
        // join the same way — by rule, not by a dictionary's order.
        var again = plain
        join(&again)
        expect(again.entries == plain.entries, "joined twice, the same")
        var other = built(team: false)
        join(&other)
        expect(other.entries == plain.entries, "two builds join alike")

        // The team's own title is the one kept, with what the team sang
        // under either: the Sundays, who it was sung with, the key.
        var team = built(team: true)
        join(&team)
        let sung = team.entries.first { star.contains($0.id) }
        expect(sung?.id == "별빛아래서서" && sung?.sung.count == 2,
               "the team's title stays, sung on both Sundays: \(String(describing: sung?.title)) \(sung?.sung.count ?? 0)")
        expect(sung?.teamKey?.name == "G", "with the key the team sang it in")
        expect(team.together["별빛아래서서"]?["강가의아침"] == 2 && team.together["새벽별노래"] == nil
               && team.together["강가의아침"]?["별빛아래서서"] == 2,
               "who it was sung with is counted under the one id: \(team.together)")
        expect(team.teamSets.allSatisfy { $0 == ["별빛아래서서", "강가의아침"] }, "the team's services name it by the id kept: \(team.teamSets)")

        // Nothing to join, or a list that is not the entries': untouched.
        var untouched = built(team: false)
        let was = untouched.entries
        untouched.join(same: Array(repeating: nil, count: was.count), isOwnTitle: { _ in false })
        untouched.join(same: ["c1"], isOwnTitle: { _ in false })
        expect(untouched.entries == was, "nothing the same, nothing joined")
    }
}
