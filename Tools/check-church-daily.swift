//
//  check-church-daily.swift
//  SolaPraise
//
//  Checks which video the 매일성경 step offers as the reader's own
//  church's service for the day (ChurchDaily): the episode that carries a
//  series mark, the day, and the book 매일성경 reads that day — on air or
//  recorded; a stream on air now of that series; 「아직 올라오지
//  않았습니다」 only on a weekday the series meets; and never a Sunday
//  sermon, another day's episode, or a channel that reads another book.
//  Titles here are made up, in the shapes the channels use.
//
//  WHY THIS EXISTS: all of it fails quietly. A sermon under 「매일성경」
//  that is not on the passage looks like the day's; a rule too strict is
//  a step with no church in it, which looks like a morning with no
//  service.
//
//  Run:
//      swiftc -O -o /tmp/churchdaily \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Bible/ScriptureReference.swift \
//          Sources/Feed/EpisodeDate.swift Sources/Feed/DailySeries.swift \
//          Sources/Home/ChurchDaily.swift \
//          Tools/check-church-daily.swift
//      /tmp/churchdaily
//

import Foundation

/// What ScriptureReference needs of the Bible's models, as
/// check-scripture-reference.swift stands it in.
enum Psalms { static let chapterCount = 150 }

struct Video {
    let id: String
    let title: String
    var channel = "church"
    var live = false
    var waiting = false
}

