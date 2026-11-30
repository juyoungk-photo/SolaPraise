//
//  SongIndexStore.swift
//  SolaPraise
//
//  The song index (SongIndex) as the 찬양 tab holds it: built from the feed's
//  videos, the leader's notes and the team's 순서, off the main thread, again only
//  when one of them has changed.
//
//  And 콘티 후보 — the songs gathered while looking, in the order they
//  were picked, to see as a flow before any of them goes into a service.
//  Kept on this device only: a list of titles, nothing written anywhere.
//

import Foundation
import SwiftUI

@MainActor
final class SongIndexStore: ObservableObject {

    static let shared = SongIndexStore()

    @Published private(set) var built: SongIndex.Built = .empty
    @Published private(set) var isBuilding = false

    /// What a card needs of a video, by id: drawn and played without
    /// going back to SwiftData.
    struct VideoFacts {
        let title: String
        let channel: String?
        let thumbnail: URL?
        let seconds: Int?
        let published: Date?
    }
    private(set) var videos: [String: VideoFacts] = [:]

    private var builtFrom: Int?
    private var building: Task<Void, Never>?
    /// How many builds have been asked for: the newest is the one wanted.
    private var asked = 0
    /// Whether a build is at work now.
    private var running = false
    /// How long a build that had to wait lets the asks settle, in seconds.
    private static let settle = 1.5

    /// Videos YouTube 전체 검색 brought back this session, by id: their
    /// songs and the keys they state join the index until the app quits.
    /// Kept nowhere — a search is not a channel the team follows.
    private var searched: [String: (video: SongIndex.Video, facts: VideoFacts)] = [:]

    /// Remembers a search's videos; true when any was new.
    @discardableResult
    func remember(searched results: [(video: SongIndex.Video, facts: VideoFacts)]) -> Bool {
        var added = false
        for result in results where searched[result.video.videoId]?.video.description == nil {
            searched[result.video.videoId] = result
            added = true
        }
        return added
    }

    /// A chart attached to a song: its title, file name and file.
    struct ChartFile: Hashable {
        let song: String
        let name: String
        let fileId: String
    }

