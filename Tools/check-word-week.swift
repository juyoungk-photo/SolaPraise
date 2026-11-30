//
//  check-word-week.swift
//  SolaPraise
//
//  Checks what the 말씀 tab is laid out by (WordWeek): which video is the
//  Sunday's preaching and which its whole service; what a sermon and a
//  reading are called without their mark, day and passage; the passages
//  a title names, two of one book included; the readings by day — and
//  the reader's own: a week's 묵상 notes in their order
//  (MeditationNotes), which verse is said again and how one is hidden
//  (MemoryVerses). Titles here are made up, in the shapes the channels
//  use.
//
//  WHY THIS EXISTS: all of it fails quietly. A weekday service taken for
//  the Sunday's is a step with the wrong sermon under 「주일 말씀」; a
//  title misread is a headline with a date in it; a note filed under the
//  wrong week is a week that looks unwritten.
//
//  Run:
//      swiftc -O -o /tmp/wordweek \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Bible/ScriptureReference.swift \
//          Sources/Feed/EpisodeDate.swift Sources/Feed/DailySeries.swift \
//          Sources/Word/WordWeek.swift Sources/Word/MeditationNotes.swift \
//          Sources/Word/MemoryVerses.swift \
//          Tools/check-word-week.swift
//      /tmp/wordweek
//

import Foundation

/// What ScriptureReference needs of the Bible's models, as
/// check-scripture-reference.swift stands it in.
enum Psalms { static let chapterCount = 150 }

struct Video: Equatable {
    let id: String
    let title: String
    var length: Int? = nil
    var waiting = false
    /// When it went up.
    var up: Date? = nil
    /// One of the church's streams.
    var stream = false
}

