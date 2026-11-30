//
//  WordChannelView.swift
//  SolaPraise
//
//  One 말씀 channel's own page: its newest videos and its playlists — what
//  used to be a block of the 말씀 tab, four videos to a channel, one block
//  under another. The tab is the week now (WordWeek); a channel is on its
//  shelf, and this is where its tile leads.
//
//  A service's recording opened from here begins where the service does,
//  not at the broadcast test before it — the same place the 찬양 tab's
//  예배 실황 row opens it at (ServiceRecordingPlaces).
//

import SwiftUI
import SwiftData

struct WordChannelView: View {
    let channel: Channel

    /// Acted on, not drawn — see Unobserved.
    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: GoogleAuthManager
    /// For clients only — see Unobserved.
    @Environment(\.quotaLedger) private var quota: QuotaLedger!
    @EnvironmentObject private var team: TeamStore
    @ObservedObject private var recordings = ServiceRecordingStore.shared

    @Query(sort: [SortDescriptor(\CachedPlaylist.title)])
    private var allPlaylists: [CachedPlaylist]

    @State private var kept = HomeVideos.Kept()
    @State private var videosChanged = 0
    @State private var isLoadingPlaylist = false
    @State private var playlistError: String?

    /// As many as a page of the channel's feed: the newest, not its
    /// history — 공동체성경읽기 keeps a thousand chapters read aloud.
    private static let shown = 24

    private var videos: [CachedVideo] {
        _ = videosChanged
        return Array(kept.videos(ofChannel: channel.youtubeChannelId, in: modelContext).prefix(Self.shown))
    }

    var body: some View {
        let videos = videos
        ScrollView {
            // A plain stack around the one grid (a lazy list in a lazy
            // list hung the app once — SongCardRow).
            VStack(alignment: .leading, spacing: 16) {
                if videos.isEmpty {
                    Text("이 채널의 영상을 아직 받지 못했습니다. 말씀 탭을 당기면 다시 받아 옵니다.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
                ChannelSection(
                    channel: channel,
                    videos: videos,
                    playlists: allPlaylists.filter { $0.channelId == channel.youtubeChannelId },
                    onSelect: { video in play(video, in: videos) },
                    onSelectPlaylist: { playlist in Task { await playPlaylist(playlist) } },
                    onPinChanged: { try? modelContext.save() }
                )
                if isLoadingPlaylist {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("불러오는 중…").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
                if let playlistError {
                    Text(playlistError).font(.caption).foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .navigationTitle(channel.shortTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(HomeVideos.saved) {
            if kept.letGoOfChanged(in: modelContext) { videosChanged &+= 1 }
        }
    }

    /// The video chosen, and the others shown after it. A service's
    /// recording begins at the service (ServiceRecordingPlaces).
    private func play(_ video: CachedVideo, in section: [CachedVideo]) {
        let filters = ServiceRecordingStore.livePlaylists(among: allPlaylists).compactMap(\.titleFilter)
        let queue = section.map { cached -> PlayableVideo in
            var playable = PlayableVideo(cached: cached)
            if let place = recordings.place(ofVideo: cached.videoId, team: team, filters: filters),
               place.start > 0, !place.recording.isLive {
                playable.start = place.start
            }
            return playable
        }
        let start = queue.firstIndex { $0.id == video.videoId } ?? 0
        host.play(queue: queue, startIndex: start, purpose: .word)
    }

    /// Loads a channel playlist and starts playing it.
    private func playPlaylist(_ playlist: CachedPlaylist) async {
        guard auth.canReadYouTube else {
            playlistError = "플레이리스트를 재생하려면 Google 로그인이 필요합니다."
            return
        }
        isLoadingPlaylist = true
        playlistError = nil
        defer { isLoadingPlaylist = false }

        let client = AppServices.client(auth: auth, quota: quota)
        do {
            let items = try await client.playlistItems(playlistId: playlist.playlistId)
            let queue = items.compactMap { item -> PlayableVideo? in
                guard !item.isUnavailable else { return nil }
                return PlayableVideo(item: item)
            }
            guard !queue.isEmpty else {
                playlistError = "\(playlist.title): 재생할 수 있는 영상이 없습니다."
                return
            }
            host.play(queue: queue, startIndex: 0, purpose: .word, curated: true,
                      source: playlist.titleFilter == nil ? .init(playlistId: playlist.playlistId, title: playlist.title) : nil)
        } catch {
            playlistError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
