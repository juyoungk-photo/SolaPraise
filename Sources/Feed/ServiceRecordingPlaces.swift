//
//  ServiceRecordingPlaces.swift
//  SolaPraise
//
//  Where each service's recording plays from — read once, for every
//  screen that opens one: the 찬양 tab's 예배 실황 rows, and the 말씀 tab's
//  주일 말씀 step and its church's videos (user, 2026-11-29: 「말씀 탭 주일
//  2부 예배 실황 카드 — 시작 지점을 찬양 탭의 실황처럼」).
//
//  It was worked out inside the 찬양 tab alone, so the same stream opened
//  from 말씀 began at the broadcast test, eight minutes before anyone
//  speaks. One reading here, and a place marked in the player
//  (「여기부터」) holds wherever the recording is opened from.
//

import Foundation

/// One service's recording, and where it plays from.
struct ServiceRecordingPlace: Identifiable {
    let recording: ServiceRecording
    /// The service it is the recording of; nil where no service is known
    /// (signed out) and the streams are listed as they are.
    let service: TeamService?
    /// Where it plays from, in seconds; 0 for the start.
    let start: Int
    /// `start` is a place someone marked (「여기부터」), not the clock's.
    let marked: Bool
    var id: String { recording.id }

    /// 「예배 시각 6:08부터」, 「찬양 12:40부터」: the place, as its row says
    /// it. Nil where it plays from the start, or is on air.
    var placeText: String? {
        guard start > 0, !recording.isLive else { return nil }
        return "\(marked ? "찬양" : "예배 시각") \(YouTubeID.clockText(start))부터"
    }

    /// The recording to play, from its place. A place marked in the
    /// player from here is kept (WatchScreen.markStart → the store).
    func playable(from start: Int? = nil, purpose: Purpose? = nil) -> PlayableVideo {
        let from = start ?? self.start
        var video = PlayableVideo(id: recording.id,
                                  title: recording.title.replacingOccurrences(of: "\n", with: " "),
                                  durationSeconds: recording.duration,
                                  publishedAt: recording.startedAt,
                                  start: from > 0 && !recording.isLive ? from : nil)
        video.purpose = purpose
        return video
    }
}

extension ServiceRecordingStore {

    /// The church's Live playlists put in 찬양: whose streams the 실황 are.
    static func livePlaylists(among playlists: [CachedPlaylist]) -> [CachedPlaylist] {
        playlists.filter {
            $0.purposeRaw == Purpose.worship.rawValue && ServiceRecordings.isLivePlaylist($0.playlistId)
        }
    }

    /// Each service the team has held and its recording, the latest first
    /// (ServiceRecordings.matches): from the place someone marked, else
    /// from the service's hour by the clock.
    ///
    /// With no service known — signed out, the sheet not read — the
    /// streams the playlists are pinned for, by their own title filters
    /// (`filters`), from their start: there is no hour to count from.
    func places(team: TeamStore, filters: [String]) -> [ServiceRecordingPlace] {
        let all = recordings
        guard !all.isEmpty else { return [] }
        let marks = self.marks
        func place(_ recording: ServiceRecording, _ service: TeamService?, _ start: Int) -> ServiceRecordingPlace {
            let mark = recording.isLive ? nil : marks[recording.id]
            return ServiceRecordingPlace(recording: recording, service: service,
                                         start: mark ?? start, marked: mark != nil)
        }
        let services = team.services.filter { !$0.isRehearsal }
        guard !services.isEmpty else {
            let filters = filters.filter { !$0.isEmpty }
            return all.filter { recording in
                (recording.isLive || (recording.duration ?? 0) >= ServiceRecordings.shortest)
                    && (filters.isEmpty || filters.contains { recording.title.contains($0) })
            }.map { place($0, nil, 0) }
        }
        // Only the services the list reaches back to: each one's 순서 is
        // read for what comes before its first song.
        let reach = (all.last?.startedAt ?? Date()).addingTimeInterval(-ServiceRecordings.earliest)
        let now = Date()
        let byId = Dictionary(services.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let held = services.compactMap { service -> ServiceRecordings.Held? in
            let start = service.start()
            guard start <= now, start >= reach else { return nil }
            let before = team.plan(for: service).prefix { $0.kind != .song }
            return .init(id: service.id, start: start, lead: before.compactMap(\.minutes).reduce(0, +))
        }
        return ServiceRecordings.matches(held, recordings: all, now: now).map {
            place($0.recording, byId[$0.id], $0.start)
        }
    }

    /// Where one video plays from, when it is a service's recording: the
    /// place a row of 예배 실황 would open it at. Nil for any other video.
    func place(ofVideo id: String, team: TeamStore, filters: [String]) -> ServiceRecordingPlace? {
        // A mark is kept only for a recording, so a video without either
        // is settled without reading the team's services.
        guard recordings.contains(where: { $0.id == id }) else { return nil }
        if let found = places(team: team, filters: filters).first(where: { $0.id == id }) { return found }
        // A recording no service claims — another service's stream, or
        // one the sheet does not list: from its mark, if it has one.
        guard let recording = recordings.first(where: { $0.id == id }), !recording.isLive,
              let mark = marks[id] else { return nil }
        return ServiceRecordingPlace(recording: recording, service: nil, start: mark, marked: true)
    }
}