    /// Rebuilds when what it is built from has changed.
    ///
    /// `videos` are the tab's videos, sets as well as songs — a set is read
    /// for its set list only. `studio` is 작업실's songs and the key each
    /// was found in.
    func update(videos cached: [CachedVideo], notes: [SongNote], team: TeamStore,
                studio: [(title: String, key: String)] = []) {
        let charts = Set(team.attachments.values.joined()
            .filter { !$0.song.isEmpty && !$0.fileId.hasPrefix("blank:") }
            .map { ChartFile(song: $0.song, name: $0.name, fileId: $0.fileId) })
        var hasher = Hasher()
        hasher.combine(cached.count)
        hasher.combine(cached.first?.videoId)
        hasher.combine(cached.filter { $0.descriptionText != nil }.count)
        for note in notes {
            hasher.combine(note.title); hasher.combine(note.key); hasher.combine(note.tempo); hasher.combine(note.tags)
        }
        hasher.combine(team.services.count)
        hasher.combine(team.songs.count)
        for service in team.services { hasher.combine(team.plan(for: service).count) }
        hasher.combine(charts)
        for song in studio { hasher.combine(song.title); hasher.combine(song.key) }
        hasher.combine(searched.count)
        hasher.combine(searched.values.filter { $0.video.description != nil }.count)
        // The catalog's videos (VideoIndex) join whatever channels this
        // device has: they are the catalog's songs, not a feed.
        let index = VideoIndex.bundled
        let fingerprint = hasher.finalize()
        guard fingerprint != builtFrom else { return }
        builtFrom = fingerprint

        var facts: [String: VideoFacts] = [:]
        // Read once, not once for every video: a video's name here is
        // the name of the whole of it (SongTitleChoices) — one given to a
        // song further in is that song's, on its line of a 순서.
        let chosen = SongTitleChoices.read()
        var inputs: [SongIndex.Video] = cached.map { video in
            facts[video.videoId] = VideoFacts(title: video.title, channel: video.channelTitle,
                                              thumbnail: video.thumbnailURLString.flatMap(URL.init(string:)),
                                              seconds: video.durationSeconds, published: video.publishedAt)
            return SongIndex.Video(videoId: video.videoId, title: video.title, channel: video.channelTitle,
                                   channelId: video.channelId, description: video.descriptionText,
                                   published: video.publishedAt,
                                   chosenTitle: chosen.title(for: video.videoId),
                                   isSong: WorshipLength.song.matches(seconds: video.durationSeconds, title: video.title),
                                   isClip: FeedFilter.isSongClip(seconds: video.durationSeconds, title: video.title))
        }
        // A search's videos after the feed's, so the feed's own stand
        // first among a song's videos.
        // In a fixed order: of two results stating keys, the same one is
        // the song's every time.
        for (id, result) in searched.sorted(by: { $0.key < $1.key }) where facts[id] == nil {
            facts[id] = result.facts
            var video = result.video
            video.published = .distantPast
            video.chosenTitle = chosen.title(for: id)
            inputs.append(video)
        }
        // The catalog's videos last: drawn and played like any other, and a
        // video this device read itself, or a search found, is as it read it.
        let have = Set(facts.keys)
        if let index {
            for video in index.videos where index.joins(video, besides: have) {
                facts[video.id] = VideoFacts(title: video.title, channel: video.channel, thumbnail: video.thumbnail,
                                             seconds: video.seconds, published: video.published)
            }
        }
        let known = studio.compactMap { song in
            SongKey(song.key).map { SongIndex.KnownKey(title: song.title, key: $0, source: .studio) }
        }
        let services = Self.services(team)
        // One build at a time, and the newest state last. Cancelling the
        // task before did not stop its work — a detached task goes on —
        // so while a feed came in, channel by channel, every change began
        // another build beside the ones it replaced: a dozen at once, each
        // holding what one build holds (the app the user quit at 10 GB,
        // 2026-11-27). Now a build waits for the one before it, and gives
        // way if a newer state has asked by then: the first runs, then the
        // last.
        //
        // And not at once after it: a feed coming in asks again every
        // second or two, and each build is seconds of a core and a new
        // list for every view of the tab to draw. One that had to wait
        // waits a little longer for the asks to stop — the first runs at
        // once, a few through a long refresh, the last when it is over
        // (ten ran through one first refresh before this, 2026-11-27).
        asked += 1
        let mine = asked
        let before = building
        let waits = running
        isBuilding = true
        building = Task {
            await before?.value
            // Only the newest waits out the asks; the ones it replaced
            // step aside at once, or their waits would run end to end.
            guard mine == self.asked else { return }
            if waits {
                try? await Task.sleep(for: .seconds(Self.settle))
                guard mine == self.asked else { return }
            }
            self.running = true
            defer { self.running = false }
            let built = await Task.detached(priority: .utility) {
                #if DEBUG
                // What building holds at its most (MemoryFootprint says why
                // it is watched): said every time, loudly past the budget.
                let gauge = MemoryFootprint.Peak()
                defer {
                    let grew = gauge.stop(), budget = Self.memoryBudget(videos: inputs.count)
                    print("[Memory] song index #\(mine): \(inputs.count) videos of this device's, peak +\(Int(grew)) MB"
                          + (grew > budget ? " — OVER the \(Int(budget)) MB it should stay under: something read for every video is piling up (CLAUDE.md, Memory)" : ""))
                }
                #endif
                let catalog = SongCatalog.bundled
                var built = SongIndex.build(notes: notes, services: services, videos: inputs,
                                            known: Self.chartKeys(charts) + known,
                                            isKnownSong: { catalog?.knowsClip($0) == true },
                                            isAnother: { catalog?.isAnother(title: $0, channel: $1) == true })
                // The channels' whole history, read to songs where the
                // catalog was built — joined before the catalog lends its facts,
                // so a song added here gets them like any other.
                #if DEBUG
                let own = built.entries.count
                #endif
                if let index { built.add(index, besides: have) }
                #if DEBUG
                if DebugHarness.args.contains("-dumpSongIndex") {
                    print("[SongIndex] catalog videos: \(index?.songs.count ?? 0) songs, \(index?.videos.count ?? 0) videos "
                          + "read \(index?.made ?? "-"); \(own) songs of this device's → \(built.entries.count)")
                }
                #endif
                if let catalog { built.lend(catalog) }
                return built
            }.value
            // Shown even when a newer state is waiting its turn: songs to
            // look at while it builds.
            self.videos = facts
            self.built = built
            self.isBuilding = mine != self.asked
            #if DEBUG
            if DebugHarness.args.contains("-dumpSongIndex") {
                print("[SongIndex] \(built.entries.count) songs, \(built.entries.filter { !$0.themes.isEmpty }.count) with themes")
                // Where each song's key came from, and how many have none.
                let sources = Dictionary(grouping: built.entries, by: { $0.keyFact?.source.label ?? "없음" }).mapValues(\.count)
                print("[SongIndex] keys: \(sources.sorted { $0.key < $1.key })")
                // Every source's say, before the most trusted is chosen.
                let said = SongIndex.KeySource.allCases.map { source in
                    "\(source.label) \(built.entries.filter { $0.keys.contains { $0.source == source } || $0.otherKeys[source] != nil }.count)"
                }
                print("[SongIndex] said: \(said)")
                // Other teams' sets: how many, and how many songs they give a next song.
                let lists = built.sets.filter { $0.kind == .setList }.count
                let withNext = built.entries.filter { !built.steps(.after, from: $0.id).isEmpty }.count
                print("[SongIndex] sets: \(built.sets.count) (set lists \(lists), medleys \(built.sets.count - lists)); songs with a next from them: \(withNext)")
                // How the index meets the catalog: each song's match, and
                // how many the catalog connects it to.
                if let catalog = SongCatalog.bundled {
                    var how: [String: Int] = [:]
                    let known = Set(built.entries.compactMap(\.catalogID))
                    for entry in built.entries {
                        guard let found = catalog.match(entry.title) else {
                            how["없음", default: 0] += 1
                            print("[SongIndex] uncatalogued \(entry.title) sung \(entry.timesSung(before: Date())) videos \(entry.videos.count)")
                            continue
                        }
                        how[found.how.rawValue, default: 0] += 1
                        let related = catalog.related(to: found.song)
                        let inIndex = related.filter { known.contains($0.song.id) }
                        print("[SongIndex] catalog \(entry.title) → \(found.song.title) [\(found.how.rawValue)] links \(related.count) in-index \(inIndex.count) sung \(entry.timesSung(before: Date()))")
                    }
                    print("[SongIndex] catalog match: \(how.sorted { $0.key < $1.key })")
                }
                for entry in built.entries where entry.otherKeys[.chart] != nil {
                    print("[SongIndex] chart \(entry.title) — \(entry.otherKeys[.chart]!.name), chosen \(entry.keyFact.map { "\($0.source.label) \($0.key.name)" } ?? "-")")
                }
                for entry in built.entries where entry.keys.count > 1 || entry.keyFact.map({ $0.source > .noted }) == true {
                    print("[SongIndex] key \(entry.title) — \(entry.keys.map { "\($0.source.label) \($0.key.name)" })")
                }
                for entry in built.entries where !entry.themes.isEmpty {
                    print("[SongIndex] \(entry.title) — \(entry.confirmedThemes) \(entry.suggestedThemes) key=\(entry.key?.name ?? "-")"
                          + (entry.hymnThemes.isEmpty ? "" : " hymn=\(entry.hymnThemes)")
                          + (entry.readThemes.isEmpty ? "" : " read(\(entry.readHow?.rawValue ?? "-"))=\(entry.readThemes)")
                          + (entry.passageThemes.isEmpty ? "" : " lent=\(entry.passageThemes.map { "\($0.theme)·\($0.passage)" })"))
                }
            }
            #endif
        }
    }

