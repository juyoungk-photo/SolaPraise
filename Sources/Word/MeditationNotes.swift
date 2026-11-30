//
//  MeditationNotes.swift
//  SolaPraise
//
//  묵상: what the reader wrote on a Sunday's word and on a day's reading —
//  a line or a few, kept on the device — and how a week of them is read
//  back in order.
//
//  WHY: 「주일 말씀이 계속 묵상되고, 매일 QT가 이어지면서 말씀의 묵상이
//  발전되는 게 가장 중요해」 (user, 2026-11-29). A video watched leaves
//  nothing behind; a line written on Sunday is still on the screen on
//  Wednesday, over what Wednesday's reading added to it. The week's notes
//  in their order are that meditation, going on.
//
//  A note is for a day, and of one of two kinds: the Sunday's sermon, or
//  a day's reading. A Sunday has both — its sermon and its 매일성경.
//
//  Kept on this device only, in a file of its own: it is one person's,
//  and nothing of it goes to a sheet or a channel.
//
//  Foundation only: checked in Tools/check-word-week.swift.
//

import Foundation

struct MeditationNote: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        /// On the Sunday's sermon.
        case sunday
        /// On a day's reading.
        case daily
    }

    var kind: Kind
    /// The day it is for, 「2026-11-29」 — as written, so that a note does
    /// not move to another day when the device changes its time zone.
    var day: String
    /// What was read, as it was called then: 「이사야 42:1-25」.
    var passage: String?
    /// The sermon's or the reading's own name: 「내가 붙드는 나의 종」.
    var heading: String?
    var text: String
    var editedAt: Date

    var id: String { MeditationNotes.key(kind, day: day) }
}

enum MeditationNotes {

    /// 「2026-11-29」 for a day, by the calendar's own reckoning of it.
    static func dayKey(_ day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The day a key names; nil for anything that is not one.
    static func day(ofKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func key(_ kind: MeditationNote.Kind, day: String) -> String {
        (kind == .sunday ? "S" : "D") + day
    }

    /// The notes of the week that begins on `sunday`, in the order they
    /// were lived: the Sunday's sermon, then each day's reading.
    static func week(from sunday: Date, in notes: [String: MeditationNote],
                     calendar: Calendar = .current) -> [MeditationNote] {
        var out: [MeditationNote] = []
        for (offset, day) in WordWeek.days(from: sunday, calendar: calendar).enumerated() {
            let name = dayKey(day, calendar: calendar)
            if offset == 0, let sermon = notes[key(.sunday, day: name)] { out.append(sermon) }
            if let daily = notes[key(.daily, day: name)] { out.append(daily) }
        }
        return out
    }

    /// Every note by its week, the latest week first, each week in its
    /// own order — for the 묵상 노트 read back.
    static func weeks(of notes: [String: MeditationNote],
                      calendar: Calendar = .current) -> [(sunday: Date, notes: [MeditationNote])] {
        var sundays = Set<Date>()
        for note in notes.values {
            guard let day = day(ofKey: note.day, calendar: calendar) else { continue }
            sundays.insert(WordWeek.sunday(of: day, calendar: calendar))
        }
        return sundays.sorted(by: >).map { ($0, week(from: $0, in: notes, calendar: calendar)) }
    }

    /// How many days in a row, ending today or yesterday, have a note:
    /// said quietly where it is more than one. Today without one yet does
    /// not break what yesterday kept.
    static func run(endingAt today: Date, in notes: [String: MeditationNote],
                    calendar: Calendar = .current) -> Int {
        let days = Set(notes.values.map(\.day))
        var day = calendar.startOfDay(for: today)
        if !days.contains(dayKey(day, calendar: calendar)) {
            guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = before
        }
        var count = 0
        while days.contains(dayKey(day, calendar: calendar)) {
            count += 1
            guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return count
    }
}
