//
//  VideoIndexSongs.swift
//  SolaPraise
//
//  The catalog's videos (VideoIndex), by their songs, joined to the song
//  index a device has built from what it read itself: a song the device
//  already has gains the channels' other videos of it; a song it has never
//  seen an upload of is added, with its videos, so a lens shelves it and
//  듣기 plays it.
//
//  After SongIndex.build and before the catalog lends its facts
//  (SongIndexStore.update), so a song added here gets the catalog's key,
//  number and themes like any other.
//
//  Nothing is read from a title here — the videos were read to songs
//  where the catalog was made, which is why they join in milliseconds.
//

import Foundation

extension SongIndex.Built {

    /// Joins the catalog's videos by their songs — all of them, whatever
    /// channels this device has (VideoIndex.joins) — but none of `have`,
    /// the videos the device read itself: those are already where the
    /// device's own reading put them.
    mutating func add(_ index: VideoIndex, besides have: Set<String>) {
        guard !index.songs.isEmpty else { return }
        var at = positions
        if at.isEmpty {
            at = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        // For 「곡」 and 「곡 English Title」 — one song, as SongIndex.build
        // takes them: the ids in order, so the one a shorter id begins is
        // found without looking at every song.
        let ordered = at.keys.sorted()

        // Not two songs the catalog has apart, as in SongIndex.build:
        // 「하나님이 세상을 사랑하사」, read apart on the Mac, was joined
        // here again to the device's 「하나님이 세상을」.
        var ownStarts: [String: String?] = [:]
        func same(_ title: String, as found: Int) -> Bool {
            guard let own = SongIndex.ownStart(title, kept: &ownStarts) else { return true }
            return (SongIndex.ownStart(entries[found].title, kept: &ownStarts) ?? own) == own
        }

        func place(of id: String, titled title: String) -> Int? {
            if let found = at[id] { return found }
            let letters = Array(id)
            guard letters.count >= 6 else { return nil }
            // A song the device has whose id this one begins with.
            var length = letters.count - 1
            while length >= 6 {
                if let found = at[String(letters[..<length])], same(title, as: found) { return found }
                length -= 1
            }
            // A song the device has whose id begins with this one.
            var low = 0, high = ordered.count
            while low < high {
                let middle = (low + high) / 2
                if ordered[middle] < id { low = middle + 1 } else { high = middle }
            }
            if low < ordered.count, ordered[low].hasPrefix(id), let found = at[ordered[low]],
               same(title, as: found) { return found }
            return nil
        }

        for song in index.songs {
            let videos = song.videos.compactMap { place -> String? in
                guard index.videos.indices.contains(place) else { return nil }
                let video = index.videos[place]
                return index.joins(video, besides: have) ? video.id : nil
            }
            guard !videos.isEmpty else { continue }
            let key = song.key.flatMap(SongKey.init)
            if let found = place(of: song.id, titled: song.title) {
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