    /// The most memory building the index may add while it runs, in
    /// megabytes: room for the catalog and its videos being read, and a
    /// little for each of the device's own videos — measured 2026-11-27,
    /// +1 to +51 MB for up to 4,389 videos, where it had been 800.
    /// Tools/check-index-memory holds the reading of a title to the same
    /// measure before a commit.
    nonisolated static func memoryBudget(videos: Int) -> Double {
        80 + Double(videos) * 0.01
    }

    /// Every service's songs — the Plan tab's 순서 where the team keeps one,
    /// else the Songs tab's — and the Songs tab's days with no service.
    /// Rehearsals sing the Sunday's songs again and are left out.
    static func services(_ team: TeamStore) -> [SongIndex.Service] {
        var out: [SongIndex.Service] = []
        var days = Set<Date>()
        for service in team.services where !service.isRehearsal {
            let songs = team.plan(for: service).filter { $0.kind == .song }.map { item in
                SongIndex.Sung(title: item.title, key: item.key,
                               slot: slot(SongRole.of(notes: item.notes, orderLabel: item.orderLabel)))
            }
            guard !songs.isEmpty else { continue }
            days.insert(Calendar.current.startOfDay(for: service.date))
            out.append(.init(date: service.date, songs: songs))
        }
        for (day, list) in team.songs where !days.contains(Calendar.current.startOfDay(for: day)) {
            let songs = list.sorted { $0.order < $1.order }.map { song in
                SongIndex.Sung(title: song.title, key: song.key, slot: slot(SongRole.of(notes: song.notes)))
            }
            out.append(.init(date: day, songs: songs))
        }
        return out
    }

