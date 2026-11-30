//
//  SongIndexJoin.swift
//  SolaPraise
//
//  One catalog song, one song in the index.
//
//  WHY THIS EXISTS: the index tells songs apart by their titles' letters,
//  and one song goes under more than one — 「감사함으로」 and 「여호와를
//  즐거이 불러」, 「은혜」 and 「Grace」, 「참반가운성도여」 and 「참 반가운
//  신도여」. The catalog knows each pair as one song (a second title, an
//  English one), so a lens showed that song twice, its videos split
//  between the two cards: 78 songs of the catalog's videos stood as 164
//  (counted 2026-11-28).
//
//  What is joined is what the catalog matched by a whole title — its
//  title, a second one, its English one, or a hymn's number. Not a piece
//  of a title: a piece that happens to be a song's name is the mistake the
//  catalog's own matching warns of.
//
//  Which entry stays is decided by rule, never by a dictionary's order —
//  that changes from one launch to the next: the one the team has (sung or
//  noted), else the one under the catalog's own title, else the first.
//  Everything that names a song by its id is moved with it: who was sung
//  with whom, the sets, the team's services, the places.
//
//  Foundation only: Tools/check-song-index.swift joins made-up songs, and
//  Tools/check-index-memory.swift has the join in the work it measures.
//

import Foundation

extension SongIndex.Built {

    /// Makes one entry of those that are the same catalog song.
    ///
    /// - same: for each entry, in place, the id of the catalog song it is
    ///   by its whole title; nil where it is none, or one only by a piece.
    /// - isOwnTitle: whether the entry at a place stands under that catalog
    ///   song's own title — the one kept when the team has neither.
    /// - Returns: the places, as they were, of the entries that stayed —
    ///   in the order they now stand.
    @discardableResult
    mutating func join(same: [String?], isOwnTitle: (Int) -> Bool) -> [Int] {
        guard same.count == entries.count else { return Array(entries.indices) }
        var places: [String: [Int]] = [:]
        var order: [String] = []
        for (place, id) in same.enumerated() {
            guard let id else { continue }
            if places[id] == nil { order.append(id) }
            places[id, default: []].append(place)
        }
        // Each entry to give way, and the place it gives way to.
        var into: [Int: Int] = [:]
        for id in order {
            guard let those = places[id], those.count > 1 else { continue }
            let kept = those.first { entries[$0].isTeamSong || entries[$0].isNoted }
                ?? those.first(where: isOwnTitle) ?? those[0]
            for place in those where place != kept { into[place] = kept }
        }
        guard !into.isEmpty else { return Array(entries.indices) }

        var renamed: [String: String] = [:]
        for place in into.keys.sorted() {
            guard let kept = into[place] else { continue }
            entries[kept].take(entries[place])
            renamed[entries[place].id] = entries[kept].id
        }
        let stayed = entries.indices.filter { into[$0] == nil }
        entries = stayed.map { entries[$0] }

        func name(_ id: String) -> String { renamed[id] ?? id }
        together = Self.renamed(together, name)
        followed = Self.renamed(followed, name)
        teamSets = teamSets.map { Self.once($0.map(name)) }
        teamDays = teamDays.map { .init(day: $0.day, ids: Self.once($0.ids.map(name))) }
        // A medley of a song's two titles is that song, and no set.
        sets = sets.compactMap { set in
            var songs: [(id: String, key: SongKey?)] = []
            for song in set.songs where songs.last?.id != name(song.id) { songs.append((name(song.id), song.key)) }
            guard Set(songs.map(\.id)).count > 1 || set.songs.count == 1 else { return nil }
            return SongIndex.SungSet(kind: set.kind, videoId: set.videoId, channel: set.channel, date: set.date, songs: songs)
        }
        setsWith = [:]
        for (i, set) in sets.enumerated() {
            for id in Set(set.songs.map(\.id)) { setsWith[id, default: []].append(i) }
        }
        positions = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        catalogPositions = [:]
        for (place, entry) in entries.enumerated() {
            if let id = entry.catalogID, catalogPositions[id] == nil { catalogPositions[id] = place }
        }
        return stayed
    }

    /// A list with no song twice running.
    private static func once(_ ids: [String]) -> [String] {
        var out: [String] = []
        for id in ids where out.last != id { out.append(id) }
        return out
    }

    /// Counts between songs, under the names the songs now have: the
    /// counts of two that became one are added, and a song is not counted
    /// with itself.
    private static func renamed(_ counts: [String: [String: Int]], _ name: (String) -> String) -> [String: [String: Int]] {
        var out: [String: [String: Int]] = [:]
        for (a, others) in counts {
            for (b, count) in others where name(a) != name(b) {
                out[name(a), default: [:]][name(b), default: 0] += count
            }
        }
        return out
    }
}

extension SongIndex.Entry {

    /// Takes in another entry of the same song: its videos after this
    /// one's, none twice — a medley's video is on each of its songs — and
    /// what it knows where this one knows nothing.
    fileprivate mutating func take(_ other: SongIndex.Entry) {
        for id in other.videos where !videos.contains(id) { videos.append(id) }
        sung = Array(Set(sung + other.sung)).sorted()
        slots.formUnion(other.slots)
        isNoted = isNoted || other.isNoted
        if originalKey == nil { originalKey = other.originalKey }
        if teamKey == nil { teamKey = other.teamKey }
        if tempo == nil { tempo = other.tempo }
        if hymn == nil { hymn = other.hymn }
        if catalogID == nil { catalogID = other.catalogID }
        for (source, key) in other.otherKeys where otherKeys[source] == nil { otherKeys[source] = key }
        for theme in other.confirmedThemes where !confirmedThemes.contains(theme) { confirmedThemes.append(theme) }
        for theme in other.hymnThemes where !hymnThemes.contains(theme) { hymnThemes.append(theme) }
        for theme in other.readThemes where !readThemes.contains(theme) { readThemes.append(theme) }
        if readHow == nil { readHow = other.readHow }
        for theme in other.suggestedThemes where !suggestedThemes.contains(theme) && !confirmedThemes.contains(theme) {
            suggestedThemes.append(theme)
        }
        readThemes.removeAll { confirmedThemes.contains($0) || hymnThemes.contains($0) }
        suggestedThemes.removeAll {
            confirmedThemes.contains($0) || hymnThemes.contains($0) || readThemes.contains($0)
        }
        for tag in other.otherTags where !otherTags.contains(tag) { otherTags.append(tag) }
    }
}
