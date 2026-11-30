//
//  check-service-recordings.swift
//  SolaPraise
//
//  Checks which stream is a service's recording and where the service
//  begins in it (ServiceRecordings): by the hour the stream went up
//  against the hour on the team's sheet — never by its title. The shapes
//  are the ones the church's Live playlist really had in autumn 2026: a
//  stream up a few minutes early, a three-minute false start before the
//  real one, a service in two streams, the first service's stream that
//  ended before the second began, a weekday service the team has no part
//  in. Titles and ids here are made up.
//
//  WHY THIS EXISTS: every miss is quiet. The wrong stream under a
//  service's name looks right until it is played; a place a few minutes
//  off plays the broadcast test, or cuts into the first song.
//
//  Run:
//      swiftc -O -o /tmp/servicerecordings \
//          Sources/Feed/ServiceRecordings.swift \
//          Tools/check-service-recordings.swift
//      /tmp/servicerecordings
//

import Foundation

@main
enum CheckServiceRecordings {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    /// 「2026-11-22 12:28:32」, local.
    static func at(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.timeZone = .current
        return f.date(from: text)!
    }

    static func stream(_ id: String, _ started: String, minutes: Double?, live: Bool = false) -> ServiceRecording {
        ServiceRecording(id: id, title: id, thumbnail: nil, startedAt: at(started),
                         duration: minutes.map { Int($0 * 60) }, isLive: live)
    }

