//
//  VideoIndex.swift
//  SolaPraise
//
//  The catalog's videos: the songs the app's worship channels have
//  uploaded and the videos of each, read once on the Mac that builds the
//  catalog (Tools/build-video-index.sh) instead of by each device.
//
//  WHY: the 찬양 tab's songs were whatever this device had read — fifteen
//  uploads a channel signed out, two hundred signed in — so a lens showed a
//  different, thinner shelf on every device, and reading deeper cost each
//  device quota from the one allowance the app shares. With the videos in
//  the catalog the channels' whole history is the same everywhere and
//  costs a device nothing; the device reads only what was uploaded since.
//
//  PART OF THE CATALOG (user, 2026-11-26): the videos are one of the
//  things the catalog tracks about a song, kept up the way the catalog is
//  — not a file beside it with its own life. They are the last key of
//  Resources/song-catalog.json, 「videos」, and each catalog song has the
//  ids of its own (SongCatalog.Song.videos). So they are shown whatever
//  channels a device has: a channel taken off leaves 최신, which is this
//  device's own reading of its channels, and not the songs' pages.
//
//  A video here is a link and what to show of it — id, title, channel,
//  day, length. A song is what the app's own reading made of those titles
//  (SongIndex.build, run where the catalog is made): reading thousands of
//  titles is seconds, too long to do on a device each time its index is
//  built, so a device only joins these songs to its own
//  (VideoIndexSongs.swift). Most are a catalog song's, named by its id;
//  the rest are songs two channels sing that no book or album has.
//
//  Foundation only, and without SongCatalog: Tools/check-video-index.swift
//  runs it.
//

import Foundation

struct VideoIndex {

    struct Video: Equatable {
        let id: String
        let title: String
        let channelId: String
        let channel: String
        /// Noon UTC of the day it was published: the index keeps the day.
        let published: Date?
        let seconds: Int
        /// A backing track of its song — MR, 연주 (FeedFilter.isBackingTrack,
        /// said where the videos were read). A song's sung videos come
        /// before these in the catalog.
        var backing = false

