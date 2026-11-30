//
//  CatalogSpace+Index.swift
//  SolaPraise
//
//  The 카탈로그 lens's songs as the app knows them: every catalog song,
//  with what the team's song index adds where it has the song (its themes
//  read from lyrics, its key, how often the team sang it), and the index's
//  songs the catalog does not have.
//

import Foundation

extension SongCatalog.Song {
    /// What the song was read to be about on the developer's Mac
    /// (`read`), of the app's own themes, and how the reading came about;
    /// nil for a song never read, or read as nothing the app knows.
    var reading: (themes: [String], how: SongThemes.Reading)? {
        guard let read, let how = SongThemes.Reading(rawValue: read.how) else { return nil }
        var themes: [String] = []
        for name in read.themes where SongThemes.byName[name] != nil && !themes.contains(name) { themes.append(name) }
        return themes.isEmpty ? nil : (themes, how)
    }
}

extension CatalogSpace {
    /// `videos`: the catalog's videos, to count the teams that sing a song.
    init(catalog: SongCatalog?, built: SongIndex.Built, videos: VideoIndex? = nil,
         canPlay: (SongIndex.Entry) -> Bool, now: Date = Date()) {
        var songs: [Song] = []
        var entryPoint: [String: String] = [:]

        // Where in a set each song is sung: the team's 순서 and other
        // teams' lists, as the old 흐름 지도 placed them — two sets at least.
        let orders = built.teamSets + built.sets.map { $0.songs.map(\.id) }
        var spots: [String: [Double]] = [:]
        var pairs: [(String, String)] = []
        for order in orders where order.count > 1 {
            let last = Double(order.count - 1)
            for (i, id) in order.enumerated() {
                spots[id, default: []].append(Double(i) / last)
                if i + 1 < order.count, order[i + 1] != id { pairs.append((id, order[i + 1])) }
            }
        }
        func place(_ entry: SongIndex.Entry?) -> Double? {
            guard let entry, let at = spots[entry.id], at.count >= SongFlowMap.minimumSets else { return nil }
            return at.reduce(0, +) / Double(at.count)
        }

        // What is known of each catalog song's themes and what is only
        // read, for lending by passage below.
        var known: [String: (facts: [String], read: [String])] = [:]
        if let catalog {
            for song in catalog.songs {
                let entry = built.entry(catalog: song.id)
                var point = Song(id: song.id, title: song.title, catalogID: song.id, entryID: entry?.id)
                // 시대: the earliest anything says — the hymnal, a songbook
                // of an era, an album, a team's video of it.
                var years: [Int] = []
                for place in song.books ?? [] {
                    guard let source = catalog.sources[place.book] else { continue }
                    if let year = source.year { years.append(year) } else if source.isHymnal { years.append(1900) }
                }
                years += (song.albums ?? []).compactMap(\.year)
                years += (song.sung ?? []).compactMap(\.year)
                // Where it came from: its first album, a classic's first
                // release — a compilation gathered it later.
                years += (song.releases ?? []).filter { $0.kind != "compilation" }.compactMap(\.year)
                if let year = song.origin?.year { years.append(year) }
                point.year = years.min()

                var where_ = Set((song.books ?? []).map(\.book))
                where_.formUnion((song.sung ?? []).map(\.ch))
                where_.formUnion(song.charts.filter { catalog.sources[$0.src]?.isBook != true }.map { "\($0.src)/\($0.post ?? 0)" })
                point.sources = where_.count
                point.teamSung = entry?.timesSung(before: now) ?? 0
                // Who else sings it: the channels with a video of it —
                // every upload read into the catalog, else the teams it
                // kept one video of.
                let channels = Set((song.videos ?? []).compactMap { videos?.video($0)?.channelId })
                point.sungBy = max(channels.count, Set((song.sung ?? []).map(\.ch)).count)

                if let entry, !entry.themes.isEmpty {
                    point.themes = entry.themes
                    known[song.id] = (entry.confirmedThemes + entry.hymnThemes + entry.readThemes, entry.suggestedThemes)
                } else {
                    // What is said of it — the hymnal's or a publisher's
                    // topic, the team's tag — then what it was read to be
                    // about; the words of its title only where it was
                    // never read (they are the weak guess a reading
                    // replaces).
                    let topics = PassageThemes.themes(fromTopics: song.themes ?? [])
                    var themes = topics.facts
                    for tag in song.tags ?? [] {
                        if let name = SongThemes.theme(forTag: tag)?.name, !themes.contains(name) { themes.append(name) }
                    }
                    let stated = themes
                    let guessed = song.reading?.themes ?? (SongThemes.inTitle(song.title) + topics.read)
                    for name in guessed where !themes.contains(name) { themes.append(name) }
                    point.themes = themes
                    known[song.id] = song.reading == nil
                        ? (stated, themes.filter { !stated.contains($0) }) : (themes, [])
                }
                point.chords = song.harmony?.distinct
                point.key = entry?.key ?? catalog.lentKey(song).flatMap(SongKey.init)
                point.passages = catalog.passages(song).map { passage in
                    let chapter = "\(passage.koreanBook) \(passage.chapter)\(passage.isPsalms ? "편" : "장")"
                    return PassageThemes.Passage(chapter: chapter, verses: passage.verses,
                                                 display: passage.verses == nil ? chapter : passage.display)
                }
                point.people = song.by ?? []
                point.albums = (song.albums ?? []).map { "\($0.ch)/\($0.list)" }
                point.place = place(entry)
                point.playable = entry.map(canPlay) ?? false || catalog.video(song) != nil
                // A song no team here sings and no book has — a
                // publisher's translation, a classic: its original.
                point.label = catalog.hymnalNumber(song).map { "찬송가 \($0)장" }
                    ?? catalog.teams(song).first
                    ?? catalog.bookLabels(song).first
                    ?? catalog.originalLabel(song)
                if let entry { entryPoint[entry.id] = song.id }
                songs.append(point)
                for other in song.medley ?? [] { pairs.append((song.id, other)) }
            }
            // A song nothing says a theme of takes what its passage lends
            // (PassageThemes.lend, as the index's own songs do): 「시편
            // 23편」 is 신뢰 because the songs of those verses are. Only
            // where two songs agree (`agreed`) — here the lent theme is
            // all the song has, and it decides where the song stands.
            let lenders = songs.filter { !$0.passages.isEmpty }.map { point -> PassageThemes.Song in
                let said = known[point.id] ?? ([], [])
                return PassageThemes.Song(id: point.id, passages: point.passages, facts: said.facts, suggested: said.read)
            }
            let lent = PassageThemes.lend(lenders)
            for i in songs.indices where songs[i].themes.isEmpty {
                let got = PassageThemes.taken(lent[songs[i].id])
                if !got.isEmpty { songs[i].themes = got }
            }
        }

        // The team's songs the catalog does not have.
        for entry in built.entries where entryPoint[entry.id] == nil {
            let id = "i:" + entry.id
            var point = Song(id: id, title: entry.title, entryID: entry.id)
            point.teamSung = entry.timesSung(before: now)
            point.sources = entry.videos.isEmpty ? 0 : 1
            point.sungBy = entry.videos.isEmpty ? 0 : 1
            point.themes = entry.themes
            point.key = entry.key
            point.place = place(entry)
            point.playable = canPlay(entry)
            entryPoint[entry.id] = id
            songs.append(point)
        }

        // Sets are of index songs; the space's are by its own ids.
        let joined = pairs.compactMap { a, b -> (String, String)? in
            let x = entryPoint[a] ?? a, y = entryPoint[b] ?? b
            return (x, y)
        }
        self.init(songs: songs, together: joined)
    }
}
