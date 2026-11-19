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
//          Sources/Team/TeamSheet.swift Sources/Team/SheetTidy.swift \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Team/SongLibrary.swift Sources/Team/SongListText.swift \
//          Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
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

        expect(SongThemes.inTitle("감사해요 나의 주님") == ["감사"], "감사 in a title")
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

        let library = SongLibrary.parse([
            SongLibrary.header,
            ["새벽의 노래", "G", "빠름", "입례, #감사, 찬송가", "예시팀", "", "", "", ""],
            ["고요한 들판", "D", "느림", "결단", "", "", "", "", ""],
            ["푸른 언덕", "A", "보통", "", "", "", "", "", ""]
        ])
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
        let built = SongIndex.build(library: library, services: services, videos: videos)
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
        expect(dawn?.tempo == .fast, "빠르기 from the 곡 목록")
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
        let (anchors, placed) = built.map()
        expect(!anchors.isEmpty && placed.allSatisfy { abs($0.x) <= 1.1 && abs($0.y) <= 1.1 }, "the map stays in its square")
        expect(placed.contains { $0.entry.id == dawn!.id }, "a song with a theme is on the map")
        let joy = anchors.first { $0.name == "기쁨" }, hand = anchors.first { $0.name == "헌신" }
        expect((joy?.y ?? 0) > (hand?.y ?? 0), "lively above, quiet below")
        // Every theme at once: none on another's place.
        let all = SongIndex.build(library: [], services: [], videos: SongThemes.all.enumerated().map { i, theme in
            SongIndex.Video(videoId: "t\(i)", title: "\(theme.words[0]) 노래 \(i)")
        }).map().anchors
        expect(all.count == SongThemes.all.count, "every theme has a place: \(all.count)")
        var clash = false
        for a in all { for b in all where a.name < b.name && hypot(a.x - b.x, a.y - b.y) < 0.2 { clash = true; print("  \(a.name) on \(b.name)") } }
        expect(!clash, "no two themes on one place")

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

        if failures == 0 { print("all song index checks passed") } else { print("\(failures) failed"); exit(1) }
    }
}
