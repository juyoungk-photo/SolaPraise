//
//  collect-album-tracks.swift
//  SolaPraise
//
//  The albums and song collections of the worship channels the team
//  follows, track by track, with the song each video is of — for the song
//  catalog (Tools/build-song-catalog.py): which team sang a song, on which
//  album, beside which songs.
//
//  WHY: the catalog began with the charts collected for the chord reader,
//  which say nothing of who sings what. The channels' own playlists do:
//  an album is a team's set of songs, and a song on two teams' albums is
//  one the church sings widely.
//
//  A channel's playlists are read with the app's own YouTube key (one unit
//  a page); a playlist that is practice tracks, subtitles, Shorts or talk
//  is not read at all. Each video's song is read as the app reads a
//  video's title (PlanSongTitle.split), and its length kept so a
//  full-length set is not taken for a song.
//
//  Input: a TSV of `channelId<TAB>channel title`, one channel a line.
//  Output: one JSON line a playlist. Neither is in the repository: the
//  channels are the team's choice, and the output names songs.
//
//  The key is read from YOUTUBE_API_KEY, else from Secrets.xcconfig.
//
//  Run (from the repository root):
//      swiftc -O -o /tmp/collect-albums \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Tools/collect-album-tracks.swift
//      /tmp/collect-albums channels.tsv > albums.jsonl
//
//  Weekly, a little at a time (the app shares the key, so a run is kept
//  small). With a state file — playlist → item count and etag, channel →
//  newest upload — only a playlist that changed is read again; the others'
//  lines are carried over from the previous output as they were. A first
//  run with no state carries over a playlist whose count and title match.
//  With --uploads, each channel's uploads (its UU… list) are read newest
//  first, down to an upload already seen or --upload-pages pages, one JSON
//  line a new video — `songs` read as an album's track is, by the same
//  split, skip rule and length rule — appended to that file. The catalog
//  builder reads it (build-song-catalog.py: each upload a one-track
//  mention), so what is put there reaches the catalog: every upload of
//  every channel is kept apart, for the catalog's videos (--uploads-only,
//  below). Every request is counted; at --max-units
//  the run stops, keeps what it had and leaves the rest for next time.
//
//      /tmp/collect-albums channels.tsv --previous albums.jsonl --out albums.jsonl \
//          --state albums-state.json --uploads uploads.jsonl [--max-units 1000] [--upload-pages 4]
//
//  With --uploads-only, a channel's playlists are not read at all — for
//  the catalog's videos (Tools/build-video-index.sh), whose channels are more
//  than the ones read for albums, and need every upload once
//  (--upload-pages 100) rather than every playlist:
//
//      /tmp/collect-albums worship-channels.tsv --uploads-only --state albums-state.json \
//          --uploads uploads.jsonl [--max-units 1000] [--upload-pages 4]
//
//  Write with --out, not `>`, when it is also --previous: the shell would
//  empty the file before it is read. With no previous output, a run
//  stopped at the cap exits 3 and replaces neither --out nor the state.
//  The first run's --upload-pages is as far back as uploads go: later
//  runs stop at what it read.
//
//  Not a check: it reads the network.
//

import Foundation

@main
enum CollectAlbumTracks {

    static let bundleId = "com.juyoungkim.solapraise"

