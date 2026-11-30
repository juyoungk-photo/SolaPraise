//
//  ServiceRecordings.swift
//  SolaPraise
//
//  예배 실황: which stream of the church's is the recording of which of
//  the team's services, and where in it the service begins — for the
//  「CCC 예배」 lens, beside each service's 찬양 (user, 2026-11-29:
//  「예배별 찬양을 첫번째 컬럼, 실황을 썸네일과 함께 두번째 컬럼에」, and
//  「실제 찬양시간은 방송 테스트 및 기도자 이후에 시작해. 이걸 찾아서
//  타임스탬프도 넣어서 시작시킬 수 있어?」).
//
//  WHICH STREAM is read from the clock, not from the title. The titles
//  are typed by hand after the service and come in every shape —
//  「[2부예배] 11.22.2026 …」, 「[주일2부] 11/8/2026, …」, 「[11.1.2026]
//  2부」, 「11/15 2nd KM」, and on the day itself only the sermon's name.
//  What YouTube keeps for every stream is when it actually went up
//  (liveStreamingDetails.actualStartTime), and the team's sheet says when
//  the service is: the stream that was up at that hour is its recording.
//  A stream cut off and begun again — a three-minute one, then the real
//  one — is told apart by its length.
//
//  WHERE THE SERVICE BEGINS is the same subtraction: a stream that went
//  up at 12:23:52 for a 12:30 service has the service at 6:08. That skips
//  the broadcast test. What it cannot know is how long the opening prayer
//  ran before the first song: nothing YouTube or the sheet keeps says so,
//  and the app cannot listen to a YouTube video. So the place by the
//  clock is the service's hour, said as that (「예배 시각」) — and the
//  first time someone marks 「여기부터」 on the recording, that mark is
//  the place from then on (「찬양」), on that device.
//
//  Foundation only: checked in Tools/check-service-recordings.swift.
//

import Foundation

/// One stream of the church's, as YouTube keeps it.
struct ServiceRecording: Codable, Equatable, Identifiable {
    /// The video's id.
    let id: String
    var title: String
    var thumbnail: String?
    /// When it actually went up.
    var startedAt: Date
    /// Its length in seconds; nil or 0 while it is on air.
    var duration: Int?
    var isLive: Bool = false

    var thumbnailURL: URL? { thumbnail.flatMap(URL.init(string:)) }
    /// Over and of a known length: nothing of it changes again but its title.
    var isSettled: Bool { !isLive && (duration ?? 0) > 0 }
}

enum ServiceRecordings {

    /// A channel's own 「Live」 playlist — every stream it has made, newest
    /// first, kept by YouTube. One of these put in 찬양 is what says whose
    /// services the team reviews; no channel is named here.
    static func isLivePlaylist(_ playlistId: String) -> Bool {
        playlistId.hasPrefix("UULV")
    }

    /// A stream shorter than this is a test or a false start, not a service.
    static let shortest = 10 * 60
    /// A stream already up this long before the service is another
    /// service's that ran on — or one stream for the whole morning, which
    /// is still the recording.
    static let earliest: TimeInterval = 4 * 3600
    /// A stream that went up this long after the hour still is the
    /// service's: 12:38 for 12:30, begun again after a false start.
    static let latest: TimeInterval = 45 * 60

    /// The recording of a service that begins at `start`, and where in it
    /// the service begins, in seconds.
    ///
    /// The stream that was up at the hour — with the service still ahead
    /// of it, not one ending as the service begins. Of several, the one
    /// that went up last. Else the first to go up after the hour: its
    /// beginning is all there is, so it plays from there.
    static func recording(for start: Date, among recordings: [ServiceRecording])
        -> (recording: ServiceRecording, offset: Int)? {
        let real = recordings.filter { $0.isLive || ($0.duration ?? 0) >= shortest }
        let up = real.filter { recording in
            let lead = start.timeIntervalSince(recording.startedAt)
            guard lead >= 0, lead <= earliest else { return false }
            guard !recording.isLive, let duration = recording.duration, duration > 0 else { return true }
            // Five minutes of the service in it, at least.
            return Double(duration) - lead >= 300
        }
        if let found = up.max(by: { $0.startedAt < $1.startedAt }) {
            return (found, Int(start.timeIntervalSince(found.startedAt)))
        }
        let after = real.filter { recording in
            let late = recording.startedAt.timeIntervalSince(start)
            return late > 0 && late <= latest
        }
        return after.min(by: { $0.startedAt < $1.startedAt }).map { ($0, 0) }
    }

    /// A service held, with what its 순서 says comes before the first song.
    struct Held {
        let id: String
        let start: Date
        /// Minutes the 순서 gives to what comes before the first song — a
        /// prayer with its length written. 0 where it says nothing.
        var lead = 0
    }

    /// A service and its recording.
    struct Match: Identifiable, Equatable {
        /// The service's id.
        let id: String
        let recording: ServiceRecording
        /// Where the service begins in it, by the clock — and past what
        /// the 순서 says comes before the first song. 0 for the start.
        let start: Int
    }

    /// Each service already begun that has a recording, the latest first.
    /// A recording is one service's: the latest that claims it.
    static func matches(_ services: [Held], recordings: [ServiceRecording], now: Date = Date()) -> [Match] {
        var taken = Set<String>()
        var out: [Match] = []
        for service in services.filter({ $0.start <= now }).sorted(by: { $0.start > $1.start }) {
            guard let found = recording(for: service.start, among: recordings),
                  taken.insert(found.recording.id).inserted else { continue }
            // Counted from the hour itself, so a stream that went up late
            // has already used up some or all of the 순서's lead.
            let hour = Int(service.start.timeIntervalSince(found.recording.startedAt))
            var start = max(0, hour)
            // On air, the place is now: nothing is begun from the past.
            if found.recording.isLive {
                start = 0
            } else if service.lead > 0 {
                // The 순서's own lead, where it leaves something to play.
                let led = max(0, hour + service.lead * 60)
                if let duration = found.recording.duration, led < duration - 60 { start = led }
            }
            out.append(Match(id: service.id, recording: found.recording, start: start))
        }
        return out
    }
}
