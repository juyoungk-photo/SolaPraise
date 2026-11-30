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

    /// The latest Sunday that has a video — its preaching, its service or
    /// both — among the church's videos. Nil where none says a Sunday.
    ///
    /// `sermonMarks` are what the reader's own 말씀 playlists are filtered
    /// by: the church's mark for its sermons, where it has one. A stream
    /// only scheduled (`isWaiting`) is not yet a video of that day.
    static func latestSunday<V>(among videos: [V], title: (V) -> String,
                                duration: (V) -> Int?, isWaiting: (V) -> Bool,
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
                guard let day = EpisodeDate.inTitle(text, now: now), day <= today,
                      calendar.component(.weekday, from: day) == 1 else { return }
                let marked = leadingMark(of: text) != nil
                if marks.contains(where: { text.contains($0) }) || (!marked && ScriptureReference.passage(in: text) != nil) {
                    sermons[day, default: []].append(video)
                } else if marked {
                    services[day, default: []].append(video)
                }
            }
        }
        guard let day = Set(sermons.keys).union(services.keys).max() else { return nil }
        // Of two services that day, the second — the one the team plays
        // and the church calls its main one — else the longer.
        let service = (services[day] ?? []).max { a, b in
            let (first, second) = (title(a).contains("2부"), title(b).contains("2부"))
            if first != second { return !first }
            return (duration(a) ?? 0) < (duration(b) ?? 0)
        }
        // Of two cuts, the shorter is the preaching alone.
        let sermon = (sermons[day] ?? []).min { (duration($0) ?? .max) < (duration($1) ?? .max) }
        guard let named = sermon ?? service else { return nil }
        let text = title(named)
        return Sunday(day: day, sermon: sermon, service: service,
                      headline: headline(of: text) ?? text,
                      passages: passages(in: text),
                      preacher: preacher(in: text))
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
    /// is two of one book.
    static func passages(in title: String) -> [ScriptureReference.Passage] {
        guard let first = ScriptureReference.passage(in: title) else { return [] }
        guard let code = first.bookCode, let verses = first.verses,
              let group = title.rangeOfPattern(#"[(\[（][^)\]）]*\d{1,3}\s*:\s*\d{1,3}[^)\]）]*[)\]）]"#) else { return [first] }
        let inner = String(title[group])
        guard let regex = NSRegularExpression.cached(#"(\d{1,3})\s*:\s*(\d{1,3}(?:\s*[-–—]\s*\d{1,3})?)"#) else { return [first] }
        var out = [first]
        let ns = inner as NSString
        for match in regex.matches(in: inner, range: NSRange(location: 0, length: ns.length)) {
            guard let chapter = Int(ns.substring(with: match.range(at: 1))) else { continue }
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
