//
//  WordWeek.swift
//  SolaPraise
//
//  The week the 말씀 tab is laid out by: the Sunday's preaching, and the
//  seven days' readings that follow it — read from the titles of the
//  reader's own 말씀 channels.
//
//  WHY A WEEK: the tab was each channel's four newest videos, one block
//  under another — 「여러 개의 모음집처럼 화면이 복잡하고 잘 안 들어와」
//  (user, 2026-11-29). What matters is that Sunday's word goes on being
//  meditated and each day's QT follows it. So the screen is that: the
//  Sunday, then the days, in their order.
//
//  WHICH VIDEO IS THE SUNDAY'S is read from the titles, as ChurchDaily
//  reads the morning service's — a church says the day in each:
//
//      11/22/2026 빈손에서 풍성함으로 (룻 3:7-11, 4:13-22) 교회-목사   ← the preaching, cut out
//      [2부예배] 11.22.2026 빈손에서 풍성함으로 (룻 3:7-11, …) @목사    ← the whole service
//      [주일2부] 11/8/2026, "삼손의 사랑과 사명" (사사기 16장), 목사
//
//  A day that is a Sunday, on a channel that is neither the 매일성경
//  channel nor the psalm readings'. The preaching is the one without a
//  series mark in front, or with the mark the reader's own 「주일 말씀」
//  playlist is filtered by; the whole service is the one with a mark.
//
//  ON THE DAY ITSELF the titles say less. The stream goes up at the hour
//  of the service named for its sermon alone —
//
//      나는 진정한 Christian 인가? (마 7:13-14, 21-23) @목사
//
//  — no day, no mark; the media team types 「[2부예배] 11.29.2026」 into
//  it later, and cuts the preaching out that night or early in the week
//  (seen 2026-11-29: stream 12:23, cut 20:02, a second upload of the
//  service 23:34; the week before, the cut at 21:52). So a title with no
//  day in it is the Sunday's by the clock: it went up on a Sunday, and
//  names a passage or is one of the church's streams. That is the whole
//  service; until the cut is up the Sunday has no sermon of its own, and
//  the screen says so instead of showing last week's (user, 2026-11-29:
//  「일요일 밤인데도 지난주 말씀이 뜨네」).
//
//  Foundation only: checked in Tools/check-word-week.swift.
//

import Foundation

enum WordWeek {

    // MARK: - The week

    /// The Sunday the week of `day` begins with — `day` itself on a Sunday.
    static func sunday(of day: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        let back = calendar.component(.weekday, from: start) - 1
        return calendar.date(byAdding: .day, value: -back, to: start) ?? start
    }

