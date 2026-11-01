//
//  check-conti-summary.swift
//  SolaPraise
//
//  Checks 순서 요약's paragraph — the 콘티 as the team passes it around.
//
//  WHY THIS EXISTS: the paragraph goes to the whole team's chat and is
//  played from. A 헌금 찬양 numbered among the songs, a key dropped, or a
//  rehearsal hour guessed is believed. Titles and names here are made up.
//
//  Run:
//      swiftc -O -o /tmp/contisummary \
//          Sources/Team/OfferingNote.swift Sources/Team/ContiCaption.swift \
//          Sources/Team/RosterMessage.swift Sources/Team/ContiSummary.swift \
//          Tools/check-conti-summary.swift
//      /tmp/contisummary
//

import Foundation

@main
struct CheckContiSummary {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ got: T, _ want: T, _ message: String) {
            if got != want { failures += 1; print("FAIL: \(message):\n\(got)\n--- wanted ---\n\(want)") }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 13, minute: 30))!
        let sameDay = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25))!
        let saturday = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24))!

        // The user's own example, in its shape.
        let songs: [ContiSummary.Song] = [
            .init(title: "첫째 곡", key: "G", role: .plain),
            .init(title: "헌금 곡", key: "D", role: .offering(prayer: "가람")),
            .init(title: "둘째 곡", key: "G", role: .plain),
            .init(title: "셋째 곡", key: " G ", role: .plain),
            .init(title: "헌신 곡", key: "A", role: .dedication),
        ]
        expect(ContiSummary.text(day: day, service: "주일 2부예배", songs: songs,
                                 rehearsal: .init(date: sameDay, time: DateComponents(hour: 11, minute: 0),
                                                  leads: [("시편", "나래")]),
                                 calendar: calendar), """
        10/25 주일2부 예배

        1. 첫째 곡 G
        2. 둘째 곡 G
        3. 셋째 곡 G

        헌금찬양: 헌금 곡 D
        헌신찬양: 헌신 곡 A
        팀연습: 11시 (시편인도: 나래)
        —
        """, "the example")

        // No key, no roles, no rehearsal: the songs and the closing mark.
        expect(ContiSummary.text(day: day, service: "금요 Worship",
                                 songs: [.init(title: "곡", key: nil, role: .plain)], calendar: calendar), """
        10/25 금요 Worship

        1. 곡
        —
        """, "bare")

        // The playlist last, after the closing mark, its link on a line of its own.
        let link = URL(string: "https://www.youtube.com/playlist?list=PLexample")!
        expect(ContiSummary.text(day: day, service: "금요 Worship",
                                 songs: [.init(title: "곡", key: nil, role: .plain)],
                                 playlist: .init(title: "팀 콘티", url: link), calendar: calendar), """
        10/25 금요 Worship

        1. 곡
        —

        팀 콘티
        https://www.youtube.com/playlist?list=PLexample
        """, "playlist")
        expect(ContiSummary.text(day: day, service: "금요 Worship",
                                 songs: [.init(title: "곡", key: nil, role: .plain)],
                                 playlist: .init(title: nil, url: link), calendar: calendar)
                .hasSuffix("—\n\n찬양 재생목록\nhttps://www.youtube.com/playlist?list=PLexample"),
               true, "untitled playlist")

        // The church sheet's 헌신찬양 when no song is marked; ignored when one is.
        let fromChurch = ContiSummary.text(day: day, service: "주일예배",
                                           songs: [.init(title: "곡", key: "C", role: .plain)],
                                           dedication: " 교회 곡 ", calendar: calendar)
        expect(fromChurch.contains("헌신찬양: 교회 곡\n"), true, "church 헌신찬양 used")
        expect(fromChurch.hasPrefix("10/25 주일 예배"), true, "주일예배 heading")
        let marked = ContiSummary.text(day: day, service: "주일예배", songs: songs, dedication: "교회 곡",
                                       calendar: calendar)
        expect(marked.contains("교회 곡"), false, "marked 헌신 wins over the church sheet")

        // Rehearsal: another day carries the day; no time is not guessed;
        // nothing to say says nothing.
        expect(ContiSummary.rehearsalLine(.init(date: saturday, time: DateComponents(hour: 9, minute: 30), leads: []),
                                          serviceDay: day, calendar: calendar),
               "팀연습: 10/24(토) 9시 30분", "other day")
        expect(ContiSummary.rehearsalLine(.init(date: sameDay, time: nil, leads: [("말씀 인도", "다솜"), ("기도", " ")]),
                                          serviceDay: day, calendar: calendar),
               "팀연습: (말씀 인도: 다솜)", "no time")
        expect(ContiSummary.rehearsalLine(.init(date: sameDay, time: nil, leads: []), serviceDay: day, calendar: calendar),
               nil, "nothing")
        expect(ContiSummary.clock(hour: 13, minute: 30), "1시 30분", "afternoon")
        expect(ContiSummary.clock(hour: 12, minute: 0), "12시", "noon")

        // Devotion parts, not instruments.
        expect(["시편", "QT", "기도", "Keys", "인도", "드럼"].map(ContiSummary.isDevotion),
               [true, true, true, false, false, false], "devotion parts")
        expect(ContiSummary.leadLabel("기도"), "기도", "기도 as written")

        if failures == 0 { print("PASS: conti summary") } else { print("\(failures) failure(s)"); exit(1) }
    }
}