    /// Each chart's key: the one its file name says — what was printed —
    /// else its chords' as read on this device. A chart never read, with
    /// nothing in its name, says nothing. Off the main thread: it reads
    /// each chart's kept reading from disk.
    nonisolated static func chartKeys(_ charts: Set<ChartFile>) -> [SongIndex.KnownKey] {
        charts.sorted { $0.fileId < $1.fileId }.compactMap { chart in
            if let written = ScoreChordText.keyHint(in: chart.name), let key = SongKey(written.written) {
                return .init(title: chart.song, key: key, source: .chart)
            }
            let symbols = ScoreEditStore.load(chart.fileId)?.pages.joined().map(\.original) ?? []
            guard symbols.count >= 4, let root = ScoreChordText.likelyRoot(of: symbols) else { return nil }
            return .init(title: chart.song, key: SongKey(root: root, minor: false), source: .chart)
        }
    }

    private static func slot(_ role: SongRole) -> SongIndex.Slot? {
        switch role {
        case .plain: return nil
        case .offering: return .offering
        case .dedication: return .dedication
        }
    }

    // MARK: - Playing

    func playable(_ videoId: String, title: String) -> PlayableVideo {
        let facts = videos[videoId]
        return PlayableVideo(id: videoId, title: facts?.title ?? title, channelTitle: facts?.channel,
                             durationSeconds: facts?.seconds, publishedAt: facts?.published)
    }

    /// Each entry's newest video — its newest sung one, where it has a
    /// backing track too — in the entries' order; songs with none are
    /// skipped.
    func queue(_ entries: [SongIndex.Entry]) -> [PlayableVideo] {
        entries.compactMap { entry in sungFirst(entry.videos).first.map { playable($0, title: entry.title) } }
    }

    /// A song's videos, the sung ones before its MR and 연주
    /// (FeedFilter.sungFirst), by the titles known here or in the catalog.
    private func sungFirst(_ ids: [String]) -> [String] {
        FeedFilter.sungFirst(ids) { id in videos[id]?.title ?? VideoIndex.bundled?.video(id)?.title }
    }

