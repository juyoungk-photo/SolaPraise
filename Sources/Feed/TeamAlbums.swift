//
//  TeamAlbums.swift
//  SolaPraise
//
//  The worship teams of the catalog, each one's songs and its albums —
//  what the 카탈로그 lens's 「워십팀」 (「팀 앨범」 it was) lays out.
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
//  And a team's songs are more than its albums (user, 2026-11-29: 「팀룩
//  워십에 1이라고 나오는데 … 그 채널에 찬양곡이 분명히 엄청 많을 것
//  같은데?」 — one card of six singles, where its channel has videos of a
//  hundred catalog songs, the one sung that week among them). So a team
//  has `all`: every song its channel has a video of (the catalog's videos,
//  VideoIndex) and every song on its albums, newest first. The lens shows
//  those; the albums are a way of narrowing them.
//
//  A channel of the videos is a team's when their names say so (「제이어스
//  J-US」, 「제이어스」), else when most of what it shares is with that team
//  — as a playlist channel and a discography are paired. A channel that
//  is no team's is a team of its own, with songs and no albums.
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
        /// Every song of the team's — what its channel has a video of and
        /// what its albums hold — newest first, each led by the year of
        /// the team's newest video of it, or of its album.
        var all: [Track]
        /// Different songs: `all`'s.
        var songs: Int

        var playable: [(title: String, video: String)] {
            all.compactMap { track in track.video.map { (track.song.title, $0) } }
        }

        /// What its albums are called beside its songs, and how many:
        /// 「앨범 3」 — or, of a team that has released singles alone,
        /// 「싱글 12」, the songs it released so. The singles stand as one
        /// card, and 「앨범 1」 over a card named 「싱글」 read as one
        /// album of that name (user, 2026-11-30: 「앨범에 싱글 1개가
        /// 있네. 무슨 앨범?」).
        var albumsLabel: (name: String, count: Int) {
            if albums.allSatisfy({ $0.kind == .single }), let singles = albums.first {
                return ("싱글", singles.tracks.count)
            }
            return ("앨범", albums.count)
        }
    }

    /// The team with most songs first.
    let teams: [Team]

    /// A channel is a discography's team when they share this many songs,
    /// and twice what the channel shares with any other.
    static let fewestShared = 5
    /// A playlist and a release are one album when the songs they share
    /// are this much of the larger of the two.
    static let sameAlbum = 0.6

    /// A team's name and a channel's as one compares them: letters and
    /// digits, small. 「아가파오 워십」 is 「아가파오워십」.
    static func nameKey(_ name: String) -> String {
        String(String.UnicodeScalarView(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// Whether a channel's name is a team's: the same, or one holding
    /// the other — 「WECCLESIA 위클레시아」 and 「위클레시아」 — when the
    /// shorter is a name and not a word of one.
    static func sameName(_ a: String, _ b: String) -> Bool {
        let x = nameKey(a), y = nameKey(b)
        guard min(x.count, y.count) >= 3 else { return false }
        return x == y || x.contains(y) || y.contains(x)
    }

    /// `videos`: the catalog's videos, for the songs a team's channel
    /// sings that are on no album of its.
    init(catalog: SongCatalog, videos index: VideoIndex? = nil) {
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

        // What each channel of the catalog's videos sings: per song, its
        // newest video of it. A song's videos come newest first.
        typealias Sung = (song: SongCatalog.Song, video: String, day: Date?)
        var sungBy: [String: [Sung]] = [:]                // YouTube channel → its songs
        var channelName: [String: String] = [:]
        if let index {
            for song in catalog.songs {
                var seen: Set<String> = []
                for id in song.videos ?? [] {
                    guard let video = index.video(id), seen.insert(video.channelId).inserted else { continue }
                    sungBy[video.channelId, default: []].append((song, id, video.published))
                    channelName[video.channelId] = video.channel
                }
            }
        }
        // Whose each of those channels is: a team's by name, else by the
        // songs they share. A team is a discography, or a playlist channel
        // that is no discography's.
        var teamNames: [(team: String, names: [String])] = []
        var teamSongs: [String: Set<String>] = [:]
        for discography in releases.keys.sorted() {
            guard let source = catalog.sources[discography] else { continue }
            let channel = channelOf[discography].flatMap { catalog.sources[$0]?.name }
            teamNames.append((discography, [source.name, source.short, channel].compactMap { $0 }))
            teamSongs[discography] = (ofDiscography[discography] ?? []).union(channelOf[discography].flatMap { ofChannel[$0] } ?? [])
        }
        for channel in playlists.keys.sorted() where !paired.contains(channel) {
            guard let source = catalog.sources[channel] else { continue }
            teamNames.append((channel, [source.name, source.short].compactMap { $0 }))
            teamSongs[channel] = ofChannel[channel] ?? []
        }
        var videosOf: [String: String] = [:]              // team → YouTube channel
        var taken: Set<String> = []
        for (channel, name) in channelName.sorted(by: { $0.key < $1.key }) {
            let named = teamNames.filter { team in videosOf[team.team] == nil && team.names.contains { Self.sameName($0, name) } }
            if named.count == 1 { videosOf[named[0].team] = channel; taken.insert(channel) }
        }
        var shared: [(channel: String, team: String, n: Int)] = []
        for (channel, sung) in sungBy where !taken.contains(channel) {
            let mine = Set(sung.map(\.song.id))
            var with: [(id: String, n: Int)] = []
            for (team, theirs) in teamSongs where videosOf[team] == nil {
                with.append((id: team, n: mine.intersection(theirs).count))
            }
            with.sort { a, b in a.n != b.n ? a.n > b.n : a.id < b.id }
            guard let best = with.first, best.n >= Self.fewestShared, with.count < 2 || best.n >= 2 * with[1].n else { continue }
            shared.append((channel, best.id, best.n))
        }
        for pair in shared.sorted(by: { $0.n != $1.n ? $0.n > $1.n : $0.channel < $1.channel })
        where videosOf[pair.team] == nil && !taken.contains(pair.channel) {
            videosOf[pair.team] = pair.channel; taken.insert(pair.channel)
        }

        /// Every song of a team's, newest first: its channel's, then what
        /// only its albums have.
        let gregorian = Calendar(identifier: .gregorian)
        func everySong(sung: [Sung], albums: [Album]) -> [Track] {
            var rows: [(day: Double, track: Track)] = []
            var seen: Set<String> = []
            for item in sung where seen.insert(item.song.id).inserted {
                let year = item.day.map { gregorian.component(.year, from: $0) }
                rows.append((item.day?.timeIntervalSince1970 ?? 0,
                             Track(lead: year.map(String.init) ?? "–", song: item.song, video: item.video)))
            }
            for album in albums {
                // An album's year, as a day of it: the first, so a video of
                // that year comes before it.
                let day = album.year.flatMap { DateComponents(calendar: gregorian, year: $0).date }
                for track in album.tracks where seen.insert(track.song.id).inserted {
                    // The singles' card leads each track with its own year.
                    let year = album.kind == .single ? Int(track.lead) : album.year
                    let at = album.kind == .single
                        ? year.flatMap { DateComponents(calendar: gregorian, year: $0).date } : day
                    rows.append((at?.timeIntervalSince1970 ?? 0,
                                 Track(lead: year.map(String.init) ?? "–", song: track.song, video: track.video)))
                }
            }
            return rows.sorted { $0.day != $1.day ? $0.day > $1.day : $0.track.song.title < $1.track.song.title }.map(\.track)
        }

        /// A raw album as the lens shows it: tracks in order, each with a
        /// video — the source's, the team's own, any.
        func album(_ id: String, _ raw: Raw, channel: String?, videos: [String: String] = [:],
                   ownVideos: [String: String] = [:]) -> Album {
            var seen: Set<String> = []
            let tracks = inOrder(raw.tracks).compactMap { track -> Track? in
                guard seen.insert(track.song.id).inserted else { return nil }
                let own = (track.song.sung ?? []).first { $0.ch == channel }?.video
                return Track(lead: track.no.map(String.init) ?? "–", song: track.song,
                             video: track.video ?? videos[track.song.id] ?? ownVideos[track.song.id] ?? own
                                ?? catalog.video(track.song))
            }
            return Album(id: id, title: raw.title, year: raw.year, kind: raw.kind, tracks: tracks)
        }

        func team(id: String, name: String, channel: String?, discography: String?) -> Team {
            let sung = videosOf[id].flatMap { sungBy[$0] } ?? []
            // The team's own video of a song, for an album's track that
            // comes with none.
            let own = Dictionary(sung.map { ($0.song.id, $0.video) }, uniquingKeysWith: { a, _ in a })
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
                    albums.append(album(match.list, raw, channel: channel, videos: videos, ownVideos: own))
                } else if raw.kind == .single {
                    singles.append((raw.year, raw))
                } else {
                    albums.append(album("\(discography)/\(key)", raw, channel: channel, ownVideos: own))
                }
            }
            for key in channel.flatMap({ listOrder[$0] }) ?? [] {
                if let raw = lists[key] { albums.append(album(key, raw, channel: channel, ownVideos: own)) }
            }
            albums.sort { a, b in (a.year ?? 0) != (b.year ?? 0) ? (a.year ?? 0) > (b.year ?? 0) : a.title < b.title }
            if !singles.isEmpty {
                // One card for the singles, the newest first, each by its year.
                var seen: Set<String> = []
                var tracks: [Track] = []
                for single in singles.sorted(by: { ($0.year ?? 0) > ($1.year ?? 0) }) {
                    for track in album("", single.raw, channel: channel, ownVideos: own).tracks where seen.insert(track.song.id).inserted {
                        tracks.append(Track(lead: single.year.map(String.init) ?? "–", song: track.song, video: track.video))
                    }
                }
                albums.append(Album(id: "\(id)/singles", title: "싱글로 낸 곡", year: singles.compactMap(\.year).max(),
                                    kind: .single, tracks: tracks))
            }
            let all = everySong(sung: sung, albums: albums)
            return Team(id: id, name: name, albums: albums, all: all, songs: all.count)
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
        // A channel of the videos that is no team's: its songs, no albums.
        for (channel, sung) in sungBy.sorted(by: { $0.key < $1.key }) where !taken.contains(channel) {
            let all = everySong(sung: sung, albums: [])
            teams.append(Team(id: channel, name: channelName[channel] ?? channel, albums: [], all: all, songs: all.count))
        }
        self.teams = teams.filter { !$0.all.isEmpty }
            .sorted { $0.songs != $1.songs ? $0.songs > $1.songs : $0.id < $1.id }
    }
}
