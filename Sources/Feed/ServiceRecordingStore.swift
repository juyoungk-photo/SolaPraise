//
//  ServiceRecordingStore.swift
//  SolaPraise
//
//  The church's recent streams, each with the hour it went up — what
//  ServiceRecordings matches the team's services to — read from the
//  「Live」 playlists pinned to 찬양 and kept on the device.
//
//  WHY A LIST OF ITS OWN: the feed has these videos only as far back as a
//  channel's last fifteen uploads — two Sundays, between the weekday
//  services — and without the hour a stream went up, which is the one
//  thing that says which service it is. A page of the Live playlist is
//  six weeks of services for one unit, and a stream's hour and length
//  never change once it is over: each is asked for once.
//
//  What a reading costs: one unit for the playlist's newest page, and one
//  more only when it holds a stream not yet known or still on air. Read
//  when 「CCC 예배」 is opened, an hour apart at the most.
//

import Foundation

@MainActor
final class ServiceRecordingStore: ObservableObject {
    static let shared = ServiceRecordingStore()

    /// The streams, newest first.
    @Published private(set) var recordings: [ServiceRecording] = []
    /// Where the 찬양 begins in a recording, by video, as someone on this
    /// device marked it in the player (「여기부터」). Seconds.
    @Published private(set) var marks: [String: Int] = [:]

    private static let key = "worship.recordings.v1"
    private static let marksKey = "worship.recordings.marks"
    private static let readKey = "worship.recordings.read"
    /// No oftener than this, however often the lens is opened.
    private static let interval: TimeInterval = 3600

    private var isReading = false
    /// The playlists the kept list was read from, and when.
    private var read: (playlists: [String], at: Date)?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let kept = try? JSONDecoder().decode([ServiceRecording].self, from: data) {
            recordings = kept
        }
        marks = UserDefaults.standard.dictionary(forKey: Self.marksKey) as? [String: Int] ?? [:]
        if let at = UserDefaults.standard.object(forKey: Self.readKey) as? Date,
           let lists = UserDefaults.standard.stringArray(forKey: Self.readKey + ".lists") {
            read = (lists, at)
        }
        #if DEBUG
        if let seeded = DebugHarness.wordRecording {
            recordings = [ServiceRecording(id: seeded.id, title: "[2부예배] 방송", thumbnail: nil,
                                           startedAt: seeded.startedAt, duration: 6082)]
        }
        #endif
    }

    /// Reads the playlists' newest streams, if the kept list is an hour
    /// old, was read from other playlists, or `force` (a pull to refresh).
    /// A reading that fails leaves what was kept.
    func refresh(playlists: [String], client: YouTubeAPIClient, force: Bool = false) async {
        let lists = playlists.sorted()
        guard !lists.isEmpty else {
            if !recordings.isEmpty { recordings = []; save(lists: []) }
            return
        }
        if !force, let read, read.playlists == lists, Date().timeIntervalSince(read.at) < Self.interval { return }
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }

        var titles: [String: String] = [:]
        var order: [String] = []
        var complete = true
        for id in lists {
            guard let items = try? await client.recentPlaylistItems(playlistId: id, pages: 1) else {
                complete = false
                continue
            }
            for item in items where !item.isUnavailable {
                guard let video = item.videoId, titles[video] == nil else { continue }
                titles[video] = item.title
                order.append(video)
            }
        }
        guard !order.isEmpty else { return }

        var known = Dictionary(recordings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A title is typed after the service: the playlist's is the newest.
        for (id, title) in titles { known[id]?.title = title }
        // Asked for: a stream not seen before, and one that was on air.
        let asked = order.filter { known[$0]?.isSettled != true }
        if !asked.isEmpty {
            if let details = try? await client.videos(ids: asked) {
                for video in details {
                    // No hour yet: scheduled, not begun. Asked again next time.
                    guard let startedAt = video.liveStreamingDetails?.actualStartTime else { continue }
                    known[video.id] = ServiceRecording(
                        id: video.id,
                        title: video.snippet?.title ?? titles[video.id] ?? "예배",
                        thumbnail: video.snippet?.thumbnails?.best?.absoluteString,
                        startedAt: startedAt,
                        duration: video.durationSeconds,
                        isLive: video.isLiveNow)
                }
            } else {
                complete = false
            }
        }
        // What the playlists no longer list goes — only on a whole reading.
        let listed = Set(order)
        recordings = known.values
            .filter { !complete || listed.contains($0.id) }
            .sorted { $0.startedAt > $1.startedAt }
        save(lists: complete ? lists : nil)
        #if DEBUG
        print("[SolaPraise] service recordings: \(recordings.count) of \(order.count) listed, \(asked.count) asked\(complete ? "" : ", INCOMPLETE")")
        #endif
    }

    /// 「여기부터」 pressed on a recording: where its 찬양 begins, kept for
    /// the next time it is opened here. Nil takes the mark off. A video
    /// that is no recording of these is not kept.
    func mark(_ seconds: Int?, video: String) {
        guard recordings.contains(where: { $0.id == video }) else { return }
        marks[video] = seconds.flatMap { $0 > 0 ? $0 : nil }
        UserDefaults.standard.set(marks, forKey: Self.marksKey)
    }

    private func save(lists: [String]?) {
        if let data = try? JSONEncoder().encode(recordings) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
        // An incomplete reading is not counted as one: it is tried again.
        guard let lists else { return }
        read = (lists, Date())
        UserDefaults.standard.set(read?.at, forKey: Self.readKey)
        UserDefaults.standard.set(lists, forKey: Self.readKey + ".lists")
    }
}
