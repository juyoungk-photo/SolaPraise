//
//  check-sheet-music.swift
//  SolaPraise
//
//  Checks that each song's 악보 menu is shaped by the song.
//
//  WHY THIS EXISTS: the menu offered every store for every song — an
//  어노인팅 song was sent to the 마커스 store — and searched the raw upload
//  title. The menu is built from guesses about a title, which fail quietly.
//
//  Run:
//      swiftc -O -o /tmp/sheetmusiccheck \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Chords/SheetMusicSources.swift \
//          Tools/check-sheet-music.swift
//      /tmp/sheetmusiccheck
//

import Foundation

@main
struct CheckSheetMusic {
    static func main() {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            print("\(ok ? "ok  " : "FAIL") \(name)")
            if !ok { print("       \(detail())"); failures += 1 }
        }
        func decoded(_ url: URL?) -> String { url?.absoluteString.removingPercentEncoding ?? "" }

        let anointing = SheetMusicSources.plan(title: "날 찾으신 주의 은혜 | ANOINTING CLIP", channel: "ANOINTING")
        check("an 어노인팅 song gets the 어노인팅 store", anointing.publisher?.name == "어노인팅")
        check("…and never the 마커스 store",
              !decoded(anointing.url(for: anointing.publisher!.store)).contains("markers"))
        check("the search is the clean title plus the team",
              decoded(anointing.searchURL).contains("날 찾으신 주의 은혜 어노인팅 악보")
                && !decoded(anointing.searchURL).contains("CLIP"),
              "got \(decoded(anointing.searchURL))")

        let markers = SheetMusicSources.plan(
            title: "임재 Come Holy Spirit - 마커스워십 Live Clip | A Key", channel: "MARKERS WORSHIP")
        check("a 마커스 song gets the 마커스 store", markers.publisher?.name == "마커스")
        check("its song is 임재", markers.song == "임재", "got \(markers.song)")

        let hymn = SheetMusicSources.plan(title: "찬송가 543장 어려운 일 당할 때 | 새벽기도 때 듣는 피아노 찬송가",
                                          channel: "ALL THAT HYMNㅣ올댓힘")
        check("a hymn search carries its number",
              decoded(hymn.searchURL).contains("어려운 일 당할 때 새찬송가 543장 악보"),
              "got \(decoded(hymn.searchURL))")
        check("a hymn channel is no store", hymn.publisher == nil)

        let other = SheetMusicSources.plan(title: "주 오실 그날 | 2026 Born Zeal", channel: "아이자야씩스티원 Isaiah6tyOne")
        check("a team without a known store gets searches only", other.publisher == nil)
        check("…which still name the song", other.song == "주 오실 그날", "got \(other.song)")

        // The English catalogues search the English title when there is one.
        check("English title beside the Korean",
              SheetMusicSources.englishTitle(in: "주님 뜻대로 살기로 했네 No Turning Back | 더라이트 워십 Live") == "No Turning Back",
              "got \(SheetMusicSources.englishTitle(in: "주님 뜻대로 살기로 했네 No Turning Back | 더라이트 워십 Live") ?? "nil")")
        check("English title after a slash",
              SheetMusicSources.englishTitle(in: "주님께 영광 높이 드리세 / GLORY TO THE LORD MOST HIGH - 피아워십") == "GLORY TO THE LORD MOST HIGH")
        check("「Live Clip」 is not a title",
              SheetMusicSources.englishTitle(in: "날 찾으신 주의 은혜 | ANOINTING CLIP") == nil)
        // One list of stores: a shop in two sections of the menu was how the
        // menu grew, and a team's own store is added above it, never in it.
        let domains = SheetMusicSources.stores.compactMap(\.domain)
        check("no store is listed twice", Set(domains).count == SheetMusicSources.stores.count, "\(domains)")
        check("the Korean shops are stores", ["악보통", "마피아니스트", "악보바다"].allSatisfy { name in
            SheetMusicSources.stores.contains { $0.name == name }
        })
        check("a team's own store is not in the list too",
              SheetMusicSources.publishers.allSatisfy { !domains.contains($0.store.domain ?? "") })
        let songSelect = SheetMusicSources.stores.first { $0.name.hasPrefix("SongSelect") }!
        let select = SheetMusicSources.plan(title: "주님 뜻대로 살기로 했네 No Turning Back | 더라이트 워십 Live", channel: nil)
        check("SongSelect is searched with the English title",
              decoded(select.url(for: songSelect)) == "https://songselect.ccli.com/search/results?search=No Turning Back",
              "got \(decoded(select.url(for: songSelect)))")
        check("…and with the Korean one when there is none",
              decoded(anointing.url(for: songSelect)).hasSuffix("search=날 찾으신 주의 은혜"))

        // The 악보 검색 query: the song and what tells it apart, nothing more.
        // Real upload titles that came out as the whole title, as the team
        // alone, or as the wrong hymn.
        let queries: [(String, String?, String)] = [
            ("찬송가 543장 | '어려운 일 당할 때' 피아노 찬송가 연주", "피아노 찬송가", "어려운 일 당할 때 새찬송가 543장 악보"),
            ("찬송과 묵상 #35 우리 주 하나님 (통일찬송가 342장)", nil, "우리 주 하나님 통일찬송가 342장 악보"),
            ("[주사평] 은혜 아니면 | 주님의 사랑 평화의 노래", "주사평", "은혜 아니면 주사평 악보"),
            ("오직 예수로 가슴 뛰는 삶 🧡 마커스목요예배 | 26.10.01 [KOR SUB]", "MARKERS WORSHIP",
             "오직 예수로 가슴 뛰는 삶 마커스 악보"),
            ("피아워십 정규앨범 2022 - 믿음의 기도 (Official) | Prayers Of Faith (Official)", "F.I.A WORSHIP",
             "믿음의 기도 F.I.A 악보"),
            ("주 오실 그날 | 2026 Born Zeal", "아이자야씩스티원 Isaiah6tyOne", "주 오실 그날 아이자야씩스티원 악보"),
            ("날 찾으신 주의 은혜 | ANOINTING CLIP", "ANOINTING", "날 찾으신 주의 은혜 어노인팅 악보"),
            ("주님 뜻대로 살기로 했네", nil, "주님 뜻대로 살기로 했네 악보"),
        ]
        for (title, channel, expected) in queries {
            let plan = SheetMusicSources.plan(title: title, channel: channel)
            let query = plan.searchURL.flatMap {
                URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
            } ?? ""
            check("악보 검색 for 「\(title)」", query == expected, "got 「\(query)」")
        }
        let imageSearch = SheetMusicSources.plan(title: "주님 뜻대로 살기로 했네", channel: nil).imageSearchURL?.absoluteString ?? ""
        check("the image search asks Google Images for large images",
              imageSearch.contains("tbm=isch") && imageSearch.contains("tbs=isz:l"), "got \(imageSearch)")
        check("an English title is not cut at its 「I」",
              SheetMusicSources.englishTitle(in: "나의 길이 되시네 He Is the Path I Walk") == "He Is the Path I Walk",
              "got \(SheetMusicSources.englishTitle(in: "나의 길이 되시네 He Is the Path I Walk") ?? "nil")")

        print(failures == 0 ? "\nall sheet music checks passed" : "\n\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