    /// Playlists not read at all: practice tracks, subtitled copies,
    /// Shorts, talk, sermons — songs again, or no songs. An upload whose
    /// title it matches is kept without songs, for the same reason.
    static let skipped = try! NSRegularExpression(pattern:
        #"(?i)\binst\b|inst\.|instrument|반주|\bmr\b|drum|bass|guitar|piano|aux keys|\bkeys\b|subtitle|자막|shorts|쇼츠|"#
        + #"interview|인터뷰|study|스터디|bible|성경|설교|sermon|teaser|티저|behind|비하인드|making|메이킹|기도회|vlog|브이로그|"#
        + #"tutorial|레슨|lesson|강의|광고|공지"#)

    /// A playlist that gathers what a channel posted rather than one
    /// album: its songs are the team's, but not an album's.
    static let collection = try! NSRegularExpression(pattern:
        #"(?i)clip|playlist|플레이리스트|모음|best|베스트|cover|커버|thursday|목요|화요|live\s*worship\s*$|예배\s*실황|"#
        + #"찬양\s*리스트|all\s*songs|full"#)

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func apiKey() -> String? {
        if let key = ProcessInfo.processInfo.environment["YOUTUBE_API_KEY"], !key.isEmpty { return key }
        guard let text = try? String(contentsOfFile: "Secrets.xcconfig", encoding: .utf8) else { return nil }
        for line in text.components(separatedBy: .newlines) where line.hasPrefix("YOUTUBE_API_KEY") {
            let value = line.components(separatedBy: "=").dropFirst().joined(separator: "=")
                .trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: - Requests, counted

    static var key = ""
    static var units = 0
    static var maxUnits = 1000
    static var capped = false

    /// Thrown instead of a request past --max-units, or when YouTube says
    /// the day's quota is gone: what was not read is read next time.
    struct Capped: Error {}

    static func get(_ path: String, _ query: [String: String]) async throws -> [String: Any] {
        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/" + path)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } + [URLQueryItem(name: "key", value: key)]
        var request = URLRequest(url: components.url!)
        request.setValue(bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        for attempt in 0..<3 {
            guard units < maxUnits else { capped = true; throw Capped() }
            units += 1   // every list call is one unit, a retried one too
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if status == 200 { return json }
            if status >= 500, attempt < 2 { try await Task.sleep(nanoseconds: 1_000_000_000); continue }
            let error = json["error"] as? [String: Any]
            let reason = ((error?["errors"] as? [[String: Any]])?.first?["reason"] as? String) ?? ""
            if status == 403, reason.lowercased().contains("quota") {
                maxUnits = units; capped = true; throw Capped()
            }
            let message = (error?["message"] as? String) ?? "HTTP \(status)"
            throw NSError(domain: "youtube", code: status, userInfo: [NSLocalizedDescriptionKey: message])
        }
        throw NSError(domain: "youtube", code: 0)
    }

    /// Every page of a list, up to `limit` items.
    static func all(_ path: String, _ query: [String: String], limit: Int) async throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        var token: String?
        repeat {
            var q = query
            q["maxResults"] = "50"
            if let token { q["pageToken"] = token }
            let page = try await get(path, q)
            items += page["items"] as? [[String: Any]] ?? []
            token = page["nextPageToken"] as? String
        } while token != nil && items.count < limit
        return items
    }

    /// 「PT4M13S」 → 253.
    static func seconds(_ iso: String) -> Int? {
        guard iso.hasPrefix("PT") else { return nil }
        var total = 0, number = 0
        for c in iso.dropFirst(2) {
            if let digit = c.wholeNumberValue { number = number * 10 + digit; continue }
            switch c {
            case "H": total += number * 3600
            case "M": total += number * 60
            case "S": total += number
            default: break
            }
            number = 0
        }
        return total
    }

    /// Video lengths, by id: those the previous output knew, and those
    /// read this run. A length never changes, so none is asked twice.
    static var lengths: [String: Int] = [:]

    /// Lengths, fifty at a time: a set is not a song.
    static func fillLengths(_ ids: [String]) async throws {
        var seen = Set<String>()
        let missing = ids.filter { lengths[$0] == nil && seen.insert($0).inserted }
        for start in stride(from: 0, to: missing.count, by: 50) {
            let batch = missing[start..<min(start + 50, missing.count)].joined(separator: ",")
            let page = try await get("videos", ["part": "contentDetails", "id": batch, "maxResults": "50"])
            for video in page["items"] as? [[String: Any]] ?? [] {
                if let id = video["id"] as? String,
                   let iso = (video["contentDetails"] as? [String: Any])?["duration"] as? String,
                   let s = seconds(iso) { lengths[id] = s }
            }
        }
    }

    // MARK: - State

    struct State: Codable {
        var version = 1
        var playlists: [String: PlaylistMark] = [:]
        var uploads: [String: UploadMark] = [:]
        var lastRun: RunMark?
    }

    /// What a playlist was when last read: read again when either moves.
    struct PlaylistMark: Codable, Equatable {
        var channelId: String
        var itemCount: Int
        var etag: String
        var title: String
    }

    /// The newest upload written for a channel: a run reads down to it.
    struct UploadMark: Codable {
        var newest: String
        var published: String
    }

    struct RunMark: Codable {
        var finished: String
        var units: Int
        var capped: Bool
    }

    /// The previous output, line by line, kept as it was written.
    struct Previous {
        var line: [String: String] = [:]               // playlist → line
        var byChannel: [String: [String]] = [:]        // channel → lines, in order
        var shape: [String: (count: Int, title: String)] = [:]
    }

    static func loadPrevious(_ path: String) -> Previous? {
        var previous = Previous()
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            log("no previous output at \(path): every playlist is read")
            return nil
        }
        for raw in text.split(separator: "\n") where !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            let line = String(raw)
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let playlistId = record["playlistId"] as? String,
                  let channelId = record["channelId"] as? String else { continue }
            previous.line[playlistId] = line
            previous.byChannel[channelId, default: []].append(line)
            previous.shape[playlistId] = (record["itemCount"] as? Int ?? -1, record["title"] as? String ?? "")
            for item in record["items"] as? [[String: Any]] ?? [] {
                if let id = item["videoId"] as? String, let s = item["seconds"] as? Int { lengths[id] = s }
            }
        }
        return previous
    }

    // MARK: - Reading

    /// One playlist, read whole, as its JSON line.
    static func readPlaylist(_ playlist: [String: Any], id playlistId: String, count: Int, kind: String,
                             channelId: String, channelTitle: String, limit: Int) async throws -> String {
        let snippet = playlist["snippet"] as? [String: Any] ?? [:]
        let title = snippet["title"] as? String ?? ""
        let items = try await all("playlistItems", ["part": "snippet,contentDetails", "playlistId": playlistId],
                                  limit: limit)
        var ids: [String] = []
        var rows: [[String: Any]] = []
        for (position, item) in items.enumerated() {
            let s = item["snippet"] as? [String: Any] ?? [:]
            guard let videoId = (s["resourceId"] as? [String: Any])?["videoId"] as? String,
                  let videoTitle = s["title"] as? String,
                  videoTitle != "Deleted video", videoTitle != "Private video" else { continue }
            let parts = PlanSongTitle.split(videoTitle, channel: channelTitle)
            var row: [String: Any] = ["pos": position + 1, "videoId": videoId, "title": videoTitle]
            if parts.isRead {
                row["song"] = parts.title
                if !parts.meta.isEmpty { row["meta"] = parts.meta }
                if let hymn = parts.hymn { row["hymn"] = hymn }
            }
            if let published = (item["contentDetails"] as? [String: Any])?["videoPublishedAt"] as? String {
                row["published"] = String(published.prefix(10))
            }
            rows.append(row)
            ids.append(videoId)
        }
        try await fillLengths(ids)
        for index in rows.indices {
            if let s = lengths[rows[index]["videoId"] as! String] { rows[index]["seconds"] = s }
        }
        let record: [String: Any] = [
            "channelId": channelId, "channel": channelTitle, "playlistId": playlistId, "title": title,
            "published": String((snippet["publishedAt"] as? String ?? "").prefix(10)),
            "kind": kind, "itemCount": count, "items": rows
        ]
        return try jsonLine(record)
    }

    /// The songs of an upload, as an album's track is read: the app's
    /// reading of its title, none for a title the playlists' skip rule
    /// turns away, and none for a teaser, a Short or a whole set — the
    /// builder's length rule (a minute to 15, to 25 for a medley).
    static func songs(of title: String, channel: String, seconds: Int) -> [String] {
        if matches(skipped, title) { return [] }
        let parts = PlanSongTitle.split(title, channel: channel)
        guard parts.isRead else { return [] }
        let songs = parts.title.components(separatedBy: "+")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard seconds >= 60, seconds <= (songs.count > 1 ? 1500 : 900) else { return [] }
        return songs
    }

    /// A channel's uploads newer than any it has written, newest first.
    /// One not yet watchable (a premiere, a stream on air: no length yet)
    /// is left for a later run, which still reads down to it.
    static func readUploads(channelId: String, channelTitle: String, known: Set<String>,
                            pages: Int) async throws -> [[String: Any]] {
        let list = "UU" + channelId.dropFirst(2)
        var found: [(id: String, title: String, published: String)] = []
        var token: String?
        var read = 0
        reading: repeat {
            var q = ["part": "snippet,contentDetails", "playlistId": list, "maxResults": "50"]
            if let token { q["pageToken"] = token }
            let page = try await get("playlistItems", q)
            read += 1
            for item in page["items"] as? [[String: Any]] ?? [] {
                let s = item["snippet"] as? [String: Any] ?? [:]
                guard let videoId = (s["resourceId"] as? [String: Any])?["videoId"] as? String else { continue }
                if known.contains(videoId) { break reading }
                guard let title = s["title"] as? String,
                      title != "Deleted video", title != "Private video" else { continue }
                let published = (item["contentDetails"] as? [String: Any])?["videoPublishedAt"] as? String
                    ?? s["publishedAt"] as? String ?? ""
                found.append((videoId, title, String(published.prefix(10))))
            }
            token = page["nextPageToken"] as? String
        } while token != nil && read < pages
        try await fillLengths(found.map(\.id))
        var rows: [[String: Any]] = []
        for video in found {
            guard let seconds = lengths[video.id], seconds > 0 else { continue }
            var row: [String: Any] = [
                "kind": "upload", "channelId": channelId, "channel": channelTitle,
                "videoId": video.id, "title": video.title, "published": video.published,
                "seconds": seconds, "songs": songs(of: video.title, channel: channelTitle, seconds: seconds)
            ]
            if let hymn = PlanSongTitle.split(video.title, channel: channelTitle).hymn { row["hymn"] = hymn }
            rows.append(row)
        }
        return rows
    }

    // MARK: - Files

    static func jsonLine(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(data: data, encoding: .utf8)!
    }

    static func log(_ text: String) {
        FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
    }

    /// Video ids already in the uploads file: never written twice, and a
    /// run stops reading a channel's uploads at the first of them.
    static func uploadedIds(_ path: String) -> Set<String> {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var ids = Set<String>()
        for raw in text.split(separator: "\n") {
            if let record = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
               let id = record["videoId"] as? String { ids.insert(id) }
        }
        return ids
    }

    static func append(_ lines: [String], to path: String) throws {
        guard !lines.isEmpty else { return }
        let manager = FileManager.default
        if !manager.fileExists(atPath: path) { manager.createFile(atPath: path, contents: nil) }
        let handle = try FileHandle(forUpdating: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        var text = lines.joined(separator: "\n") + "\n"
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { text = "\n" + text }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: Data(text.utf8))
    }

    static func usage(_ problem: String? = nil) -> Never {
        if let problem { log(problem) }
        log("""
            usage: collect-albums channels.tsv [> albums.jsonl]
                   collect-albums channels.tsv --previous albums.jsonl --out albums.jsonl \\
                       --state albums-state.json --uploads uploads.jsonl [--max-units 1000] [--upload-pages 4]
                   collect-albums channels.tsv --uploads-only --state albums-state.json \\
                       --uploads uploads.jsonl [--max-units 1000] [--upload-pages 4]
            """)
        exit(2)
    }

    // MARK: - Run

    static func main() async {
        var positional: [String] = []
        var flags: [String: String] = [:]
        var uploadsOnly = false
        let options: Set<String> = ["previous", "state", "out", "uploads", "max-units", "upload-pages"]
        var arguments = CommandLine.arguments.dropFirst()
        while let argument = arguments.popFirst() {
            if argument == "--uploads-only" {
                uploadsOnly = true
            } else if argument.hasPrefix("--") {
                let name = String(argument.dropFirst(2))
                guard options.contains(name) else { usage("unknown option \(argument)") }
                guard let value = arguments.popFirst() else { usage("\(argument) needs a value") }
                flags[name] = value
            } else {
                positional.append(argument)
            }
        }
        guard positional.count == 1,
              let listing = try? String(contentsOfFile: positional[0], encoding: .utf8) else { usage() }
        if uploadsOnly, flags["uploads"] == nil || flags["out"] != nil || flags["previous"] != nil {
            usage("--uploads-only takes --uploads, and neither --out nor --previous")
        }
        if let value = flags["max-units"] {
            guard let n = Int(value), n > 0 else { usage("--max-units takes a number") }
            maxUnits = n
        }
        var uploadPages = 4
        if let value = flags["upload-pages"] {
            guard let n = Int(value), n > 0 else { usage("--upload-pages takes a number") }
            uploadPages = n
        }
        guard let found = apiKey() else { log("no YOUTUBE_API_KEY"); exit(2) }
        key = found
        let limit = Int(ProcessInfo.processInfo.environment["ALBUM_ITEM_LIMIT"] ?? "") ?? 1000

        let loaded = flags["previous"].flatMap(loadPrevious)
        let previous = loaded ?? Previous()
        var state = State()
        if let path = flags["state"], let data = FileManager.default.contents(atPath: path) {
            if let read = try? JSONDecoder().decode(State.self, from: data) {
                state = read
            } else {
                log("state at \(path) not read: starting from none")
            }
        }
        var uploaded = flags["uploads"].map(uploadedIds) ?? []

        var output: [String] = []
        var newUploads: [String] = []
        var carried = 0, reread = 0, fresh = 0, kept = 0, uploadCount = 0, uploadSongs = 0

        for line in listing.components(separatedBy: .newlines) {
            let fields = line.components(separatedBy: "\t")
            guard let channelId = fields.first, channelId.hasPrefix("UC") else { continue }
            let channelTitle = fields.count > 1 ? fields[1] : channelId
            let before = units
            var note: String
            if uploadsOnly {
                note = "playlists not read"
            } else {
            do {
                let playlists = try await all("playlists", ["part": "snippet,contentDetails", "channelId": channelId], limit: 500)
                var read = 0, carriedHere = 0, skippedCount = 0
                var listed = Set<String>()
                for playlist in playlists {
                    let snippet = playlist["snippet"] as? [String: Any] ?? [:]
                    let title = snippet["title"] as? String ?? ""
                    let count = (playlist["contentDetails"] as? [String: Any])?["itemCount"] as? Int ?? 0
                    guard let playlistId = playlist["id"] as? String, count > 0 else { continue }
                    if matches(skipped, title) { skippedCount += 1; continue }
                    listed.insert(playlistId)
                    let mark = PlaylistMark(channelId: channelId, itemCount: count,
                                            etag: playlist["etag"] as? String ?? "", title: title)
                    if let line = previous.line[playlistId] {
                        let unchanged: Bool
                        if let old = state.playlists[playlistId] {
                            unchanged = old == mark
                        } else if let shape = previous.shape[playlistId] {
                            unchanged = shape.count == count && shape.title == title
                        } else {
                            unchanged = false
                        }
                        if unchanged {
                            output.append(line)
                            state.playlists[playlistId] = mark
                            carriedHere += 1
                            continue
                        }
                    }
                    let kind = count <= 40 && !matches(collection, title) ? "album" : "collection"
                    do {
                        output.append(try await readPlaylist(playlist, id: playlistId, count: count, kind: kind,
                                                             channelId: channelId, channelTitle: channelTitle,
                                                             limit: limit))
                        state.playlists[playlistId] = mark
                        if previous.line[playlistId] != nil { reread += 1 } else { fresh += 1 }
                        read += 1
                    } catch {
                        // As it was, and read again next time.
                        if let line = previous.line[playlistId] { output.append(line); kept += 1 }
                        if !(error is Capped) { log("\(channelTitle): a playlist: \(error.localizedDescription)") }
                    }
                }
                // A playlist the channel no longer has is forgotten.
                for (id, mark) in state.playlists where mark.channelId == channelId && !listed.contains(id) {
                    state.playlists[id] = nil
                }
                carried += carriedHere
                note = "\(playlists.count) playlists, \(read) read, \(carriedHere) carried over, \(skippedCount) skipped"
            } catch {
                // Not listed (the cap, or an error): its lines as they were.
                let lines = previous.byChannel[channelId] ?? []
                output += lines
                kept += lines.count
                note = error is Capped ? "not read (cap); \(lines.count) carried over"
                                       : "\(error.localizedDescription); \(lines.count) carried over"
            }
            }

            if flags["uploads"] != nil {
                var known = uploaded
                if let newest = state.uploads[channelId]?.newest { known.insert(newest) }
                do {
                    let rows = try await readUploads(channelId: channelId, channelTitle: channelTitle,
                                                     known: known, pages: uploadPages)
                    if let first = rows.first {
                        state.uploads[channelId] = UploadMark(newest: first["videoId"] as! String,
                                                              published: first["published"] as? String ?? "")
                    }
                    // Oldest first, so the file reads in the order they came.
                    for row in rows.reversed() {
                        newUploads.append(try jsonLine(row))
                        uploaded.insert(row["videoId"] as! String)
                        if !(row["songs"] as? [String] ?? []).isEmpty { uploadSongs += 1 }
                    }
                    uploadCount += rows.count
                    note += "; \(rows.count) new uploads"
                } catch {
                    // Nothing written for the channel: a gap would never be read.
                    note += error is Capped ? "; uploads not read (cap)" : "; uploads: \(error.localizedDescription)"
                }
            }
            log("\(channelTitle): \(note); \(units - before) units")
        }

        // Stopped at the cap with nothing to carry the unread over from:
        // the output lacks them, so it replaces neither --out nor the state.
        // Uploads only: nothing of the playlists to be incomplete — a channel
        // the cap stopped short of is read next run, down to what it wrote.
        let incomplete = capped && loaded == nil && !uploadsOnly
        do {
            let text = output.isEmpty ? "" : output.joined(separator: "\n") + "\n"
            if let path = flags["out"] {
                if !incomplete { try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic) }
            } else if !uploadsOnly {
                FileHandle.standardOutput.write(Data(text.utf8))
            }
            // Safe either way: a line already there is never written again.
            if let path = flags["uploads"] { try append(newUploads, to: path) }
            if let path = flags["state"], !incomplete {
                state.lastRun = RunMark(finished: ISO8601DateFormatter().string(from: Date()), units: units, capped: capped)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(state).write(to: URL(fileURLWithPath: path), options: .atomic)
            }
        } catch {
            log("not written: \(error.localizedDescription)")
            exit(1)
        }

        var summary = uploadsOnly ? "playlists: not read"
                                  : "playlists: \(carried) carried over, \(reread) read again, \(fresh) new"
        if kept > 0 { summary += ", \(kept) kept as they were (not read)" }
        if flags["uploads"] != nil { summary += "; uploads: \(uploadCount) new, \(uploadSongs) with songs" }
        log(summary)
        log("done: \(units) units of \(maxUnits)" + (capped ? " — stopped at the cap; the rest is read next run" : ""))
        if incomplete {
            log("output incomplete: no previous output to carry the unread playlists over from"
                + (flags["out"] != nil ? "; --out and the state left as they were" : ""))
            exit(3)
        }
    }
}