    /// The seven days from a Sunday: 주일, 월 … 토.
    static func days(from sunday: Date, calendar: Calendar = .current) -> [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: sunday) }
    }

    static let weekdayNames = ["주일", "월", "화", "수", "목", "금", "토"]

    /// 「주일」, 「월」 …
    static func weekdayName(_ day: Date, calendar: Calendar = .current) -> String {
        weekdayNames[(calendar.component(.weekday, from: day) - 1) % 7]
    }

    // MARK: - The Sunday

    /// A Sunday's word, as its videos say it.
    struct Sunday<V> {
        let day: Date
        /// The preaching, cut out of the service. Nil until it is up.
        let sermon: V?
        /// The whole service — the stream of it, by its title. Nil where
        /// the channel keeps none.
        let service: V?
        /// 「빈손에서 풍성함으로」
        let headline: String
        /// Every passage the title names: 룻 3:7-11 and 4:13-22.
        let passages: [ScriptureReference.Passage]
        /// 「박요셉 목사」, where the title says who.
        let preacher: String?
    }

    /// A stream shorter than this is a test or a false start, not a
    /// service (as ServiceRecordings.shortest).
    static let shortestService = 10 * 60
    /// The hour after which a service's video is a second upload of it,
    /// not the service going up: of the day's services the last before
    /// this is the main one.
    static let evening = 18

    /// The latest Sunday that has a video — its preaching, its service or
    /// both — among the church's videos. Nil where none says a Sunday.
    ///
    /// `sermonMarks` are what the reader's own 말씀 playlists are filtered
    /// by: the church's mark for its sermons, where it has one. A stream
    /// only scheduled (`isWaiting`) is not yet a video of that day.
    ///
    /// The day is the one in the title; a title with none is the day it
    /// went up (`published`) when that is a Sunday and it names a passage
    /// or is one of the church's streams (`isStream`) — the service, as
    /// it stands until someone types its day in.
    static func latestSunday<V>(among videos: [V], title: (V) -> String,
                                duration: (V) -> Int?, isWaiting: (V) -> Bool,
                                published: (V) -> Date? = { _ in nil },
                                isStream: (V) -> Bool = { _ in false },
                                sermonMarks: [String] = [],
                                now: Date = Date(), calendar: Calendar = .current) -> Sunday<V>? {
        let today = calendar.startOfDay(for: now)
        let marks = sermonMarks.filter { !$0.isEmpty }
        var sermons: [Date: [V]] = [:]
        var services: [Date: [V]] = [:]
        for video in videos where !isWaiting(video) {
            // One title's reading at a time: this runs over every video
            // of the church's (CLAUDE.md, Memory).
            autoreleasepool {
                let text = title(video)
                let named = EpisodeDate.inTitle(text, now: now)
                let hasPassage = ScriptureReference.passage(in: text) != nil
                // By the clock, where the title names no day.
                var day = named
                if day == nil, hasPassage || isStream(video), let up = published(video), up <= now {
                    day = calendar.startOfDay(for: up)
                }
                guard let day, day <= today, calendar.component(.weekday, from: day) == 1 else { return }
                let marked = leadingMark(of: text) != nil
                if marks.contains(where: { text.contains($0) })
                    || (marks.isEmpty && named != nil && !marked && hasPassage) {
                    sermons[day, default: []].append(video)
                } else if marked || named == nil {
                    // A false start is no service.
                    if let length = duration(video), length > 0, length < shortestService { return }
                    services[day, default: []].append(video)
                }
            }
        }
        guard let day = Set(sermons.keys).union(services.keys).max() else { return nil }
        let service = mainService(services[day] ?? [], title: title, published: published, calendar: calendar)
        // Of two cuts, the shorter is the preaching alone.
        let sermon = (sermons[day] ?? []).min { (duration($0) ?? .max) < (duration($1) ?? .max) }
        guard let named = sermon ?? service else { return nil }
        let text = title(named)
        return Sunday(day: day, sermon: sermon, service: service,
                      headline: headline(of: text) ?? text.replacingPattern(#"\s+"#, with: " "),
                      passages: passages(in: text),
                      preacher: preacher(in: text))
    }

    /// Of a Sunday's services, the one to offer: the one called the
    /// second (「2부」) — the one the team plays and the church calls its
    /// main one — else the last to go up before the evening, else the
    /// first of what went up after: a video of the service put up again
    /// at midnight is not the service.
    private static func mainService<V>(_ services: [V], title: (V) -> String, published: (V) -> Date?,
                                       calendar: Calendar) -> V? {
        guard services.count > 1 else { return services.first }
        let second = services.filter { title($0).contains("2부") }
        let among = second.isEmpty ? services : second
        let timed = among.compactMap { video in published(video).map { (video, $0) } }
        guard timed.count == among.count else { return among.first }
        let byDay = timed.filter { calendar.component(.hour, from: $0.1) < evening }
        if let last = byDay.max(by: { $0.1 < $1.1 }) { return last.0 }
        return timed.min { $0.1 < $1.1 }?.0
    }

    // MARK: - The days

    /// One day's reading: the 매일성경 episode for it.
    struct Reading<V> {
        let day: Date
        let video: V
        let passage: ScriptureReference.Passage
        /// 「내가 붙드는 나의 종」
        let headline: String?
    }

    /// The readings in hand, by the day each is for. Of two videos that
    /// claim a day, the channel's regular series (DailySeries).
    static func readings<V>(among videos: [V], title: (V) -> String,
                            now: Date = Date()) -> [Date: Reading<V>] {
        var byDay: [Date: [V]] = [:]
        for video in videos {
            autoreleasepool {
                let text = title(video)
                guard ScriptureReference.passage(in: text) != nil,
                      let day = EpisodeDate.inTitle(text, now: now) else { return }
                byDay[day, default: []].append(video)
            }
        }
        var out: [Date: Reading<V>] = [:]
        for (day, claimed) in byDay {
            guard let video = DailySeries.regularFirst(claimed, among: videos, title: title).first,
                  let passage = ScriptureReference.passage(in: title(video)) else { continue }
            out[day] = Reading(day: day, video: video, passage: passage, headline: headline(of: title(video)))
        }
        return out
    }

    /// 「이사야 40:1 – 43:13」: what a week reads through, from its first
    /// day's passage to its last — and 「시편 22–25 · 이사야 40」 where the
    /// book changes in the week. Nil with no reading.
    static func span(of passages: [ScriptureReference.Passage]) -> String? {
        guard let first = passages.first else { return nil }
        var runs: [(book: String, from: Int, to: Int)] = []
        for passage in passages {
            if let last = runs.last, last.book == passage.koreanBook {
                runs[runs.count - 1].to = max(last.to, passage.chapter)
            } else {
                runs.append((passage.koreanBook, passage.chapter, passage.chapter))
            }
        }
        if runs.count == 1, passages.count > 1, let last = passages.last,
           let from = first.verseRange?.lowerBound, let to = last.verseRange?.upperBound {
            return "\(first.koreanBook) \(first.chapter):\(from) – \(last.chapter):\(to)"
        }
        return runs.map { $0.from == $0.to ? "\($0.book) \($0.from)" : "\($0.book) \($0.from)–\($0.to)" }
            .joined(separator: " · ")
    }

    // MARK: - Reading a title

    /// A title's leading 「[2부예배]」 or 「「…매일성경」」, without the
    /// brackets. Nil where it begins with none.
    static func leadingMark(of title: String) -> String? {
        guard let range = title.rangeOfPattern(#"^\s*[\[【「][^\]】」]{1,40}[\]】」]"#) else { return nil }
        return title[range].trimmingCharacters(in: CharacterSet(charactersIn: " []【】「」"))
    }

    /// What the sermon or the reading is called, alone: without its
    /// mark, its day, its passage and who gave it.
    ///
    ///     11/22/2026 빈손에서 풍성함으로 (룻 3:7-11) 교회-목사   → 빈손에서 풍성함으로
    ///     [주일2부] 11/8/2026, "삼손의 사랑과 사명" (사사기 16장)  → 삼손의 사랑과 사명
    ///     「2026년 12월 1일 | 매일성경」 너는 내 것이라 [이사야 43:1-13] → 너는 내 것이라
    static func headline(of title: String) -> String? {
        let flat = title.replacingPattern(#"\s+"#, with: " ")
        // In quotation marks: that is the name, wherever it stands.
        if let quoted = flat.rangeOfPattern(#"["“][^"”]{2,80}["”]"#) {
            let name = flat[quoted].trimmingCharacters(in: CharacterSet(charactersIn: "\"“” "))
            if !name.isEmpty { return name }
        }
        var text = flat.replacingPattern(#"^\s*(?:[\[【「][^\]】」]{1,40}[\]】」]\s*)+"#, with: "")
        // 「화, 11.17.2026 」 or 「11/22/2026 」 in front.
        text = text.replacingPattern(#"^\s*(?:[월화수목금토일주]\s*[,.]\s*)?\d{1,4}[./]\d{1,2}(?:[./]\d{2,4})?\s*[,.]?\s*"#, with: "")
        // Up to the passage, or to who gave it.
        if let cut = text.rangeOfPattern(#"[(\[（@|]"#) { text = String(text[..<cut.lowerBound]) }
        let name = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.-–—·:"))
        return name.isEmpty ? nil : name
    }

    /// Every passage in a title: the first as ScriptureReference reads it,
    /// and what follows it in the same brackets — 「(룻 3:7-11, 4:13-22)」
    /// is two of one book, 「(마 7:13-14, 21-23)」 two of one chapter.
    static func passages(in title: String) -> [ScriptureReference.Passage] {
        guard let first = ScriptureReference.passage(in: title) else { return [] }
        guard let code = first.bookCode, let verses = first.verses,
              let group = title.rangeOfPattern(#"[(\[（][^)\]）]*\d{1,3}\s*:\s*\d{1,3}[^)\]）]*[)\]）]"#) else { return [first] }
        let inner = title[group].trimmingCharacters(in: CharacterSet(charactersIn: "()[]（） "))
        // 「c:v-v」, or 「v-v」 of the chapter before it.
        guard let piece = NSRegularExpression.cached(#"^\D*?(?:(\d{1,3})\s*:\s*)?(\d{1,3}(?:\s*[-–—]\s*\d{1,3})?)\s*$"#) else { return [first] }
        var out = [first]
        var chapter = first.chapter
        for part in inner.split(separator: ",").map(String.init) {
            let ns = part as NSString
            guard let match = piece.firstMatch(in: part, range: NSRange(location: 0, length: ns.length)) else { continue }
            if match.range(at: 1).location != NSNotFound, let named = Int(ns.substring(with: match.range(at: 1))) {
                chapter = named
            }
            let range = ns.substring(with: match.range(at: 2))
                .replacingPattern(#"[–—]"#, with: "-").replacingOccurrences(of: " ", with: "")
            if chapter == first.chapter && range == verses { continue }
            guard let more = ScriptureReference.passage(code: code, chapter: chapter, verses: range),
                  !out.contains(more) else { continue }
            out.append(more)
        }
        return out
    }

    /// Who gave it, where the title says: what stands after the passage —
    /// 「@박요셉 목사」, 「교회-박요셉 목사」, 「, 해설: 박요셉 목사, 묵상: …」.
    static func preacher(in title: String) -> String? {
        let flat = title.replacingPattern(#"\s+"#, with: " ")
        var tail: Substring
        if let close = flat.lastIndex(where: { ")]）".contains($0) }) {
            tail = flat[flat.index(after: close)...]
        } else if let at = flat.lastIndex(of: "@") {
            tail = flat[at...]
        } else {
            return nil
        }
        var text = tail.trimmingCharacters(in: CharacterSet(charactersIn: " ,.@"))
        // 「교회-목사」: the name is after the church's.
        if let dash = text.range(of: "-", options: .backwards) { text = String(text[dash.upperBound...]) }
        text = text.replacingPattern(#"^\s*(?:해설|설교|말씀)\s*:\s*"#, with: "")
        if let cut = text.rangeOfPattern(#"[,|]"#) { text = String(text[..<cut.lowerBound]) }
        let name = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.@:"))
        return name.isEmpty || name.count > 24 ? nil : name
    }
}

// A week kept in a screen's state is set again only when it is another.
extension WordWeek.Sunday: Equatable where V: Equatable {}
extension WordWeek.Reading: Equatable where V: Equatable {}
