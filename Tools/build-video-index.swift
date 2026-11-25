//
//  build-video-index.swift
//  SolaPraise
//
//  Makes the video index the app bundles (Resources/video-index.json,
//  VideoIndex.swift): the songs the app's worship channels have uploaded
//  and the videos of each, so the 찬양 tab's lenses stand on the channels'
//  whole history and not on the newest uploads a device happens to have
//  read.
//
//  WHY: a device reads fifteen uploads a channel signed out, two hundred
//  signed in, each device for itself and each from the one quota the app
//  shares. Read once instead — the channels' uploads, by
//  collect-album-tracks.swift --uploads-only — and shipped in the app, the
//  list is the same on every device and costs a device nothing.
//
//  WHY THE SONGS ARE READ HERE AND NOT ON THE DEVICE: reading a song out
//  of a title is a fraction of a millisecond (PlanSongTitle), and there are
//  thousands of titles — seconds, every time the tab's index is built.
//  Here it is done once, by the code the app itself reads a video with:
//  this is SongIndex.build over the uploads, with the app's own rule for
//  what is a song's length (FeedFilter). A device only joins the songs it
//  is given to the ones it has (VideoIndexSongs.swift).
//
//  WHICH SONGS: one the song catalog knows, or one two channels have both
//  uploaded. A title only one channel uses and no book or album has is as
//  often a series as a song — 「함께 읽는 시편」, 「새노래 배우기」 — and
//  is left out; when the catalog comes to know it, the next index has it.
//
//  Run (from the repository root; Tools/build-video-index.sh does):
//      swiftc -O -o /tmp/build-video-index \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Feed/SongKey.swift Sources/Feed/SongNote.swift \
//          Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
//          Sources/Feed/SongFlowMap.swift Sources/Feed/PassageThemes.swift \
//          Sources/Chords/WorshipSetParser.swift Sources/Player/FeedFilter.swift \
//          Sources/Bible/ScriptureReference.swift Sources/Feed/SongCatalog.swift \
//          Sources/Feed/SongScripture.swift Sources/Feed/VideoIndex.swift \
//          Tools/build-video-index.swift
//      /tmp/build-video-index uploads.jsonl worship-channels.tsv \
//          Resources/song-catalog.json Resources/video-index.json
//
//  Not a check: it writes the index. Tools/check-video-index.swift checks
//  what the app does with one.
//

import Foundation

/// SongCatalog reads psalms by number; the app's own table is not needed here.
enum Psalms { static let chapterCount = 150 }

