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
//  Not a check: it reads the network.
//

import Foundation

@main
enum CollectAlbumTracks {

    static let bundleId = "com.juyoungkim.solapraise"

    /// Playlists not read at all: practice tracks, subtitled copies,
    /// Shorts, talk, sermons — songs again, or no songs.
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

    static var key = ""
    static var units = 0

    static func get(_ path: String, _ query: [String: String]) async throws -> [String: Any] {
        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/" + path)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } + [URLQueryItem(name: "key", value: key)]
        var request = URLRequest(url: components.url!)
        request.setValue(bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        units += 1
        for attempt in 0..<3 {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if status == 200 { return json }
            if status >= 500, attempt < 2 { try await Task.sleep(nanoseconds: 1_000_000_000); continue }
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"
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

    static func main() async {
        guard CommandLine.arguments.count >= 2,
              let listing = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else {
            FileHandle.standardError.write("usage: collect-albums channels.tsv > albums.jsonl\n".data(using: .utf8)!)
            exit(2)
        }
        guard let found = apiKey() else {
            FileHandle.standardError.write("no YOUTUBE_API_KEY\n".data(using: .utf8)!)
            exit(2)
        }
        key = found
        let limit = Int(ProcessInfo.processInfo.environment["ALBUM_ITEM_LIMIT"] ?? "") ?? 1000
        for line in listing.components(separatedBy: .newlines) {
            let fields = line.components(separatedBy: "\t")
            guard let channelId = fields.first, channelId.hasPrefix("UC") else { continue }
            let channelTitle = fields.count > 1 ? fields[1] : channelId
            do {
                let playlists = try await all("playlists", ["part": "snippet,contentDetails", "channelId": channelId], limit: 500)
                var read = 0, skippedCount = 0
                for playlist in playlists {
                    let snippet = playlist["snippet"] as? [String: Any] ?? [:]
                    let title = snippet["title"] as? String ?? ""
                    let count = (playlist["contentDetails"] as? [String: Any])?["itemCount"] as? Int ?? 0
                    guard let playlistId = playlist["id"] as? String, count > 0 else { continue }
                    if matches(skipped, title) { skippedCount += 1; continue }
                    let kind = count <= 40 && !matches(collection, title) ? "album" : "collection"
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
                    // Lengths, fifty at a time: a set is not a song.
                    var lengths: [String: Int] = [:]
                    for start in stride(from: 0, to: ids.count, by: 50) {
                        let batch = ids[start..<min(start + 50, ids.count)].joined(separator: ",")
                        let page = try await get("videos", ["part": "contentDetails", "id": batch, "maxResults": "50"])
                        for video in page["items"] as? [[String: Any]] ?? [] {
                            if let id = video["id"] as? String,
                               let iso = (video["contentDetails"] as? [String: Any])?["duration"] as? String,
                               let s = seconds(iso) { lengths[id] = s }
                        }
                    }
                    for index in rows.indices {
                        if let s = lengths[rows[index]["videoId"] as! String] { rows[index]["seconds"] = s }
                    }
                    let record: [String: Any] = [
                        "channelId": channelId, "channel": channelTitle, "playlistId": playlistId, "title": title,
                        "published": String((snippet["publishedAt"] as? String ?? "").prefix(10)),
                        "kind": kind, "itemCount": count, "items": rows
                    ]
                    let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
                    print(String(data: data, encoding: .utf8)!)
                    read += 1
                }
                FileHandle.standardError.write("\(channelTitle): \(playlists.count) playlists, \(read) read, \(skippedCount) skipped; \(units) units so far\n".data(using: .utf8)!)
            } catch {
                FileHandle.standardError.write("\(channelTitle): \(error.localizedDescription)\n".data(using: .utf8)!)
            }
        }
        FileHandle.standardError.write("done: \(units) units\n".data(using: .utf8)!)
    }
}
