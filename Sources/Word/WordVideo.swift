//
//  WordVideo.swift
//  SolaPraise
//
//  A 말씀 channel's video as the tab keeps it between drawings, and which
//  of the reader's channels is which.
//
//  WHY A COPY, NOT THE ROW: the week is worked out once when the videos
//  change and kept in the screen's state. A stored row kept that way can
//  be dropped by the next feed's save, and a dropped row's title cannot
//  be read — reading it stops the app (HomeVideos). A copy of the few
//  things shown has nothing to lose.
//

import Foundation
import SwiftData

struct WordVideo: Identifiable, Equatable {
    let id: String
    let title: String
    let channelId: String?
    let channelTitle: String?
    let duration: Int?
    let thumbnailURL: URL?
    let publishedAt: Date?
    let viewCount: Int?
    /// On air now — believed only if checked within the hour, as the
    /// shelf on 오늘 does: a cached 「live」 from this morning must not
    /// still be claiming it at lunchtime.
    let isLive: Bool
    /// Scheduled, not yet begun.
    let isWaiting: Bool
    /// One of the church's streams, as its Live playlist lists them
    /// (ServiceRecordingStore): `publishedAt` is then the moment it
    /// actually went up, which is what says a stream with no day in its
    /// title is the Sunday's service (WordWeek).
    let isStream: Bool

    /// A cached video — with what the church's Live playlist says of it,
    /// where it is one of its streams.
    init(_ video: CachedVideo, stream: ServiceRecording? = nil, now: Date = Date()) {
        id = video.videoId
        title = video.title
        channelId = video.channelId
        channelTitle = video.channelTitle
        duration = stream?.duration.flatMap { $0 > 0 ? $0 : nil } ?? video.durationSeconds
        thumbnailURL = video.thumbnailURL
        publishedAt = stream?.startedAt ?? video.publishedAt
        viewCount = video.viewCount
        isLive = stream?.isLive
            ?? (video.isLiveNow == true && video.liveCheckedAt.map { now.timeIntervalSince($0) < 3600 } == true)
        isWaiting = video.isUpcoming
        isStream = stream != nil
    }

    /// A stream the feed does not hold — it keeps a channel's newest
    /// fifteen, and a day of uploads can push the morning's service out.
    init(_ stream: ServiceRecording) {
        id = stream.id
        title = stream.title
        channelId = nil
        channelTitle = nil
        duration = stream.duration.flatMap { $0 > 0 ? $0 : nil }
        thumbnailURL = stream.thumbnailURL
        publishedAt = stream.startedAt
        viewCount = nil
        isLive = stream.isLive
        isWaiting = false
        isStream = true
    }

    var playable: PlayableVideo {
        PlayableVideo(id: id, title: title, channelTitle: channelTitle, durationSeconds: duration,
                      publishedAt: publishedAt, viewCount: viewCount, channelId: channelId)
    }

    /// 「34:56」, where the length is known.
    var lengthText: String? {
        duration.flatMap { $0 > 0 ? ISO8601Duration.format($0) : nil }
    }
}

enum WordChannels {

    /// The channel the 매일성경 step and the 말씀 tab's days read from.
    ///
    /// The home card first, so a reader who swapped in a different
    /// 매일성경 channel gets theirs; the channel list second, so it still
    /// works for someone who removed the card but kept the channel. One
    /// rule for both screens: they must not disagree about the day's
    /// passage.
    static func qt(cards: [HomeCard], channels: [Channel]) -> String? {
        if let id = cards.first(where: { $0.kind == .channel && $0.title.contains("매일성경") })?.targetId {
            return id
        }
        return channels.first {
            $0.title.contains("매일성경") || $0.title.contains("성서유니온")
        }?.youtubeChannelId
    }

    /// The channel 시편 듣기 reads from, as its sheet's picker left it in
    /// the defaults: a thousand chapters read aloud, and no church's.
    static var psalm: String {
        UserDefaults.standard.string(forKey: "psalm.channelId") ?? DefaultChannels.psalmAudioChannelId
    }
}