@main
enum CheckWordWeek {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition {
            failures += 1
            print("FAIL: \(what)")
        }
    }
    static func same<T: Equatable>(_ got: T, _ want: T, _ what: String) {
        expect(got == want, "\(what): got \(got), want \(want)")
    }

    static let calendar = Calendar.current
    static func day(_ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    static let church: [Video] = [
        Video(id: "sat", title: "[토요예배] 11.28.2026 우리의 감사의 제목은 어디에서 나옵니까? (이사야 41:1–20) @Pastor David", length: 4944),
        Video(id: "cut22", title: "11/22/2026 빈손에서 풍성함으로 (룻 3:7-11, 4:13-22) 교회-박요셉 목사", length: 2096),
        Video(id: "two22", title: "[2부예배] 11.22.2026 빈손에서 풍성함으로 (룻 3:7-11, 4:13-22) @박요셉 목사", length: 6082),
        Video(id: "one22", title: "[1부예배] 11.22.2026 빈손에서 풍성함으로 (룻 3:7-11,4:13-22) @박요셉 목사", length: 7000),
        Video(id: "fri", title: "[모닝워십] 금, 11.20.2026 어떻게 감사를 표현할까? (시편 21:1–13) @박요셉 목사", length: 3776),
        Video(id: "km", title: "11/15 2nd KM", length: 4326),
        Video(id: "cut15", title: "11/15/2026 고난의 갈림길에서 (룻 1:16-18, 2:10-12) 교회-박요셉 목사", length: 2632),
        Video(id: "two08", title: "[주일2부] 11/8/2026, \"삼손의 사랑과 사명\" (사사기 16장), 박요셉 목사", length: 5154),
    ]

    static func sunday(_ videos: [Video], now: Date, marks: [String] = []) -> WordWeek.Sunday<Video>? {
        WordWeek.latestSunday(among: videos, title: \.title, duration: \.length, isWaiting: \.waiting,
                              published: \.up, isStream: \.stream,
                              sermonMarks: marks, now: now, calendar: calendar)
    }

    static func main() {
        // MARK: The week
        same(WordWeek.sunday(of: day(11, 25, hour: 9), calendar: calendar), day(11, 22), "a Wednesday's week begins the Sunday before")
        same(WordWeek.sunday(of: day(11, 29, hour: 23), calendar: calendar), day(11, 29), "a Sunday is its own week's first day")
        same(WordWeek.days(from: day(11, 29), calendar: calendar).last, day(12, 5), "a week ends on its Saturday, across the month")
        same(WordWeek.weekdayName(day(11, 29), calendar: calendar), "주일", "Sunday is 주일")
        same(WordWeek.weekdayName(day(12, 1), calendar: calendar), "화", "a Tuesday is 화")

        // MARK: The Sunday
        let wednesday = day(11, 25, hour: 8)
        if let found = sunday(church, now: wednesday) {
            same(found.day, day(11, 22), "the latest Sunday with a video")
            same(found.sermon?.id, "cut22", "the preaching is the cut, not a service")
            same(found.service?.id, "two22", "of two services, the second — though the first is longer")
            same(found.headline, "빈손에서 풍성함으로", "the sermon's name alone")
            same(found.passages.map(\.display), ["룻기 3:7-11", "룻기 4:13-22"], "both passages of one book")
            same(found.preacher, "박요셉 목사", "who gave it, after the church's name")
        } else {
            expect(false, "a Sunday is found among the church's videos")
        }
        // A Saturday service and a weekday morning are never the Sunday's.
        expect(sunday(church.filter { ["sat", "fri", "km"].contains($0.id) }, now: wednesday) == nil,
               "no Sunday among a Saturday service, a weekday morning and an undated stream")
        // On the Sunday itself, before its own is up: last week's still.
        same(sunday(church, now: day(11, 29, hour: 7))?.day, day(11, 22), "on a Sunday morning, last Sunday's")
        // Its service up, the cut not yet: the Sunday is that day's, with no sermon.
        let today = church + [Video(id: "two29", title: "[2부예배] 11.29.2026 새 노래로 (이사야 42:10-17) @박요셉 목사", length: 6000)]
        if let found = sunday(today, now: day(11, 29, hour: 15)) {
            same(found.day, day(11, 29), "the day's own service is the latest Sunday")
            expect(found.sermon == nil, "no preaching cut yet")
            same(found.service?.id, "two29", "the service of the day")
            same(found.headline, "새 노래로", "named from the service's title")
        } else {
            expect(false, "a Sunday with only its service is found")
        }
        // A stream only scheduled is not a video of that day, and a Sunday still to come is not the latest.
        let scheduled = church + [Video(id: "next", title: "[2부예배] 11.29.2026 새 노래로 (이사야 42:10-17)", waiting: true),
                                  Video(id: "ahead", title: "[2부예배] 12.6.2026 예고 (이사야 43:1-7)")]
        same(sunday(scheduled, now: wednesday)?.day, day(11, 22), "neither a scheduled stream nor a Sunday ahead")
        // A church that marks its sermons: the mark says which, whatever stands in front.
        let marked = [Video(id: "m", title: "[주일설교] 11.22.2026 은혜 위에 은혜 (요 1:14-18) 목사 김", length: 2000),
                      Video(id: "s", title: "[2부예배] 11.22.2026 은혜 위에 은혜 (요 1:14-18)", length: 6000)]
        same(sunday(marked, now: wednesday, marks: ["[주일설교]"])?.sermon?.id, "m", "the reader's own playlist's mark says which is the sermon")
        same(sunday(marked, now: wednesday)?.sermon?.id, nil, "without the mark, both are services")
        // An older title form, in quotation marks, with the chapter alone.
        if let found = sunday(church.filter { $0.id == "two08" }, now: wednesday) {
            same(found.headline, "삼손의 사랑과 사명", "a name in quotation marks")
            same(found.passages.map(\.display), ["사사기 16장"], "a whole chapter")
            same(found.preacher, "박요셉 목사", "who gave it, after a comma")
        } else {
            expect(false, "the 11/8 service is a Sunday's")
        }

        // MARK: The Sunday, on the day
        // The stream goes up named for its sermon alone: no day, no mark.
        let live = Video(id: "live29", title: "나는 진정한 Christian 인가?\n(마 7:13-14, 21-23)\n@박준성 목사", up: day(11, 29, hour: 12))
        if let found = sunday(church + [live], now: day(11, 29, hour: 15), marks: ["교회-"]) {
            same(found.day, day(11, 29), "a title with no day is the Sunday's by the clock")
            expect(found.sermon == nil, "the preaching is not cut out yet — and it is not last week's")
            same(found.service?.id, "live29", "what went up at the hour is the service")
            same(found.headline, "나는 진정한 Christian 인가?", "named over three lines")
            same(found.passages.map(\.display), ["마 7:13-14", "마태복음 7:21-23"], "two passages of one chapter")
            same(found.preacher, "박준성 목사", "who gave it")
        } else {
            expect(false, "the day's service is found by the clock")
        }
        // That night the cut is up, and a second upload of the service.
        let cut = Video(id: "cut29", title: "11/29/2026 \"나는 진정한 Christian 인가?\" (마 7:13-14, 21-23) 교회-박준성 목사",
                        length: 2400, up: day(11, 29, hour: 20))
        let again = Video(id: "again29", title: live.title, up: day(11, 29, hour: 23))
        for marks in [["교회-"], []] {
            let found = sunday(church + [again, cut, live], now: day(11, 29, hour: 23), marks: marks)
            same(found?.sermon?.id, "cut29", "the cut is the sermon, with the church's mark or without (\(marks))")
            same(found?.service?.id, "live29", "the service is what went up at its hour, not the midnight upload")
        }
        // Of two services that morning with nothing to tell them by, the later.
        let first = Video(id: "first29", title: live.title, up: day(11, 29, hour: 10), stream: true)
        same(sunday([first, live], now: day(11, 29, hour: 15))?.service?.id, "live29", "of the morning's services, the last")
        // What is no service is not made one by going up on a Sunday.
        expect(sunday([Video(id: "news", title: "교회 소식", up: day(11, 29, hour: 14))], now: day(11, 29, hour: 15)) == nil,
               "a Sunday upload that names no passage and is no stream")
        same(sunday([Video(id: "km", title: "2nd KM", up: day(11, 29, hour: 12), stream: true)], now: day(11, 29, hour: 15))?.service?.id,
             "km", "a stream of the church's on a Sunday is the service, whatever it is called")
        expect(sunday([Video(id: "wed", title: "수요 말씀 (요 3:16)", up: day(11, 25, hour: 19))], now: day(11, 29, hour: 15)) == nil,
               "a weekday's is not")
        expect(sunday([Video(id: "soon", title: live.title, up: day(11, 29, hour: 12))], now: day(11, 29, hour: 9)) == nil,
               "nor one the clock has not come to")
        // A false start is no service: the real one is.
        let starts = [Video(id: "false15", title: "[2부예배] 11.15.2026 고난의 갈림길에서 (룻 1:16-18, 2:10-12) @박요셉 목사", length: 172),
                      Video(id: "one15", title: "[1부예배] 11.15.2026 고난의 갈림길에서 (룻 1:16-18,2:10-12) @박요셉 목사", length: 5720)]
        same(sunday(starts, now: day(11, 16, hour: 9))?.service?.id, "one15", "three minutes called 2부 are not the service")

        // MARK: Titles
        same(WordWeek.headline(of: "「2026년 12월 1일 | 매일성경」 너는 내 것이라 [이사야 43:1-13]"), "너는 내 것이라", "a reading's name")
        same(WordWeek.headline(of: "[모닝워십] 화, 11.17.2026 성도의 기도노트 (고후 12:14–21) @해설: 박요셉 목사| 묵상: 박상미 자매"),
             "성도의 기도노트", "a morning service's name, past its weekday and day")
        same(WordWeek.headline(of: "[모닝워십] 금, 11/13/26, \"그리스도께 속한 자\" (고후 10:1-18), 박진경 전도사"), "그리스도께 속한 자", "quoted, after a two-digit year")
        same(WordWeek.headline(of: "[토요예배] 11.21.2026 No Longer Abandoned 이제 우리는 버림받지 않습니다(시 22) @에드윈 오 전도사"),
             "No Longer Abandoned 이제 우리는 버림받지 않습니다", "two languages, the bracket close against it")
        same(WordWeek.headline(of: "[2부예배]"), nil, "nothing but a mark is no name")
        same(WordWeek.preacher(in: "[모닝워십] 목, 11.19.2026 우리가 바라볼 곳 (시 20:1-9) @해설: 박요셉 목사 | 묵상: Yu Wang 형제"),
             "박요셉 목사", "the one who expounds, not the one who shares")
        same(WordWeek.preacher(in: "[토요예배] 11.28.2026 감사 (이사야 41:1–20) @Pastor David"), "Pastor David", "a name in English")
        same(WordWeek.preacher(in: "「2026년 12월 1일 | 매일성경」 너는 내 것이라 [이사야 43:1-13]"), nil, "nobody named")
        same(WordWeek.leadingMark(of: "[2부예배] 11.22.2026 …"), "2부예배", "a leading mark")
        same(WordWeek.leadingMark(of: "11/22/2026 빈손에서 [풍성함]으로"), nil, "a bracket further in is no mark")
        same(WordWeek.passages(in: "주일 (요 3:16)").map(\.display), ["요 3:16"], "one passage is one")
        same(WordWeek.passages(in: "제목만 있는 영상").count, 0, "no passage is none")
        same(WordWeek.passages(in: "말씀 (고후 5:1-10, 5:1-10)").count, 1, "the same passage twice is once")

        // MARK: The days
        let qt = [
            Video(id: "q29", title: "「2026년 11월 29일 | 매일성경」 무능하고 허망한 우상들 [이사야 41:21-29]"),
            Video(id: "q30", title: "「2026년 11월 30일 | 매일성경」 내가 붙드는 나의 종 [이사야 42:1-25]"),
            Video(id: "q01", title: "「2026년 12월 1일 | 매일성경」 너는 내 것이라 [이사야 43:1-13]"),
            Video(id: "talk", title: "나눔수다방 EP41 \"뜻밖의 위로\" 26년11월30일(월) 이사야 42:1-25"),
            Video(id: "intro", title: "[묵상인터뷰]Ep.43_황리사님"),
            Video(id: "q25", title: "「2026년 11월 25일 | 매일성경」 주님을 기다립니다 [시편 25:1-22]"),
        ]
        let readings = WordWeek.readings(among: qt, title: \.title, now: day(11, 29, hour: 8))
        same(readings[day(11, 30)]?.video.id, "q30", "of two that claim a day, the regular series")
        same(readings[day(11, 30)]?.headline, "내가 붙드는 나의 종", "the reading's name")
        same(readings[day(12, 1)]?.passage.display, "이사야 43:1-13", "a day ahead, published early")
        expect(readings[day(12, 2)] == nil, "a day not yet up has no reading")
        same(readings.count, 4, "an interview without a passage is no day's reading")
        let week = WordWeek.days(from: day(11, 29), calendar: calendar).compactMap { readings[$0]?.passage }
        same(WordWeek.span(of: week), "이사야 41:21 – 43:13", "a week in one book, from its first verse to its last")
        let mixed = [readings[day(11, 25)], readings[day(11, 29)], readings[day(11, 30)]].compactMap { $0?.passage }
        same(WordWeek.span(of: mixed), "시편 25 · 이사야 41–42", "a week that changes books")
        same(WordWeek.span(of: []), nil, "no readings, no span")

        // MARK: 묵상
        func note(_ kind: MeditationNote.Kind, _ on: Date, _ text: String) -> MeditationNote {
            MeditationNote(kind: kind, day: MeditationNotes.dayKey(on, calendar: calendar), passage: nil, heading: nil,
                           text: text, editedAt: on)
        }
        same(MeditationNotes.dayKey(day(12, 1), calendar: calendar), "2026-12-01", "a day's key")
        same(MeditationNotes.day(ofKey: "2026-12-01", calendar: calendar), day(12, 1), "and back")
        expect(MeditationNotes.day(ofKey: "soon", calendar: calendar) == nil, "what is no key is no day")
        let written = [note(.daily, day(12, 1), "화"), note(.sunday, day(11, 29), "설교"), note(.daily, day(11, 29), "주일 QT"),
                       note(.daily, day(11, 30), "월"), note(.daily, day(11, 28), "지난 토"), note(.sunday, day(11, 22), "지난 설교")]
        let notes = Dictionary(uniqueKeysWithValues: written.map { ($0.id, $0) })
        same(notes.count, written.count, "a Sunday keeps its sermon's note and its reading's apart")
        same(MeditationNotes.week(from: day(11, 29), in: notes, calendar: calendar).map(\.text),
             ["설교", "주일 QT", "월", "화"], "a week in the order it was lived: the sermon first")
        let weeks = MeditationNotes.weeks(of: notes, calendar: calendar)
        same(weeks.map(\.sunday), [day(11, 29), day(11, 22)], "every week, the latest first")
        same(weeks.last?.notes.map(\.text), ["지난 설교", "지난 토"], "last week's notes are last week's")
        same(MeditationNotes.run(endingAt: day(12, 1, hour: 9), in: notes, calendar: calendar), 4, "four days in a row, to today")
        same(MeditationNotes.run(endingAt: day(12, 2, hour: 9), in: notes, calendar: calendar), 4, "today not yet written does not break it")
        same(MeditationNotes.run(endingAt: day(12, 3, hour: 9), in: notes, calendar: calendar), 0, "a day missed does")

        // MARK: 암송
        let line = "하나님이 세상을 이처럼 사랑하사, 독생자를 주셨으니"
        same(MemoryVerses.mask(line, stage: .read), line, "read is as written")
        same(MemoryVerses.mask(line, stage: .initials), "하○○○ 세○○ 이○○ 사○○○, 독○○○ 주○○○", "the first letter of each word, the comma kept")
        same(MemoryVerses.mask(line, stage: .hidden), "○○○○ ○○○ ○○○ ○○○○, ○○○○ ○○○○", "nothing but where the words are")
        let half = MemoryVerses.mask(line, stage: .half)
        let other = MemoryVerses.mask(line, stage: .half, turn: 1)
        same(half, "하나님이 ○○○ 이처럼 ○○○○, 독생자를 ○○○○", "every other word")
        same(other, "○○○○ 세상을 ○○○ 사랑하사, ○○○○ 주셨으니", "and the other half at the next turn")
        for masked in [half, other, MemoryVerses.mask(line, stage: .hidden)] {
            same(masked.count, line.count, "a hidden line is as long as the line")
        }
        func verse(_ id: Int, added: Date, learnt: Date? = nil, said: Date? = nil) -> MemoryVerse {
            MemoryVerse(code: "PSA", chapter: id, verses: "1", addedAt: added, memorizedAt: learnt, recalledAt: said)
        }
        let now = day(12, 1, hour: 9)
        let kept = [verse(1, added: day(11, 20), learnt: day(11, 24), said: day(11, 30)),
                    verse(2, added: day(11, 21), learnt: day(11, 25)),
                    verse(3, added: day(11, 26)),
                    verse(4, added: day(11, 22))]
        same(MemoryVerses.learning(kept)?.chapter, 4, "the earliest added that is not yet learnt")
        same(MemoryVerses.toRecall(kept, now: now, calendar: calendar)?.chapter, 2, "the learnt verse longest unsaid")
        let saidToday = [verse(1, added: day(11, 20), learnt: day(11, 24), said: day(12, 1, hour: 7)),
                         verse(2, added: day(11, 21), learnt: day(12, 1, hour: 8))]
        expect(MemoryVerses.toRecall(saidToday, now: now, calendar: calendar) == nil, "nothing twice a day, nor on the day it was learnt")
        expect(MemoryVerses.learning(saidToday) == nil, "nothing being learnt when all are learnt")

        if failures == 0 {
            print("all word week checks passed")
        } else {
            print("\(failures) word week check(s) failed")
            exit(1)
        }
    }
}
