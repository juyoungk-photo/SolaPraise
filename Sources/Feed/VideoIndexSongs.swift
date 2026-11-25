//
//  VideoIndexSongs.swift
//  SolaPraise
//
//  The video index's songs (VideoIndex) joined to the song index a device
//  has built from what it read itself: a song the device already has gains
//  the channels' other videos of it; a song it has never seen an upload of
//  is added, with its videos, so a lens shelves it and 듣기 plays it.
//
//  After SongIndex.build and before the catalog lends its facts
//  (SongIndexStore.update), so a song added here gets the catalog's key,
//  number and themes like any other.
//
//  Nothing is read from a title here — the index was read where it was
//  made, which is why it can be joined in milliseconds.
//

import Foundation

extension SongIndex.Built {

    /// Joins the index's songs. Only the videos of `channels` — the worship
    /// channels this device follows, so a channel taken off takes its
    /// songs with it — and none of `have`, the videos the device read
    /// itself: those are already where the device's own reading put them.
    mutating func add(_ index: VideoIndex, channels: Set<String>, besides have: Set<String>) {
        guard !index.songs.isEmpty, !channels.isEmpty else { return }
        var at = positions
        if at.isEmpty {
            at = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        // For 「곡」 and 「곡 English Title」 — one song, as SongIndex.build
        // takes them: the ids in order, so the one a shorter id begins is
        // found without looking at every song.
        let ordered = at.keys.sorted()

        func place(of id: String) -> Int? {
            if let found = at[id] { return found }
            let letters = Array(id)
            guard letters.count >= 6 else { return nil }
            // A song the device has whose id this one begins with.
            var length = letters.count - 1
            while length >= 6 {
                if let found = at[String(letters[..<length])] { return found }
                length -= 1
            }
            // A song the device has whose id begins with this one.
            var low = 0, high = ordered.count
            while low < high {
                let middle = (low + high) / 2
                if ordered[middle] < id { low = middle + 1 } else { high = middle }
            }
            if low < ordered.count, ordered[low].hasPrefix(id) { return at[ordered[low]] }
            return nil
        }

        for song in index.songs {
            let videos = song.videos.compactMap { place -> String? in
                guard index.videos.indices.contains(place) else { return nil }
                let video = index.videos[place]
                return index.joins(video, channels: channels, besides: have) ? video.id : nil
            }
            guard !videos.isEmpty else { continue }
            let key = song.key.flatMap(SongKey.init)
            if let found = place(of: song.id) {
                for id in videos where !entries[found].videos.contains(id) { entries[found].videos.append(id) }
                if entries[found].hymn == nil { entries[found].hymn = song.hymn }
                if entries[found].otherKeys[.video] == nil, let key { entries[found].otherKeys[.video] = key }
            } else {
                var entry = SongIndex.Entry(id: song.id, title: song.title)
                entry.videos = videos
                entry.hymn = song.hymn
                if let key { entry.otherKeys[.video] = key }
                entry.suggestedThemes = song.themes
                entries.append(entry)
                at[song.id] = entries.count - 1
            }
        }
        positions = at
    }
}