    /// Every video of the song there is: the feed's, then each worship
    /// team's in the catalog — each named by its team and year, so 「듣기」
    /// says whose (user, 2026-11-19: 「팀영상? 우리팀? 워십팀?」).
    func versions(_ entry: SongIndex.Entry) -> [SongVersion] {
        var out: [SongVersion] = []
        func year(_ date: Date?) -> String? {
            date.map { Calendar.current.component(.year, from: $0) }.flatMap { $0 > 1990 ? String($0) : nil }
        }
        func add(_ id: String, _ parts: [String?]) {
            guard !out.contains(where: { $0.id == id }) else { return }
            let label = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            out.append(SongVersion(id: id, label: label.isEmpty ? "영상" : label))
        }
        // The sung ones first: the first of these is the one a flow plays.
        for id in sungFirst(entry.videos) {
            let facts = videos[id]
            add(id, [facts?.channel, year(facts?.published)])
        }
        if let catalog = SongCatalog.bundled, let song = entry.catalogID.flatMap(catalog.song) {
            for sung in (song.sung ?? []).sorted(by: { ($0.year ?? 0) > ($1.year ?? 0) }) {
                add(sung.video, [catalog.sources[sung.ch]?.name, sung.year.map(String.init)])
            }
        }
        return out
    }

    func thumbnail(_ entry: SongIndex.Entry) -> URL? {
        for id in entry.videos {
            if let url = videos[id]?.thumbnail { return url }
        }
        return entry.videos.first.flatMap { URL(string: "https://i.ytimg.com/vi/\($0)/mqdefault.jpg") }
    }
}

extension SongIndex.Built {
    /// The song catalog's key — a chart's 원키, else the key most charts
    /// are in — for each song the index has, matched by SongCatalog's own
    /// rule (exact, never one letter off). Lent only: KnownKey would join
    /// by the index's looser prefix rule, and the catalog adds no songs.
    mutating func lend(_ catalog: SongCatalog) {
        // Each song asked of the catalog once — it reads a title with
        // patterns — and one catalog song under two titles made one song
        // first (SongIndexJoin), so what is lent below is lent once.
        let matches = entries.map { catalog.match($0.title) }
        let stayed = join(same: matches.map { $0.flatMap { $0.how == .part ? nil : $0.song.id } },
                          isOwnTitle: { matches[$0]?.how == .title })
        catalogPositions = [:]
        for i in entries.indices {
            guard let song = matches[stayed[i]]?.song else { continue }
            entries[i].catalogID = song.id
            if catalogPositions[song.id] == nil { catalogPositions[song.id] = i }
            if let number = catalog.hymnalNumber(song) { entries[i].hymn = number }
            if entries[i].otherKeys[.catalog] == nil, let key = catalog.lentKey(song).flatMap(SongKey.init) {
                entries[i].otherKeys[.catalog] = key
            }
            // The team's 곡 정보 the catalog was built with, under what this
            // device has read since: a 빠르기, themes the team confirmed.
            if entries[i].tempo == nil, let pace = song.tempo.flatMap({ Tempo($0) }) { entries[i].tempo = pace }
            for tag in song.tags ?? [] {
                if let theme = SongThemes.theme(forTag: tag), !entries[i].confirmedThemes.contains(theme.name) {
                    entries[i].confirmedThemes.append(theme.name)
                    entries[i].suggestedThemes.removeAll { $0 == theme.name }
                }
            }
            // A hymn's own topics: 「평안과 위로」 is 위로. Not what the
            // leader confirmed, and not read either: the hymnal says it.
            if catalog.hymnalNumber(song) != nil {
                let topics = PassageThemes.themes(fromTopics: song.themes ?? [])
                let confirmed = entries[i].confirmedThemes
                let said = (topics.facts + topics.read).filter { !confirmed.contains($0) }
                entries[i].hymnThemes = said
                entries[i].suggestedThemes.removeAll { said.contains($0) }
            }
            // What the song was read to be about, from its lyrics or as
            // the reader knows it: over what its words suggested here.
            if let reading = song.reading { entries[i].take(reading: reading.themes, how: reading.how) }
        }
        lendPassageThemes(catalog)
    }

