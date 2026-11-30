//
//  TeamAlbums.swift
//  SolaPraise
//
//  The worship teams of the catalog and each one's albums — what the
//  카탈로그 lens's 「팀 앨범」 lays out as cards.
//
//  WHY: the lens showed ten teams where the catalog knows some forty
//  (user, 2026-11-29: 「모든 채널이 보이지는 않는데?」). It read only one
//  of the two ways the catalog knows an album:
//
//    - a channel's own playlists (`Song.albums`) — ten channels were read
//      this way, each track with that team's video of it;
//    - a team's discography (`Song.releases`) — thirty-four teams, each
//      release with its kind (정규, 라이브, EP, 싱글 …) and year, and no
//      video of its own.
//
//  A team known only by its discography — 제이어스, 위러브, 예람워십 —
//  was not there at all. Here both are one list of teams.
//
//  A channel and a discography are the same team when most of what they
//  share is with each other — worked out from the songs, since the
//  catalog names them differently (「F.I.A」, 「피아워십」) and says nowhere
//  that they are one. Within such a team a playlist and a release are the
//  same album when they hold nearly the same songs; then it is one card,
//  the release's name, kind and year with the playlist's videos. Where
//  the catalog has only a few of an album's songs the two do not meet and
//  both stay: two cards for one album, rather than two albums as one.
//
//  Singles are gathered into one card a team: forty-seven cards of one
//  song each would bury the albums.
//
//  Foundation only: Tools/check-team-albums.swift.
//

import Foundation

struct TeamAlbums {

    enum Kind: String, CaseIterable {
        case album, live, ep, covers, compilation, playlist, single

        init(release: String?) {
            switch release?.lowercased() {
            case "live": self = .live
            case "ep": self = .ep
            case "single": self = .single
            case "covers": self = .covers
            case "compilation": self = .compilation
            default: self = .album
            }
        }

        var title: String {
            switch self {
            case .album: return "정규"
            case .live: return "라이브"
            case .ep: return "EP"
            case .covers: return "커버"
            case .compilation: return "모음"
            case .playlist: return "영상 모음"
            case .single: return "싱글"
            }
        }
    }

    struct Track: Equatable {
        /// What stands before the title: the track's number, a single's year.
        let lead: String
        let song: SongCatalog.Song
        /// The team's own video of it where the catalog has one, else
        /// any video of the song.
        let video: String?
    }

    struct Album: Identifiable, Equatable {
        let id: String
        var title: String
        var year: Int?
        var kind: Kind
        var tracks: [Track]

        /// The video whose picture stands for the album.
        var cover: String? { tracks.first { $0.video != nil }?.video }
        var playable: [(title: String, video: String)] {
            tracks.compactMap { track in track.video.map { (track.song.title, $0) } }
        }
    }

    struct Team: Identifiable, Equatable {
        let id: String
        let name: String
        /// Newest first; the singles' card last.
        var albums: [Album]
        /// Different songs on them.
        var songs: Int
    }

    /// The team with most songs first.
    let teams: [Team]

    /// A channel is a discography's team when they share this many songs,
    /// and twice what the channel shares with any other.
    static let fewestShared = 5
    /// A playlist and a release are one album when the songs they share
    /// are this much of the larger of the two.
    static let sameAlbum = 0.6