        var thumbnail: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }
    }

    /// A song the channels sing, as SongIndex read it from their titles.
    struct Song: Equatable {
        /// SongIndex.identity of its title: what makes two spellings one song.
        let id: String
        let title: String
        /// A 새찬송가 number a title gives.
        let hymn: Int?
        /// The key a title states, as SongKey names it.
        let key: String?
        /// Themes read from the title.
        let themes: [String]
        /// Its videos, newest first: places in `videos`.
        let videos: [Int]
        /// The catalog song it is, by id — nil for a song two channels
        /// sing that the catalog has under no one title.
        let catalog: String?
    }

    /// The day the videos were read to songs, as written (2026-11-24).
    let made: String
    let videos: [Video]
    let songs: [Song]

    /// The version this build reads; a newer file is left unread rather
    /// than half understood.
    static let version = 1

    /// The catalog's key for the videos, and how the file reads just
    /// before them: the builder writes them last
    /// (build-song-catalog.py attach_videos), so they are found from the
    /// end without reading the megabytes of songs before them. No string
    /// in the file can hold this — a quote inside one is escaped.
    static let key = "videos"
    private static let opening = Data(#","videos":{"#.utf8)

    /// The videos' own JSON out of a catalog's, and whether it was found
    /// at the end of the file — the quick way, which a build checks it
    /// can take (build-video-index --verify). nil for a catalog without.
    static func section(ofCatalog data: Data) -> (json: Data, atEnd: Bool)? {
        if let json = tail(ofCatalog: data), (try? JSONSerialization.jsonObject(with: json)) is [String: Any] {
            return (json, true)
        }
        // Written some other way — another key after them, spacing: the
        // whole file, read once.
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let section = root[key] as? [String: Any],
              let json = try? JSONSerialization.data(withJSONObject: section) else { return nil }
        return (json, false)
    }

    /// What stands at the end of a catalog's file where the videos are
    /// written: from their own brace to the one before the catalog's. Not
    /// yet known to be the videos, or JSON at all.
    private static func tail(ofCatalog data: Data) -> Data? {
        guard let found = data.range(of: opening, options: .backwards),
              let close = data.lastIndex(of: UInt8(ascii: "}")), close > found.upperBound else { return nil }
        return data.subdata(in: (found.upperBound - 1)..<close)
    }

    /// The videos of a catalog, from the catalog file's bytes. The end of
    /// the file is read as the videos straight away — once, not once to
    /// see that it is JSON and again to read it (0.4 s of a launch) — and
    /// only a file written some other way is searched whole.
    init(catalog data: Data) throws {
        if let json = Self.tail(ofCatalog: data), let read = try? VideoIndex(data: json) {
            self = read
            return
        }
        guard let section = Self.section(ofCatalog: data), !section.atEnd else { throw CocoaError(.fileReadCorruptFile) }
        try self.init(data: section.json)
    }

    /// - Throws: when the JSON is not the videos of this version. A row
    ///   that is not a video is skipped: one bad line is not a missing list.
    init(data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["version"] as? Int == Self.version,
              let channels = root["channels"] as? [[Any]],
              let rows = root["videos"] as? [[Any]],
              let songRows = root["songs"] as? [[Any]] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        made = root["made"] as? String ?? ""
        let listed: [(id: String, title: String)?] = channels.map { pair in
            guard pair.count >= 2, let id = pair[0] as? String, let title = pair[1] as? String else { return nil }
            return (id, title)
        }
        // A song names its videos by their place in the file, so a row
        // that is not a video keeps its place and is left out of the songs.
        var seen = Set<String>()
        var read: [Video] = []
        var place: [Int?] = []
        read.reserveCapacity(rows.count)
        place.reserveCapacity(rows.count)
        for row in rows {
            guard row.count >= 5,
                  let id = row[0] as? String, !id.isEmpty,
                  let title = row[1] as? String, !title.isEmpty,
                  let at = row[2] as? Int, listed.indices.contains(at), let channel = listed[at],
                  let day = row[3] as? String,
                  let seconds = row[4] as? Int, seconds > 0,
                  seen.insert(id).inserted else { place.append(nil); continue }
            place.append(read.count)
            read.append(Video(id: id, title: title, channelId: channel.id, channel: channel.title,
                              published: Self.date(day), seconds: seconds,
                              backing: row.count > 5 && (row[5] as? Int) == 1))
        }
        videos = read
        byId = Dictionary(read.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })

        var ids = Set<String>()
        var sung: [Song] = []
        sung.reserveCapacity(songRows.count)
        for row in songRows {
            guard row.count >= 6,
                  let id = row[0] as? String, !id.isEmpty,
                  let title = row[1] as? String, !title.isEmpty,
                  let hymn = row[2] as? Int,
                  let key = row[3] as? String,
                  let themes = row[4] as? [String],
                  let places = row[5] as? [Int] else { continue }
            let of = places.compactMap { place.indices.contains($0) ? place[$0] : nil }
            guard !of.isEmpty, ids.insert(id).inserted else { continue }
            // The catalog song, where the row names one (rows written
            // before the videos were the catalog's have six fields).
            let catalog = row.count > 6 ? (row[6] as? String).flatMap { $0.isEmpty ? nil : $0 } : nil
            sung.append(Song(id: id, title: title, hymn: hymn > 0 ? hymn : nil, key: key.isEmpty ? nil : key,
                             themes: themes, videos: of, catalog: catalog))
        }
        songs = sung
    }

    private let byId: [String: Int]

    /// A video of the catalog's by its id: whose it is and when.
    func video(_ id: String) -> Video? {
        byId[id].map { videos[$0] }
    }

    /// The catalog's file (SongCatalog.resource): the videos are in it.
    static let resource = "song-catalog"

    /// The videos of the catalog built into this app, or nil in a build
    /// made without one — or with one whose videos were never read.
    static let bundled: VideoIndex? = {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return try? VideoIndex(catalog: data)
    }()

    /// Reads the bundled videos off the main thread, so the first tab that
    /// asks for them does not wait on the file.
    static func warm() {
        Task.detached(priority: .utility) { _ = bundled }
    }

    /// Whether one of the catalog's videos joins what a device has read:
    /// one it has not read itself — the device's own copy has what the
    /// catalog does not (a description, a title chosen by hand), and is
    /// read where the device's videos are. Whatever channels the device
    /// has (user, 2026-11-26): the catalog is the songs there are, not the
    /// channels someone follows.
    func joins(_ video: Video, besides have: Set<String>) -> Bool {
        !have.contains(video.id)
    }

    /// 「2026-11-24」 as noon UTC of that day — by arithmetic, not a
    /// formatter: there are thousands, read before the tab draws.
    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d), y > 1970 else { return nil }
        // Days from 1970-01-01 (Howard Hinnant's days_from_civil).
        let year = m <= 2 ? y - 1 : y
        let era = year / 400
        let yoe = year - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        return Date(timeIntervalSince1970: Double(days) * 86400 + 43200)
    }
}
