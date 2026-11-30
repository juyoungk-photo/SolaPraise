//
//  ChurchDaily.swift
//  SolaPraise
//
//  The reader's own church on the day's 매일성경 passage — its morning
//  service, on air or recorded — for the 매일성경 step of the 오늘
//  screen (user, 2026-11-29: 「매일성경 우리교회 실황 혹은 그날영상이
//  성도들에게 바로 찾아지면 좋겠네」). It was a shortcut on the shelf,
//  two sections below the passage it preaches.
//
//  WHICH VIDEO THAT IS is read from the titles, not from a channel named
//  here: a church that follows 매일성경 says so each morning —
//  「[모닝워십] 화, 9.22.2026 욕심쟁이 세상 (사사기 9:46–57)」 — a series
//  mark, the day, and the book the 매일성경 channel reads that same day.
//  A Sunday sermon carries a day and a passage too, of another book: the
//  book is what tells them apart. So another church's 새벽예배 is found
//  the same way, and a channel that does not follow the reading is never
//  offered as if it did.
//
//  Foundation only: checked in Tools/check-church-daily.swift.
//

import Foundation

enum ChurchDaily {
    enum Answer<V> {
        /// The day's service: on air now, or its recording.
        case episode(V, series: String, live: Bool)
        /// Today's is not up yet, of a series that meets on this weekday.
        case awaited(series: String)
        /// No church among the channels follows the reading, or it does
        /// not meet on the day shown.
        case none
    }

    /// The service for `day`, among the videos of the reader's channels.
    ///
    /// `readings` is what 매일성경 reads each day in hand, by book code —
    /// the day shown among them. An episode follows the reading when it
    /// carries a series mark, a day, and that day's book. A stream only
    /// scheduled (`isWaiting`) is not yet an episode to play.
    ///
    /// Today has two more answers. A stream on air now of a series that
    /// follows the reading is the service, whatever its title has yet: it
    /// is the one moment the recording does not exist. And where nothing
    /// is up, a service is said to be awaited — one scheduled for the
    /// day, or a series seen on this weekday twice. Twice, because the
    /// titles are typed by hand: one 「목, 11/15」 for the 5th put a
    /// Thursday service on a Sunday, and every Sunday then awaited it.
    /// On a day the church does not meet, nothing is said.
    static func find<V>(day: Date, isToday: Bool, readings: [Date: String], among videos: [V],
                        title: (V) -> String, channel: (V) -> String?,
                        isLive: (V) -> Bool, isWaiting: (V) -> Bool,
                        now: Date = Date(), calendar: Calendar = .current) -> Answer<V> {
        let books = Set(readings.values)
        guard !books.isEmpty else { return .none }

        var following: [Episode] = []
        var marks: [Int: String] = [:]
        for (index, video) in videos.enumerated() {
            // One title's reading at a time: this runs over every video
            // of the 말씀 channels (CLAUDE.md, Memory).
            autoreleasepool {
                let text = title(video)
                guard let mark = mark(of: text) else { return }
                marks[index] = series(channel(video), mark)
                guard let book = ScriptureReference.passage(in: text)?.bookCode, books.contains(book),
                      let on = EpisodeDate.inTitle(text, now: now), readings[on] == book else { return }
                following.append(Episode(index: index, day: on, series: series(channel(video), mark)))
            }
        }
        guard !following.isEmpty else { return .none }

        let ofDay = following.filter { $0.day == day }
        let up = ofDay.filter { !isWaiting(videos[$0.index]) }
        if let found = up.first(where: { isLive(videos[$0.index]) }) ?? up.first {
            return .episode(videos[found.index], series: name(found.series), live: isLive(videos[found.index]))
        }
        guard isToday else { return .none }

        var counts: [String: Int] = [:]
        for episode in following { counts[episode.series, default: 0] += 1 }
        if let live = videos.indices.first(where: { index in
            isLive(videos[index]) && marks[index].map { counts[$0, default: 0] > 1 } == true
        }), let mark = marks[live] {
            return .episode(videos[live], series: name(mark), live: true)
        }

        if let scheduled = ofDay.first { return .awaited(series: name(scheduled.series)) }
        let weekday = calendar.component(.weekday, from: day)
        var onWeekday: [String: Int] = [:]
        for episode in following where calendar.component(.weekday, from: episode.day) == weekday {
            onWeekday[episode.series, default: 0] += 1
        }
        guard let meets = onWeekday.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), meets.value > 1 else {
            return .none
        }
        return .awaited(series: name(meets.key))
    }

    /// What 매일성경 reads each day in hand, by book code: what `find` is
    /// asked with, from the 매일성경 channel's own videos. One reading of
    /// it for 오늘 and for the 말씀 tab.
    static func readings<V>(of videos: [V], title: (V) -> String, now: Date = Date()) -> [Date: String] {
        var readings: [Date: String] = [:]
        for video in videos {
            autoreleasepool {
                let text = title(video)
                guard let book = ScriptureReference.passage(in: text)?.bookCode,
                      let day = EpisodeDate.inTitle(text, now: now) else { return }
                readings[day] = book
            }
        }
        return readings
    }

    /// One video that follows the reading: where it is among the videos,
    /// the day it is for, and its channel's series.
    private struct Episode {
        let index: Int
        let day: Date
        let series: String
    }

    /// A title's series, as DailySeries reads it, without what a mark
    /// says of the one episode: 「모닝워십-Audio Only」 is 모닝워십.
    static func mark(of title: String) -> String? {
        guard let key = DailySeries.key(of: title) else { return nil }
        let name = key.split(separator: "-").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? key
        return name.isEmpty ? key : name
    }

    /// A series is a channel's: two churches both call theirs 새벽예배.
    private static func series(_ channel: String?, _ mark: String) -> String {
        (channel ?? "") + "\u{1F}" + mark
    }

    private static func name(_ series: String) -> String {
        series.split(separator: "\u{1F}", omittingEmptySubsequences: false).last.map(String.init) ?? series
    }
}
