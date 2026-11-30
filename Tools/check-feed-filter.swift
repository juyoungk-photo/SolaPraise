//
//  check-feed-filter.swift
//  SolaPraise
//
//  Checks FeedFilter: what a feed's 「next」 and a 찬양 search show.
//
//  WHY THIS EXISTS: a filter fails silently. Too wide, and a sermon or a
//  team's only upload of a song simply never appears; nothing reports what
//  was left out.
//
//  Run:
//      swiftc -O -o /tmp/feedfilter \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Player/FeedFilter.swift Tools/check-feed-filter.swift
//      /tmp/feedfilter
//

import Foundation

@main
struct CheckFeedFilter {
    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok { print("       \(detail())"); failures += 1 }
    }

    typealias Item = FeedFilter.Item

    static func main() {
        let song = Item(id: "full", title: "새 노래 (팀버전) / NEW SONG", seconds: 300, channel: "어느 팀")
        let short = Item(id: "short", title: "새 노래 / NEW SONG / #shorts - 어느 팀", seconds: 58, channel: "어느 팀")
        let other = Item(id: "other", title: "다른 곡", seconds: 280, channel: "어느 팀")
        let notice = Item(id: "notice", title: "수련회 신청 안내", seconds: 90, channel: "어느 팀")
        let lone = Item(id: "lone", title: "혼자인 노래 #shorts", seconds: 45, channel: "어느 팀")

        let ids = { (items: [Item]) in items.map(\.id) }

        check("a notice is left out", !ids(FeedFilter.arrange([other, notice], skippingNotices: true,
                                                                preferringOriginals: true)).contains("notice"))
        check("a trailer is left out, in English too",
              FeedFilter.isNotice("수련회 예고편") && FeedFilter.isNotice("Conference TEASER"))
        check("a sermon is not a notice", !FeedFilter.isNotice("주일예배 설교"))
        check("a Short with its original in the list is not shown twice",
              ids(FeedFilter.arrange([short, other, song], skippingNotices: true, preferringOriginals: true))
                == ["other", "full"])
        check("a Short whose original is elsewhere is shown as the original",
              ids(FeedFilter.arrange([short, other], pool: [song], skippingNotices: true, preferringOriginals: true))
                == ["full", "other"])
        check("a Short with no original is kept, never dropped",
              ids(FeedFilter.arrange([lone, other], skippingNotices: true, preferringOriginals: true))
                == ["lone", "other"])
        check("another channel's upload is not taken for the original",
              FeedFilter.original(of: short, among: [Item(id: "x", title: song.title, seconds: 300, channel: "다른 팀")]) == nil)
        check("the video picked by hand plays as it is",
              ids(FeedFilter.arrange([short, other], pool: [song], keeping: "short",
                                     skippingNotices: true, preferringOriginals: true)) == ["short", "other"])
        check("both switched off: everything as it came",
              ids(FeedFilter.arrange([short, notice, other], pool: [song],
                                     skippingNotices: false, preferringOriginals: false)) == ["short", "notice", "other"])
        check("a 「#shorts」 title of unknown length is a Short",
              FeedFilter.isShort(Item(id: "a", title: "곡 #Shorts", seconds: nil, channel: nil)))
        check("a song over a minute is not",
              !FeedFilter.isShort(Item(id: "b", title: "곡", seconds: 75, channel: nil)))
        // A Short of the full minute comes from YouTube as 1:01.
        check("61 seconds is a Short", FeedFilter.isShort(Item(id: "c", title: "곡", seconds: 61, channel: nil)))
        check("62 seconds is not", !FeedFilter.isShort(Item(id: "d", title: "곡", seconds: 62, channel: nil)))

        // A song's length for the 찬양 tab.
        check("a clip of the full minute is not a song", !FeedFilter.isSongLength(seconds: 61, title: "곡"))
        check("a short hymn of 62 seconds is", FeedFilter.isSongLength(seconds: 62, title: "찬송가 1장 곡 (가사포함)"))
        check("a clip that says #shorts is not, at any length",
              !FeedFilter.isSongLength(seconds: 95, title: "곡 #Shorts #찬송가"))
        check("a title that is nothing but hashtags is a clip, at any length",
              !FeedFilter.isSongLength(seconds: 78, title: "#새벽의노래 #morningsong")
                  && FeedFilter.isShort(Item(id: "e", title: "#새벽의노래", seconds: 90, channel: nil)))
        check("a hashtag after a song's title does not make it a clip",
              FeedFilter.isSongLength(seconds: 300, title: "새벽의 노래 #어느팀 #찬양")
                  && FeedFilter.isSongLength(seconds: 300, title: "#1 새벽의 노래"))
        check("a Short with a title to read may stand for its song",
              FeedFilter.isSongClip(seconds: 45, title: "곡") && FeedFilter.isSongClip(seconds: 95, title: "곡 / #shorts"))
        check("a title of hashtags alone may not, nor a song, nor a set",
              !FeedFilter.isSongClip(seconds: 78, title: "#새벽의노래 #morningsong")
                  && !FeedFilter.isSongClip(seconds: 300, title: "곡") && !FeedFilter.isSongClip(seconds: 3000, title: "금요 예배"))
        check("twenty minutes is a song, a second more is a set",
              FeedFilter.isSongLength(seconds: 1200, title: "곡") && !FeedFilter.isSongLength(seconds: 1201, title: "곡"))
        check("a video whose length is not known yet counts as a song", FeedFilter.isSongLength(seconds: nil, title: "곡"))

        // A song's backing track is a video of the song, picked after a
        // sung one (2026-11-29: a flow that played 「06. 곡(MR)」).
        check("MR, inst, 반주 and an instrument's 연주 are backing tracks",
              ["06. 새벽의 노래(MR) | 가나 캠프 2021", "[가나 캠프 2020★MR] 10. 새벽의 노래", "03 새벽의 노래 (MR+CHORD)",
               "새벽의 노래 (inst.) - 가나워십", "새벽의 노래 Instrumental", "새벽의 노래-반주음악",
               "가나워십 - 새벽의 노래 (Drums / 홍길동 연주)"].allSatisfy(FeedFilter.isBackingTrack))
        check("a sung video is not one — nor a name with those letters in it",
              !["06 새벽의 노래 (Official Video) | 가나 캠프 2021", "새벽의 노래 - Mrs. Morning", "Instead of Me 새벽의 노래",
                "새벽의 노래 | 가나워십 Live"].contains(where: FeedFilter.isBackingTrack))
        let picked = FeedFilter.sungFirst(["mr-new", "sung-old", "inst", "sung-older"]) { id in id.hasPrefix("sung") ? "곡" : "곡 (MR)" }
        check("the sung videos first, each kind in its own order — \(picked)", picked == ["sung-old", "sung-older", "mr-new", "inst"])
        check("only backing tracks, or none: as they came",
              FeedFilter.sungFirst(["a", "b"]) { _ in "곡 (MR)" } == ["a", "b"] && FeedFilter.sungFirst(["a", "b"]) { _ in nil } == ["a", "b"])

        print(failures == 0 ? "\nall feed filter checks passed" : "\n\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