    /// Themes lent between songs of the same verses (PassageThemes): every
    /// catalog song made from a passage takes part — the team's songs with
    /// what the leader confirmed and the lyrics suggest, the rest with
    /// their hymnal topics and publisher themes — and the index's songs
    /// take what is lent to them.
    mutating func lendPassageThemes(_ catalog: SongCatalog) {
        var byCatalog: [String: [Int]] = [:]
        for i in entries.indices { if let id = entries[i].catalogID { byCatalog[id, default: []].append(i) } }
        var songs: [PassageThemes.Song] = []
        for song in catalog.songs {
            let passages = catalog.passages(song)
            guard !passages.isEmpty else { continue }
            let spots = passages.map { passage in
                PassageThemes.Passage(chapter: "\(passage.koreanBook) \(passage.chapter)\(passage.isPsalms ? "편" : "장")",
                                      verses: passage.verses,
                                      // 「시편 121편」, not the 「121장」 Passage says of a whole psalm.
                                      display: passage.verses == nil
                                          ? "\(passage.koreanBook) \(passage.chapter)\(passage.isPsalms ? "편" : "장")"
                                          : passage.display)
            }
            var (facts, suggested) = PassageThemes.themes(fromTopics: song.themes ?? [])
            // A reading of the lyrics lends as a fact does.
            facts += song.reading?.themes ?? []
            for i in byCatalog[song.id] ?? [] {
                facts += entries[i].confirmedThemes
                suggested += entries[i].suggestedThemes
            }
            songs.append(PassageThemes.Song(id: song.id, passages: spots, facts: facts, suggested: suggested))
        }
        for (id, lent) in PassageThemes.lend(songs) {
            for i in byCatalog[id] ?? [] {
                entries[i].passageThemes = lent.filter { !entries[i].themes.contains($0.theme) }
            }
        }
    }

    /// The song the index has for a catalog song: the one the catalog
    /// matched, under whichever title the team knows it by — 「새벽 별
    /// 노래」 for the catalog's 「별빛 아래 서서」.
    func entry(catalog id: String) -> SongIndex.Entry? {
        if let at = catalogPositions[id], entries.indices.contains(at) { return entries[at] }
        return nil
    }

    /// The song a video is a version of, if the index has it.
    func entry(video id: String) -> SongIndex.Entry? {
        entries.first { $0.videos.contains(id) }
    }
}

/// 콘티 후보: songs picked while looking, to see as a flow. By title, so a
/// rebuilt index finds them again.
@MainActor
final class SongDraft: ObservableObject {
    static let shared = SongDraft()
    private static let key = "songs.draft"

    private static let videosKey = "songs.draft.videos"

    @Published private(set) var titles: [String] = UserDefaults.standard.stringArray(forKey: SongDraft.key) ?? []
    /// The version a song was picked as, by song — 담아 두기 in the player
    /// keeps the video being listened to, so that one is what goes into a
    /// 콘티 from here, not whichever the index has first.
    @Published private(set) var videos: [String: String] =
        UserDefaults.standard.dictionary(forKey: SongDraft.videosKey) as? [String: String] ?? [:]

    private static let startsKey = "songs.draft.starts"

    /// Where a song begins in the version it was picked as, in seconds,
    /// by song — the place marked in the player (「여기부터」) or the one
    /// its link named. Only beside a picked version: a place belongs to
    /// one video. It is what makes this list a playlist YouTube's cannot
    /// be: a song is a video and a place in it (user, 2026-11-28).
    @Published private(set) var starts: [String: Int] =
        UserDefaults.standard.dictionary(forKey: SongDraft.startsKey) as? [String: Int] ?? [:]

    private static let endsKey = "songs.draft.ends"

    /// Where it stops in that version, for the few that have an end.
    @Published private(set) var ends: [String: Int] =
        UserDefaults.standard.dictionary(forKey: SongDraft.endsKey) as? [String: Int] ?? [:]