@main
enum BuildVideoIndex {
    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
        exit(2)
    }

    struct Upload {
        let id: String
        let title: String
        let channel: Int
        let day: String
        let seconds: Int
    }

    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 5 else {
            fail("usage: build-video-index uploads.jsonl worship-channels.tsv song-catalog.json out.json")
        }
        guard let listing = try? String(contentsOfFile: arguments[2], encoding: .utf8) else { fail("no channel list at \(arguments[2])") }
        var channels: [(id: String, title: String)] = []
        for line in listing.components(separatedBy: .newlines) {
            let fields = line.components(separatedBy: "\t")
            guard let id = fields.first, id.hasPrefix("UC") else { continue }
            channels.append((id, fields.count > 1 ? fields[1] : id))
        }
        guard !channels.isEmpty else { fail("no channels in \(arguments[2])") }
        let place = Dictionary(channels.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })

        guard let text = try? String(contentsOfFile: arguments[1], encoding: .utf8) else { fail("no uploads at \(arguments[1])") }
        guard let catalogData = FileManager.default.contents(atPath: arguments[3]),
              let catalog = try? SongCatalog(data: catalogData) else { fail("no catalog at \(arguments[3])") }
        // As the app sets it at launch (SolaPraiseApp): a part of a title
        // that is a song the catalog knows is the song — 「가수 - 곡」 is
        // read as the song, not the singer. Before any title is read.
        SongSearchSuggestions.isKnownSong = { catalog.knows($0) }

        var uploads: [String: Upload] = [:]
        var read = [Int](repeating: 0, count: channels.count)
        for (number, raw) in text.split(separator: "\n").enumerated() {
            guard let row = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else {
                fail("\(arguments[1]):\(number + 1): not JSON")
            }
            guard let channelId = row["channelId"] as? String, let at = place[channelId] else { continue }
            read[at] += 1
            guard let id = row["videoId"] as? String, let title = row["title"] as? String,
                  let seconds = row["seconds"] as? Int, seconds > 0, uploads[id] == nil else { continue }
            uploads[id] = Upload(id: id, title: title, channel: at, day: row["published"] as? String ?? "", seconds: seconds)
        }

        // Newest first; within a day, as the ids fall — the same index
        // from the same uploads, whatever order they were read in.
        let ordered = uploads.values.sorted { ($0.day, $0.id) > ($1.day, $1.id) }
        let inputs = ordered.map { upload in
            SongIndex.Video(videoId: upload.id, title: upload.title, channel: channels[upload.channel].title,
                            channelId: channels[upload.channel].id, published: VideoIndex.date(upload.day),
                            isSong: FeedFilter.isSongLength(seconds: upload.seconds, title: upload.title),
                            isClip: FeedFilter.isSongClip(seconds: upload.seconds, title: upload.title))
        }
        let built = SongIndex.build(services: [], videos: inputs, isKnownSong: { catalog.match($0) != nil })

        var videoPlace: [String: Int] = [:]
        var videos: [[Any]] = []
        var songs: [[Any]] = []
        var kept = [Int](repeating: 0, count: channels.count)
        var inCatalog = 0, byTwoChannels = 0
        var dropped: [(title: String, videos: Int)] = []
        for entry in built.entries where !entry.videos.isEmpty {
            let of = entry.videos.compactMap { uploads[$0] }
            let known = catalog.match(entry.title) != nil
            guard known || Set(of.map(\.channel)).count >= 2 else {
                dropped.append((entry.title, of.count))
                continue
            }
            if known { inCatalog += 1 } else { byTwoChannels += 1 }
            var places: [Int] = []
            for upload in of {
                if let at = videoPlace[upload.id] { places.append(at); continue }
                videoPlace[upload.id] = videos.count
                places.append(videos.count)
                videos.append([upload.id, upload.title, upload.channel, upload.day, upload.seconds])
                kept[upload.channel] += 1
            }
            songs.append([entry.id, entry.title, entry.hymn ?? 0, entry.otherKeys[.video]?.name ?? "",
                          entry.suggestedThemes, places])
        }

        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        let index: [String: Any] = [
            "version": VideoIndex.version,
            "made": day.string(from: Date()),
            "channels": channels.map { [$0.id, $0.title] },
            "videos": videos,
            "songs": songs,
        ]
        do {
            var data = try JSONSerialization.data(withJSONObject: index, options: [.sortedKeys, .withoutEscapingSlashes])
            data.append(0x0A)
            // What the app will read, read back before it replaces the last one.
            let check = try VideoIndex(data: data)
            guard check.videos.count == videos.count, check.songs.count == songs.count else {
                fail("the index written is not the index read back: \(check.videos.count)/\(videos.count) videos, \(check.songs.count)/\(songs.count) songs")
            }
            try data.write(to: URL(fileURLWithPath: arguments[4]), options: .atomic)
            for (at, channel) in channels.enumerated() {
                let count = String(repeating: " ", count: max(0, 6 - String(kept[at]).count)) + String(kept[at])
                let total = String(repeating: " ", count: max(0, 6 - String(read[at]).count)) + String(read[at])
                print("\(count) of \(total)  \(channel.title)" + (read[at] == 0 ? "  — no uploads read" : ""))
            }
            print("\(songs.count) songs (\(inCatalog) the catalog knows, \(byTwoChannels) more that two channels sing), "
                  + "\(videos.count) videos of \(read.reduce(0, +)) uploads, \(channels.count) channels "
                  + "→ \(arguments[4]) (\(data.count / 1024) KB)")
            print("left out: \(dropped.count) titles of one channel the catalog does not know, \(dropped.reduce(0) { $0 + $1.videos }) videos — the most uploaded:")
            for item in dropped.sorted(by: { ($0.videos, $1.title) > ($1.videos, $0.title) }).prefix(12) {
                print("    \(item.videos)  \(item.title)")
            }
        } catch {
            fail("not written: \(error.localizedDescription)")
        }
    }
}