@main
enum CheckChurchDaily {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition {
            failures += 1
            print("FAIL: \(what)")
        }
    }

    static let calendar = Calendar.current
    static func day(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    /// What `find` answered, as a line to compare.
    static func answer(_ day: Date, today: Date, _ videos: [Video], readings: [Date: String]) -> String {
        let now = calendar.date(byAdding: .hour, value: 8, to: today)!
        switch ChurchDaily.find(day: day, isToday: day == today, readings: readings, among: videos,
                                title: \.title, channel: { $0.channel }, isLive: \.live, isWaiting: \.waiting, now: now) {
        case .episode(let video, let series, let live): return "\(video.id) \(series)\(live ? " live" : "")"
        case .awaited(let series): return "awaited \(series)"
        case .none: return "none"
        }
    }

    static func main() {
        // 2026-10-05 is a Monday. 매일성경 reads Judges that week, Ruth on
        // the Saturday.
        let readings: [Date: String] = [
            day(9, 24): "JDG", day(9, 25): "JDG",
            day(10, 1): "JDG", day(10, 2): "JDG", day(10, 3): "JDG", day(10, 4): "JDG",
            day(10, 5): "JDG", day(10, 6): "JDG", day(10, 7): "JDG", day(10, 8): "JDG",
            day(10, 9): "JDG", day(10, 10): "RUT", day(10, 11): "RUT"
        ]
        let week = [
            Video(id: "thu0", title: "[모닝워십] 목, 9.24.2026 에훗의 왼손 (사사기 3:12-30) @목사"),
            Video(id: "sat0", title: "[토요예배] 9.26.2026 한 사람 (룻기 1:1-5) @목사"),
            Video(id: "thu", title: "[모닝워십] 목, 10.1.2026 드보라의 노래 (사사기 5:1-12) @목사"),
            Video(id: "fri", title: "[모닝워십] 금, 10.2.2026 기드온을 부르심 (사사기 6:11-24) @목사"),
            Video(id: "sun", title: "[2부예배] 10.4.2026 \"믿음의 길\" (로마서 4:1-8) @목사"),
            Video(id: "mon", title: "[모닝워십] 월, 10.5.2026 기드온의 삼백 (사사기 7:1-8) @목사"),
            Video(id: "tue", title: "[모닝워십] 화, 10.6.2026 욕심쟁이 세상 (사사기 9:46–57) @목사"),
            Video(id: "wed", title: "[모닝워십] 수, 10.7.2026 입다의 서원 (사사기 11:29-40) @목사"),
            Video(id: "cut", title: "10/04/2026 \"믿음의 길\" 교회-목사 (로마서 4:1-8)"),
            Video(id: "talk", title: "[수요예배] 10.7.2026 감사의 제사 (시편 50:7-15)"),
            Video(id: "other", title: "[새벽예배] 10.7.2026 서로 사랑하라 (요한일서 4:7-12)", channel: "elsewhere")
        ]

        expect(answer(day(10, 6), today: day(10, 8), week, readings: readings) == "tue 모닝워십",
               "the day's episode, by its series: \(answer(day(10, 6), today: day(10, 8), week, readings: readings))")
        expect(answer(day(10, 7), today: day(10, 8), week, readings: readings) == "wed 모닝워십",
               "of three videos dated the day, the one on the day's book: "
                   + answer(day(10, 7), today: day(10, 8), week, readings: readings))

        // Today's is not up: said so on a weekday the series meets —
        // never yesterday's in its place.
        let thursday = day(10, 8)
        expect(answer(thursday, today: thursday, week, readings: readings) == "awaited 모닝워십",
               "today's not up yet is awaited: \(answer(thursday, today: thursday, week, readings: readings))")
        let monday = day(10, 5)
        expect(answer(monday, today: monday, week, readings: readings) == "mon 모닝워십",
               "…and found once it is: \(answer(monday, today: monday, week, readings: readings))")

        // Known to meet on that weekday, not guessed — and seen there
        // twice: one title mistyped 「10/11」 for the 1st must not have
        // every Sunday await a weekday service.
        let thin = week.filter { !["thu", "thu0"].contains($0.id) }
        expect(answer(thursday, today: thursday, thin, readings: readings) == "none",
               "a weekday the series was never seen on is not awaited: "
                   + answer(thursday, today: thursday, thin, readings: readings))
        let typo = Video(id: "typo", title: "[모닝워십] 목, 10/11/2026, \"룻의 선택\" (룻기 1:1-14). 목사")
        expect(answer(day(10, 18), today: day(10, 18), week + [typo], readings: readings.merging([day(10, 18): "RUT"]) { a, _ in a }) == "none",
               "one mistyped date does not make a Sunday series: "
                   + answer(day(10, 18), today: day(10, 18), week + [typo], readings: readings.merging([day(10, 18): "RUT"]) { a, _ in a }))

        // Scheduled for today, not begun: awaited by its own word. For a
        // day ahead it is nothing to play yet.
        let friday = day(10, 9)
        let scheduled = Video(id: "next", title: "[모닝워십-Audio Only] 금, 10/9/2026, \"삼손의 끝\" (삿 16:23-31). 목사",
                              waiting: true)
        expect(answer(friday, today: friday, thin + [scheduled], readings: readings) == "awaited 모닝워십",
               "a stream scheduled for today is awaited, its mark without 「-Audio Only」: "
                   + answer(friday, today: friday, thin + [scheduled], readings: readings))
        expect(answer(friday, today: thursday, week + [scheduled], readings: readings) == "none",
               "…and is not an episode of a day ahead: \(answer(friday, today: thursday, week + [scheduled], readings: readings))")

        // A day stepped to, not today: nothing is awaited of it.
        expect(answer(day(10, 9), today: thursday, week, readings: readings) == "none",
               "a day ahead has no episode and none is awaited: "
                   + answer(day(10, 9), today: thursday, week, readings: readings))

        // A Saturday: the series has never met on one. And a Sunday, whose
        // own service reads another book.
        let saturday = day(10, 10)
        expect(answer(saturday, today: saturday, week, readings: readings) == "none",
               "no weekday service is awaited on a Saturday: \(answer(saturday, today: saturday, week, readings: readings))")
        let sunday = [Video(id: "sun2", title: "[2부예배] 10.11.2026 \"은혜의 길\" (로마서 5:1-8) @목사")]
        expect(answer(day(10, 11), today: day(10, 11), week + sunday, readings: readings) == "none",
               "a Sunday service on another book is not the day's 매일성경: "
                   + answer(day(10, 11), today: day(10, 11), week + sunday, readings: readings))

        // On air: the stream is the service — titled as it will be, or
        // not titled with the passage yet.
        let onAir = Video(id: "live", title: "[모닝워십] 목, 10.8.2026 삼손의 기도 (사사기 16:23-31) @목사", live: true)
        expect(answer(thursday, today: thursday, week + [onAir], readings: readings) == "live 모닝워십 live",
               "a stream on air today is the service: \(answer(thursday, today: thursday, week + [onAir], readings: readings))")
        let bare = Video(id: "bare", title: "[모닝워십] 목요일 아침", live: true)
        expect(answer(thursday, today: thursday, week + [bare], readings: readings) == "bare 모닝워십 live",
               "…and one of that series with no passage in its title yet: "
                   + answer(thursday, today: thursday, week + [bare], readings: readings))
        let sermonLive = Video(id: "svc", title: "[2부예배] 주일 예배", live: true)
        expect(answer(thursday, today: thursday, week + [sermonLive], readings: readings) == "awaited 모닝워십",
               "a stream of another series is not it: \(answer(thursday, today: thursday, week + [sermonLive], readings: readings))")
        let elsewhere = Video(id: "else", title: "[모닝워십] 목요일", channel: "elsewhere", live: true)
        expect(answer(thursday, today: thursday, week + [elsewhere], readings: readings) == "awaited 모닝워십",
               "…nor another channel's of the same name: \(answer(thursday, today: thursday, week + [elsewhere], readings: readings))")

        // A church that does not follow the reading, or no reading in
        // hand: no church in the step.
        let own = [Video(id: "a", title: "[새벽예배] 10.7.2026 서로 사랑하라 (요한일서 4:7-12)"),
                   Video(id: "b", title: "[새벽예배] 10.8.2026 사랑 안에 (요한일서 4:13-21)")]
        expect(answer(thursday, today: thursday, own, readings: readings) == "none",
               "a series on its own book is never offered: \(answer(thursday, today: thursday, own, readings: readings))")
        expect(answer(day(10, 6), today: thursday, week, readings: [:]) == "none", "nothing without the day's reading")

        if failures == 0 {
            print("ok — the church's day: the episode on the day's book, a stream on air, awaited only when it meets")
        }
        exit(failures == 0 ? 0 : 1)
    }
}