    func contains(_ title: String) -> Bool {
        titles.contains { PlanSongTitle.sameSong($0, title) }
    }

    /// The title as it is kept, for one that names the same song.
    private func kept(_ title: String) -> String? {
        titles.first { PlanSongTitle.sameSong($0, title) }
    }

    /// - video: the version picked, when the person picked one.
    /// - start: where the song begins in that version, when it is not the
    ///   start.
    /// - end: where it stops there, when it has an end.
    func toggle(_ title: String, video: String? = nil, start: Int? = nil, end: Int? = nil) {
        if let index = titles.firstIndex(where: { PlanSongTitle.sameSong($0, title) }) {
            videos[SongIndex.identity(titles[index])] = nil
            starts[SongIndex.identity(titles[index])] = nil
            ends[SongIndex.identity(titles[index])] = nil
            titles.remove(at: index)
        } else {
            titles.append(title)
            if let video {
                videos[SongIndex.identity(title)] = video
                if let start, start > 0 { starts[SongIndex.identity(title)] = start }
                if let end, end > (start ?? 0) { ends[SongIndex.identity(title)] = end }
            }
        }
        save()
    }

    /// The version this song was picked as, if one was.
    func video(for title: String) -> String? {
        videos[SongIndex.identity(title)]
    }

    /// Where the song begins in its picked version; nil for the start.
    func start(for title: String) -> Int? {
        video(for: title) == nil ? nil : starts[SongIndex.identity(title)]
    }

    /// Where it stops in its picked version, if it has an end.
    func end(for title: String) -> Int? {
        video(for: title) == nil ? nil : ends[SongIndex.identity(title)]
    }

    /// The places marked in the player after the song was kept: the kept
    /// song follows them, when it was kept as this video. Nil clears one.
    func setSpan(start: Int?, end: Int?, for title: String, video: String) {
        guard let kept = kept(title), videos[SongIndex.identity(kept)] == video else { return }
        starts[SongIndex.identity(kept)] = start.flatMap { $0 > 0 ? $0 : nil }
        ends[SongIndex.identity(kept)] = end.flatMap { $0 > (start ?? 0) ? $0 : nil }
        save()
    }

    /// The song as it was kept, for the player: the version picked, from
    /// the place marked in it — else the index's first, from its start.
    /// One answer for every 「이어 듣기」 of this list.
    func playable(_ entry: SongIndex.Entry, in store: SongIndexStore) -> PlayableVideo? {
        guard let picked = video(for: entry.title) else {
            return entry.videos.first.map { store.playable($0, title: entry.title) }
        }
        var video = store.playable(picked, title: entry.title)
        video.start = start(for: entry.title)
        video.end = end(for: entry.title)
        return video
    }

    func insert(_ title: String, at index: Int) {
        guard !contains(title) else { return }
        titles.insert(title, at: min(max(index, 0), titles.count))
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        titles.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func remove(at offsets: IndexSet) {
        for index in offsets where titles.indices.contains(index) {
            videos[SongIndex.identity(titles[index])] = nil
            starts[SongIndex.identity(titles[index])] = nil
            ends[SongIndex.identity(titles[index])] = nil
        }
        titles.remove(atOffsets: offsets)
        save()
    }

    func clear() {
        titles = []
        videos = [:]
        starts = [:]
        ends = [:]
        save()
    }

    private func save() {
        UserDefaults.standard.set(titles, forKey: Self.key)
        UserDefaults.standard.set(videos, forKey: Self.videosKey)
        UserDefaults.standard.set(starts, forKey: Self.startsKey)
        UserDefaults.standard.set(ends, forKey: Self.endsKey)
    }

    /// The draft as entries; a title the index no longer has stands alone.
    func entries(in built: SongIndex.Built) -> [SongIndex.Entry] {
        titles.map { title in
            built.entry(titled: title) ?? SongIndex.Entry(id: SongIndex.identity(title), title: title)
        }
    }
}

/// One team's video of a song.
struct SongVersion: Identifiable, Hashable {
    let id: String
    let label: String
}