    init(catalog: SongCatalog) {
        // What a playlist or a release holds, before it is an album.
        typealias RawTrack = (no: Int?, song: SongCatalog.Song, video: String?)
        struct Raw {
            var title: String
            var year: Int?
            var kind: Kind
            /// (track number, song, the video the source gives).
            var tracks: [RawTrack] = []
            var ids: Set<String> { Set(tracks.map(\.song.id)) }
        }
        func inOrder(_ tracks: [RawTrack]) -> [RawTrack] {
            tracks.sorted { a, b in
                let x = a.no ?? Int.max, y = b.no ?? Int.max
                return x != y ? x < y : a.song.title < b.song.title
            }
        }
        var playlists: [String: [String: Raw]] = [:]      // channel → list → album
        var releases: [String: [String: Raw]] = [:]       // discography → album → album
        var listOrder: [String: [String]] = [:], releaseOrder: [String: [String]] = [:]
        for song in catalog.songs {
            for place in song.albums ?? [] where catalog.sources[place.ch] != nil {
                if playlists[place.ch]?[place.list] == nil {
                    playlists[place.ch, default: [:]][place.list] = Raw(title: place.title, year: place.year, kind: .playlist)
                    listOrder[place.ch, default: []].append(place.list)
                }
                playlists[place.ch]?[place.list]?.tracks.append((place.track, song, place.video))
            }
            for release in song.releases ?? [] where catalog.sources[release.src]?.kind == "discography" {
                let key = "\(release.album)|\(release.year ?? 0)"
                if releases[release.src]?[key] == nil {
                    releases[release.src, default: [:]][key] = Raw(title: release.album, year: release.year,
                                                                   kind: Kind(release: release.kind))
                    releaseOrder[release.src, default: []].append(key)
                }
                releases[release.src]?[key]?.tracks.append((release.no, song, nil))
            }
        }

        // Which channel is which discography's team.
        func songs(_ albums: [String: Raw]?) -> Set<String> {
            var out: Set<String> = []
            for album in (albums ?? [:]).values { out.formUnion(album.ids) }
            return out
        }
        let ofChannel = playlists.mapValues { songs($0) }, ofDiscography = releases.mapValues { songs($0) }
        var candidates: [(channel: String, discography: String, shared: Int)] = []
        for (channel, mine) in ofChannel {
            let shared = ofDiscography.map { (id: $0.key, n: mine.intersection($0.value).count) }
                .sorted { $0.n != $1.n ? $0.n > $1.n : $0.id < $1.id }
            guard let best = shared.first, best.n >= Self.fewestShared,
                  shared.count < 2 || best.n >= 2 * shared[1].n else { continue }
            candidates.append((channel, best.id, best.n))
        }
        var channelOf: [String: String] = [:]             // discography → its channel
        for pair in candidates.sorted(by: { $0.shared != $1.shared ? $0.shared > $1.shared : $0.channel < $1.channel })
        where channelOf[pair.discography] == nil {
            channelOf[pair.discography] = pair.channel
        }
        let paired = Set(channelOf.values)

        /// A raw album as the lens shows it: tracks in order, each with a
        /// video — the source's, the team's own, any.
        func album(_ id: String, _ raw: Raw, channel: String?, videos: [String: String] = [:]) -> Album {
            var seen: Set<String> = []
            let tracks = inOrder(raw.tracks).compactMap { track -> Track? in
                guard seen.insert(track.song.id).inserted else { return nil }
                let own = (track.song.sung ?? []).first { $0.ch == channel }?.video
                return Track(lead: track.no.map(String.init) ?? "–", song: track.song,
                             video: track.video ?? videos[track.song.id] ?? own ?? catalog.video(track.song))
            }
            return Album(id: id, title: raw.title, year: raw.year, kind: raw.kind, tracks: tracks)
        }

        func team(id: String, name: String, channel: String?, discography: String?) -> Team {
            var lists = channel.flatMap { playlists[$0] } ?? [:]
            var albums: [Album] = []
            var singles: [(year: Int?, raw: Raw)] = []
            for key in discography.flatMap({ releaseOrder[$0] }) ?? [] {
                guard let discography, var raw = releases[discography]?[key] else { continue }
                // The playlist that is this release, if one is.
                let mine = raw.ids
                var match: (list: String, shared: Int)?
                for (list, other) in lists {
                    let theirs = other.ids
                    let shared = mine.intersection(theirs).count
                    guard shared > 0, Double(shared) >= Self.sameAlbum * Double(max(theirs.count, mine.count)) else { continue }
                    if match == nil || shared > match!.shared || (shared == match!.shared && list < match!.list) {
                        match = (list, shared)
                    }
                }
                if let match, let list = lists.removeValue(forKey: match.list) {
                    var videos: [String: String] = [:]
                    for track in list.tracks { if let video = track.video { videos[track.song.id] = video } }
                    // The playlist's songs the release does not list come after its own.
                    for track in inOrder(list.tracks) where !mine.contains(track.song.id) {
                        raw.tracks.append((no: nil, song: track.song, video: track.video))
                    }
                    raw.year = raw.year ?? list.year
                    albums.append(album(match.list, raw, channel: channel, videos: videos))
                } else if raw.kind == .single {
                    singles.append((raw.year, raw))
                } else {
                    albums.append(album("\(discography)/\(key)", raw, channel: channel))
                }
            }
            for key in channel.flatMap({ listOrder[$0] }) ?? [] {
                if let raw = lists[key] { albums.append(album(key, raw, channel: channel)) }
            }
            albums.sort { a, b in (a.year ?? 0) != (b.year ?? 0) ? (a.year ?? 0) > (b.year ?? 0) : a.title < b.title }
            if !singles.isEmpty {
                // One card for the singles, the newest first, each by its year.
                var seen: Set<String> = []
                var tracks: [Track] = []
                for single in singles.sorted(by: { ($0.year ?? 0) > ($1.year ?? 0) }) {
                    for track in album("", single.raw, channel: channel).tracks where seen.insert(track.song.id).inserted {
                        tracks.append(Track(lead: single.year.map(String.init) ?? "–", song: track.song, video: track.video))
                    }
                }
                albums.append(Album(id: "\(id)/singles", title: "싱글", year: singles.compactMap(\.year).max(),
                                    kind: .single, tracks: tracks))
            }
            var all: Set<String> = []
            for album in albums { all.formUnion(album.tracks.map(\.song.id)) }
            return Team(id: id, name: name, albums: albums, songs: all.count)
        }

        var teams: [Team] = []
        for discography in releases.keys {
            guard let source = catalog.sources[discography] else { continue }
            teams.append(team(id: discography, name: source.short ?? source.name,
                              channel: channelOf[discography], discography: discography))
        }
        for channel in playlists.keys where !paired.contains(channel) {
            guard let source = catalog.sources[channel] else { continue }
            teams.append(team(id: channel, name: source.short ?? source.name, channel: channel, discography: nil))
        }
        self.teams = teams.filter { !$0.albums.isEmpty }
            .sorted { $0.songs != $1.songs ? $0.songs > $1.songs : $0.id < $1.id }
    }
}