    static func main() {
        let streams = [
            stream("sun22", "2026-11-22 12:28:32", minutes: 101),
            stream("sat21", "2026-11-21 06:57:46", minutes: 87),
            stream("sun15-real", "2026-11-15 12:38:17", minutes: 72),
            stream("sun15-false", "2026-11-15 12:30:56", minutes: 2.9),
            stream("sun08", "2026-11-08 12:18:47", minutes: 86),
            stream("sun01-second", "2026-11-01 12:51:30", minutes: 48),
            stream("sun01-first", "2026-11-01 12:22:14", minutes: 28),
            stream("sun01-early", "2026-11-01 10:02:43", minutes: 83),
        ]

        // MARK: One service

        let s22 = ServiceRecordings.recording(for: at("2026-11-22 12:30:00"), among: streams)
        expect(s22?.recording.id == "sun22" && s22?.offset == 88,
               "up at 12:28:32 for 12:30: the service is at 1:28 — \(String(describing: s22))")
        let s08 = ServiceRecordings.recording(for: at("2026-11-08 12:30:00"), among: streams)
        expect(s08?.recording.id == "sun08" && s08?.offset == 11 * 60 + 13,
               "up at 12:18:47: the service is at 11:13 — \(String(describing: s08))")

        // A false start, then the real one eight minutes late: the real
        // one, from its start — its beginning is all there is.
        let s15 = ServiceRecordings.recording(for: at("2026-11-15 12:30:00"), among: streams)
        expect(s15?.recording.id == "sun15-real" && s15?.offset == 0,
               "the three-minute stream is no service: \(String(describing: s15))")

        // In two streams: the one that was up at the hour. And the first
        // service's stream, over an hour before, is not this service's.
        let s01 = ServiceRecordings.recording(for: at("2026-11-01 12:30:00"), among: streams)
        expect(s01?.recording.id == "sun01-first" && s01?.offset == 7 * 60 + 46,
               "of two streams, the one up at 12:30: \(String(describing: s01))")
        let early = ServiceRecordings.recording(for: at("2026-11-01 12:30:00"),
                                                among: streams.filter { $0.id == "sun01-early" })
        expect(early == nil, "a stream that ended before the service is not its recording")

        // One stream for the whole morning is still the recording.
        let morning = [stream("whole", "2026-10-25 10:00:00", minutes: 240)]
        let whole = ServiceRecordings.recording(for: at("2026-10-25 12:30:00"), among: morning)
        expect(whole?.recording.id == "whole" && whole?.offset == 150 * 60, "a morning-long stream, at its 2:30:00")

        // A stream that ends as the service begins has none of it.
        let ending = [stream("ending", "2026-10-18 11:00:00", minutes: 92)]
        expect(ServiceRecordings.recording(for: at("2026-10-18 12:30:00"), among: ending) == nil,
               "two minutes of overlap is the last service running on")

        // A Friday evening the church did not stream; a stream an hour late.
        expect(ServiceRecordings.recording(for: at("2026-11-20 19:30:00"), among: streams) == nil,
               "no stream that evening, no recording")
        expect(ServiceRecordings.recording(for: at("2026-11-22 11:30:00"), among: streams) == nil,
               "a stream 58 minutes after the hour is another service's")

        // MARK: The services together

        let now = at("2026-11-29 12:40:00")
        let held: [ServiceRecordings.Held] = [
            .init(id: "nov01", start: at("2026-11-01 12:30:00")),
            .init(id: "nov08", start: at("2026-11-08 12:30:00"), lead: 3),
            .init(id: "nov15", start: at("2026-11-15 12:30:00"), lead: 3),
            .init(id: "nov20", start: at("2026-11-20 19:30:00")),
            .init(id: "nov22", start: at("2026-11-22 12:30:00")),
            .init(id: "nov29", start: at("2026-11-29 12:30:00")),
            .init(id: "dec06", start: at("2026-12-06 12:30:00")),
        ]
        let onAir = streams + [stream("sun29", "2026-11-29 12:23:52", minutes: nil, live: true)]
        let matched = ServiceRecordings.matches(held, recordings: onAir, now: now)
        expect(matched.map(\.id) == ["nov29", "nov22", "nov15", "nov08", "nov01"],
               "each service held and streamed, the latest first: \(matched.map(\.id))")
        expect(matched.first?.recording.id == "sun29" && matched.first?.start == 0,
               "a service on air plays where it is, not from the past")
        expect(matched.first { $0.id == "nov22" }?.start == 88, "by the clock alone where the 순서 gives no lead")
        expect(matched.first { $0.id == "nov08" }?.start == 11 * 60 + 13 + 180,
               "and past the prayer where the 순서 says how long it is")
        expect(matched.first { $0.id == "nov15" }?.start == 0,
               "a stream eight minutes late is past a three-minute lead already: \(matched.first { $0.id == "nov15" }?.start ?? -1)")
        expect(!matched.contains { $0.recording.id == "sat21" }, "a service that is not the team's is not listed")

        // The same once it is over, with its length known.
        let over = streams + [stream("sun29", "2026-11-29 12:23:52", minutes: 71)]
        expect(ServiceRecordings.matches(held, recordings: over, now: now).first?.start == 6 * 60 + 8,
               "over, it plays from the service's hour: 6:08")
        // Before its hour it is not held yet.
        expect(ServiceRecordings.matches(held, recordings: over, now: at("2026-11-29 12:00:00")).first?.id == "nov22",
               "a service not begun has no recording")

        // A lead longer than what is left is not taken.
        let short = [stream("short", "2026-10-11 12:29:00", minutes: 12)]
        let led = ServiceRecordings.matches([.init(id: "oct11", start: at("2026-10-11 12:30:00"), lead: 20)],
                                            recordings: short, now: now)
        expect(led.first?.start == 60, "a lead past the end falls back to the hour: \(led.first?.start ?? -1)")

        // Two services an hour apart do not share one stream.
        let twice = ServiceRecordings.matches([
            .init(id: "first", start: at("2026-10-25 11:00:00")), .init(id: "second", start: at("2026-10-25 12:30:00")),
        ], recordings: morning, now: now)
        expect(twice.map(\.id) == ["second"], "one stream is one service's, the latest that claims it: \(twice.map(\.id))")

        expect(ServiceRecordings.isLivePlaylist("UULVabc") && !ServiceRecordings.isLivePlaylist("PLabc")
               && !ServiceRecordings.isLivePlaylist("UUabc"), "only a channel's Live playlist says whose streams")

        if failures == 0 { print("service recordings: all checks passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
