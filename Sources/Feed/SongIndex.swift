//
//  SongIndex.swift
//  SolaPraise
//
//  Every song the app knows of, once, with what connects it to the others:
//  its key, its 빠르기, its themes, where in a service it is sung, when the
//  team last sang it, and which songs it was sung beside.
//
//  WHY: the 찬양 tab listed videos newest first, and a list in upload
//  order means nothing about the songs in it. Preparing a 콘티 asks other
//  questions — what else is about 감사, what is fast and in G, what has
//  not been sung since spring, what follows this one well — and each of
//  them needs the song, not the upload: one song is fifteen videos, a
//  note of the leader's and twenty Sundays of the 순서.
//
//  Three sources, each saying what it knows best:
//    • the leader's notes (SongNote, on this device) — 원키, 빠르기, 태그.
//    • the 순서 — the team's history: the key it was played in, when,
//      first or last or for 헌금, and beside what.
//    • the feed's videos — the songs out there, and in a description's
//      lyrics, a suggestion of what each is about.
//
//  A key, from whichever says it, most trusted first (KeySource): the
//  key the team played, the 원키, a chart's — its file name, else its
//  chords as read on this device — a key a video states (a channel's set
//  list 「| E」, 「(G key)」 in a title, 「Key: A」 in a description), and
//  작업실's analysis. Only the first two were read once, and most songs
//  had no key at all; each is kept with where it came from, so the song
//  says 「악보 G」 rather than passing a file name off as the 원키.
//
//  Foundation only: Tools/check-song-index.swift runs it.
//

import Foundation

enum SongIndex {

    // MARK: - Inputs

    struct Video {
        let videoId: String
        let title: String
        var channel: String? = nil
        var channelId: String? = nil
        var description: String? = nil
        var published: Date? = nil
        /// A title chosen by hand for this video (SongTitleChoices).
        var chosenTitle: String? = nil
        /// A song's length. A set is read only for its set list: its
        /// songs and the keys the channel gives them.
        var isSong: Bool = true
        /// A Short cut from a song (FeedFilter.isSongClip): not a song's
        /// video, unless the song is known and its channel has no other.
        var isClip: Bool = false
    }

    /// Songs a team sang one after another in one video: a set list in its
    /// description, or a medley in its title.
    struct SungSet {
        enum Kind { case setList, medley }
        let kind: Kind
        let videoId: String
        let channel: String?
        let date: Date?
        /// Entry ids in the order sung, each with the key the list gives.
        let songs: [(id: String, key: SongKey?)]
    }

    /// Where a key was said, most trusted first.
    enum KeySource: Int, Comparable, CaseIterable {
        // The song catalog's (SongCatalog): songbooks' and collected charts'
        // keys, apart from the team's own charts.
        case team, noted, chart, catalog, video, studio

        var label: String {
            switch self {
            case .team: return "팀 키"
            case .noted: return "원키"
            case .chart: return "악보"
            case .catalog: return "악보집"
            case .video: return "영상"
            case .studio: return "작업실"
            }
        }

        /// Where it came from, said plainly: 「G 키 · 찬양집 원키」.
        var phrase: String {
            switch self {
            case .team: return "팀이 부른 키"
            case .noted: return "정해 둔 원키"
            case .chart: return "악보 파일"
            case .catalog: return "찬양집·악보 원키"
            case .video: return "영상에 적힌 키"
            case .studio: return "작업실 분석"
            }
        }

        static func < (a: KeySource, b: KeySource) -> Bool { a.rawValue < b.rawValue }
    }

    /// A key known on this device by a song's title: a chart's (its file
    /// name, or its chords as read), or 작업실's analysis. Lends a key to
    /// a song the index has; never makes one.
    struct KnownKey {
        let title: String
        let key: SongKey
        let source: KeySource
    }

    struct Sung {
        let title: String
        var key: String? = nil
        /// 헌금 or 헌신, as the 순서 marks it.
        var slot: Slot? = nil
    }

    /// One service's songs, in their order.
    struct Service {
        let date: Date
        let songs: [Sung]
    }

    /// Where in a service a song is sung.
    enum Slot: String, CaseIterable, Identifiable {
        case opening = "여는 찬양", offering = "헌금 찬양", dedication = "헌신 찬양", closing = "마무리 찬양"
        var id: String { rawValue }

        /// A 태그 that names a place rather than a theme.
        init?(tag: String) {
            switch tag.trimmingCharacters(in: CharacterSet(charactersIn: " #")).lowercased() {
            case "입례", "여는", "여는찬양", "여는 찬양", "오프닝", "opening": self = .opening
            case "헌금", "헌금찬양", "헌금 찬양", "봉헌", "헌금송", "offering": self = .offering
            case "헌신찬양", "헌신 찬양": self = .dedication
            case "마무리", "마무리찬양", "마무리 찬양", "파송", "closing": self = .closing
            default: return nil
            }
        }
    }

    // MARK: - The index

    struct Entry: Identifiable, Equatable {
        /// The song's title with spacing and punctuation gone: what makes two
        /// spellings one song.
        let id: String
        var title: String
        /// The 원키 the leader noted.
        var originalKey: SongKey?
        /// The key the team last played it in.
        var teamKey: SongKey?
        /// A chart's, a video's, 작업실's — by source, the first said.
        var otherKeys: [KeySource: SongKey] = [:]
        var tempo: Tempo?
        /// Themes from the leader's 태그 — their word.
        var confirmedThemes: [String] = []
        /// Themes read from the title and lyrics, not already confirmed.
        var suggestedThemes: [String] = []
        /// 태그 that are neither a theme nor a place: 「찬송가」.
        var otherTags: [String] = []
        /// Themes lent by songs made from the same verses (PassageThemes),
        /// not already its own — a suggestion, said with where it came from.
        var passageThemes: [PassageThemes.Lent] = []
        /// Its own hymnal topics as themes — 「평안과 위로」 is 위로 — for a
        /// hymn the catalog knows (SongIndexStore.lend). The hymnal's word,
        /// not the leader's: shown plainly, said to be the hymnal's.
        var hymnThemes: [String] = []
        /// Themes read of it on the developer's Mac, from its lyrics or as
        /// the reader knows the song (SongThemes.Reading) — not the
        /// leader's word nor the hymnal's, and shown with how they came.
        var readThemes: [String] = []
        var readHow: SongThemes.Reading?
        var slots: Set<Slot> = []
        /// The days of the services it was in, oldest first.
        var sung: [Date] = []
        /// Its videos, newest first.
        var videos: [String] = []
        /// The leader has noted something of it: a 원키, a 빠르기 or a 태그.
        var isNoted = false
        /// Its 새찬송가 number: the catalog's (SongCatalog), else one a
        /// title gives — 「[찬송가 288장] …」.
        var hymn: Int?
        /// A hymn by its number, or a song the leader tagged 찬송가.
        var isHymn: Bool { hymn != nil || otherTags.contains("찬송가") }
        /// The song catalog's song it is (SongCatalog), when the catalog
        /// knows it under any of its titles.
        var catalogID: String?

        var themes: [String] {
            confirmedThemes + hymnThemes + readThemes + suggestedThemes + passageThemes.map(\.theme)
        }
        /// Themes said by someone — the leader or the hymnal — not read.
        var statedThemes: [String] { confirmedThemes + hymnThemes }
        /// Every theme not confirmed: read of it, guessed from its words,
        /// or lent by its passage.
        var unconfirmedThemes: [String] { readThemes + suggestedThemes + passageThemes.map(\.theme) }
        /// What is put to the leader to confirm: the reading first.
        var proposedThemes: [String] { readThemes + suggestedThemes }

        /// A reading of the song takes the place of what was guessed from
        /// the words of its title and of the lines under its videos: the
        /// guess was the weak one, and the reading has been through the
        /// lyrics (user, 2026-11-30: 「약하게 추론한 것들은 모두 이 과정을
        /// 거치자」). What the leader confirmed and the hymnal says stay,
        /// and are not said twice.
        mutating func take(reading themes: [String], how: SongThemes.Reading) {
            let said = themes.filter { !confirmedThemes.contains($0) && !hymnThemes.contains($0) }
            readThemes = []
            for theme in said where !readThemes.contains(theme) { readThemes.append(theme) }
            readHow = how
            suggestedThemes.removeAll()
        }
        /// The key to choose it by: the team's, else the song's own, else
        /// the most trusted one anything else has said.
        var key: SongKey? { keyFact?.key }
        var keyFact: (key: SongKey, source: KeySource)? {
            if let teamKey { return (teamKey, .team) }
            if let originalKey { return (originalKey, .noted) }
            return otherKeys.min { $0.key < $1.key }.map { ($0.value, $0.key) }
        }
        /// Every key anything has said it is in, each once, most trusted
        /// first.
        var keys: [(key: SongKey, source: KeySource)] {
            var all: [(SongKey, KeySource)] = []
            if let teamKey { all.append((teamKey, .team)) }
            if let originalKey { all.append((originalKey, .noted)) }
            for (source, key) in otherKeys.sorted(by: { $0.key < $1.key }) { all.append((key, source)) }
            var seen = Set<SongKey>()
            return all.filter { seen.insert($0.0).inserted }.map { (key: $0.0, source: $0.1) }
        }
        var isTeamSong: Bool { !sung.isEmpty }
        var mood: Double? { SongThemes.mood(themes) }

        func lastSung(before now: Date) -> Date? { sung.last { $0 <= now } }
        func timesSung(before now: Date) -> Int { sung.filter { $0 <= now }.count }
        func isComing(after now: Date) -> Bool { sung.contains { $0 > now } }
    }

    struct Built {
        /// Which build this is: its own for every index made. A build is
        /// finished before it is shown and replaced whole after, so what is
        /// worked out of one — its songs by video (LatestSong) — can be
        /// kept under this and never asked whether it still holds.
        let stamp = UUID()
        var entries: [Entry]
        /// id → id → services both were in.
        var together: [String: [String: Int]]
        /// id → id → times the second was sung straight after the first.
        var followed: [String: [String: Int]]
        /// Sets other teams sang, in order — a channel's set list, a medley
        /// in one video: what was sung next, and by whom.
        var sets: [SungSet] = []
        /// id → the sets it is in, by index into `sets`.
        var setsWith: [String: [Int]] = [:]
        /// The team's own services, each its songs' ids in the order sung,
        /// oldest first — what the 흐름 지도 places songs by (SongFlowMap).
        var teamSets: [[String]] = []
        /// Every service of the team's that had a song, oldest first: its
        /// day and its songs' ids as they were sung — a service of one
        /// song too, which `teamSets` leaves out. What 「부른 찬양 이어
        /// 듣기」 is ordered by (everSung).
        var teamDays: [TeamDay] = []

        /// One service of the team's: its day, its songs in order.
        struct TeamDay: Equatable {
            let day: Date
            var ids: [String]
        }

        /// id → place in `entries`, set once the entries are all made:
        /// a song is looked up hundreds of times a page.
        var positions: [String: Int] = [:]
        /// A catalog song's id → place in `entries` (SongIndexStore.lend).
        var catalogPositions: [String: Int] = [:]
        /// Clips standing for a team's version of a song it has no whole
        /// video of: the 최신 feed lets these through its length chip
        /// (WorshipFeedView), and gives a row a whole video before one.
        var standIns: Set<String> = []

        static let empty = Built(entries: [], together: [:], followed: [:])

        func entry(_ id: String) -> Entry? {
            if let at = positions[id], entries.indices.contains(at), entries[at].id == id { return entries[at] }
            return entries.first { $0.id == id }
        }

        /// The entry a title names, if the index has it.
        func entry(titled title: String) -> Entry? {
            let id = SongIndex.identity(title)
            return entries.first { $0.id == id }
        }
    }

    /// The song a title names: its own words, without spacing, punctuation
    /// or the recording's packaging. What sameSong compares.
    static func identity(_ title: String) -> String {
        SongSearchSuggestions.normalised(PlanSongTitle.split(title).title)
    }

    /// The catalog's song a title begins with — the longest run of its
    /// first words that is a song by its whole title — as an identity;
    /// nil where it begins with none. For telling two songs that begin
    /// alike apart, where titles are joined by how they begin (`build`,
    /// and the catalog's videos joined to a device's songs). Asked only of
    /// titles that begin as another does, and kept: the catalog reads a
    /// title with patterns.
    static func ownStart(_ title: String, kept: inout [String: String?]) -> String? {
        if let known = kept[title] { return known }
        let words = title.split(separator: " ")
        var found: String?
        for count in stride(from: words.count, to: 0, by: -1) {
            let start = words.prefix(count).joined(separator: " ")
            let id = identity(start)
            guard id.count >= 2 else { break }
            if SongSearchSuggestions.isKnown(start) { found = id; break }
        }
        kept[title] = found
        return found
    }

    /// One song written two ways: the same identity, or — four letters or
    /// more — one letter apart in the same key, as 「새벽의 노래」 and
    /// 「새벽에 노래」 are. For showing a song once where two spellings would
    /// list it twice; the index itself keeps them apart.
    static func sameSong(_ a: String, _ aKey: SongKey?, _ b: String, _ bKey: SongKey?) -> Bool {
        let x = Array(identity(a)), y = Array(identity(b))
        if x == y { return true }
        guard x.count == y.count, x.count >= 4 else { return false }
        if let aKey, let bKey, aKey != bKey { return false }
        return zip(x, y).filter { $0 != $1 }.count == 1
    }

    /// The song a video's title or a set list's line names, or nil when
    /// it names none — a dated meeting, a notice, 「말씀 : 누구」 — or is a
    /// caption or a theme (isSentence). 「결단찬양 : 우물가의 여인처럼」 is
    /// the song after its place in the service.
    static func songLine(_ raw: String, channel: String?) -> String? {
        let parts = songParts(raw, channel: channel)
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// The songs a video's title or a set list's line names, each alone:
    /// 「새벽의 노래+바람의 기도」 and 「새벽의 노래 & 바람의 기도」 are two. None for
    /// a part of the service (「광고」「축도」「곽○○ 목사」), a caption or a
    /// question, a dated meeting.
    ///
    /// - published: when the video went up, where it is one: a title that
    ///   names a later year is about what is coming (isAhead).
    static func songParts(_ raw: String, channel: String?, published: Date? = nil) -> [String] {
        // Each title in a pool of its own. Reading one makes thousands of
        // short-lived Foundation objects — a regular expression compiled
        // for every rule, its matches, bridged strings — and they are
        // autoreleased: in a loop over a device's videos, on a Swift
        // task, nothing let them go until the whole index was built.
        // Measured 2026-11-27: 0.8 GB for one index of a device's 4,400
        // videos — and a dozen were built at once while a feed came in
        // (SongIndexStore.update), which is the 10 GB at which the user
        // quit the app. With the pool, 6,000 titles peak at 116 MB, not 706.
        autoreleasepool { readSongParts(raw, channel: channel, published: published) }
    }

    /// A title YouTube cut at a hundred letters, without the bracket it
    /// was cut inside: 「곡 (Feat. 누구) Song (Feat....」. What is left of
    /// that bracket says nothing, and its dots read as a caption trailing
    /// off — three of a singer's own album tracks were no song for it
    /// (2026-12-01). A title that only ends in dots is left as it is.
    static func withoutCutBracket(_ title: String) -> String {
        guard title.hasSuffix("...") || title.hasSuffix("…") else { return title }
        guard let open = title.lastIndex(where: { $0 == "(" || $0 == "[" }) else { return title }
        guard !title[open...].contains(where: { $0 == ")" || $0 == "]" }) else { return title }
        var kept = title[..<open]
        while kept.last == " " { kept.removeLast() }
        return String(kept)
    }

    private static func readSongParts(_ raw: String, channel: String?, published: Date?) -> [String] {
        guard !isAboutTheMinistry(raw), !isAhead(raw, published: published) else { return [] }
        // Written whole: some uploads spell their Korean in separate jamo,
        // and nothing here took those for Korean — a whole album's lyric
        // videos went unread.
        let whole = Self.withoutCutBracket(raw.precomposedStringWithCanonicalMapping)
        var line = String(String.UnicodeScalarView(whole.unicodeScalars.filter { !(0xFE00...0xFE0F).contains($0.value) }))
        // A place in the service before the song: 「결단찬양 : 곡」「Ending. 곡」
        // 「축복. 곡」「결단찬양 곡」.
        line = line.replacingPattern(#"^\s*(?:(?:결단|헌신|헌금|파송|입례|여는|마무리|엔딩)\s*찬양|결단|헌신|파송|입례|엔딩|오프닝|축복|ending|opening|intro|outro|speaker)\s*[.:：]\s*"#, with: "", caseInsensitive: true)
        line = line.replacingPattern(#"^\s*(?:결단|헌신|헌금|파송|입례|여는|마무리|엔딩)\s*찬양\s+(?=\S)"#, with: "")
        // A Japanese title beside the Korean — 「꽃들도 花も」 — is the same song.
        line = line.replacingPattern(#"[\p{Hiragana}\p{Katakana}\p{Han}][\p{Hiragana}\p{Katakana}\p{Han}ー・\s]*"#, with: " ")
        let split = PlanSongTitle.split(line, channel: channel)
        guard split.isRead else { return [] }
        // Marked as the song's own release, it is a song though it reads
        // as a question: 「가수 - 누가 주를 따라 섬기려는가 [Official Audio]」.
        let official = raw.rangeOfPattern(#"(?i)official\s*(?:audio|video|m/?v)|\[m/?v\]|lyric\s*video"#) != nil
        var parts: [String] = []
        for piece in split.title.components(separatedBy: "+") {
            // 「가나다 & 라마바」: two Korean titles; 「Me & You」 is one.
            let halves = piece.components(separatedBy: " & ")
            let both = halves.count > 1 && halves.allSatisfy { half in
                half.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count >= 2
            }
            for half in both ? halves : [piece] {
                let song = half
                    .replacingPattern(#"\s*(?:찬송가\s*)?편곡$|\s+메들리$"#, with: "")
                    .trimmingCharacters(in: .whitespaces)
                // A song the catalog has is no caption, however it ends:
                // 「거기 너 있었는가」.
                guard !song.isEmpty, !isSentence(song, known: official || SongSearchSuggestions.isKnown(song)),
                      !isServicePart(song), !parts.contains(song) else { continue }
                parts.append(song)
            }
        }
        return parts
    }

    /// A video about the ministry, not a song of it: a clip of a sermon, a
    /// seminar, a camp's questions and line-up, a retreat's sketch, the
    /// story behind a conference or behind a song, the credits, a
    /// challenge, a release's announcement — and a whole album in one
    /// video, which is many songs and so no one song.
    ///
    /// By the words and marks such a title carries and a song's does not.
    /// Each is here because real feeds had it read as a song — 「자주 묻는
    /// 질문」, 「LINE UP」 and 「Thank You & Credit」 stood in 최신 as
    /// titles (2026-11-24) — or says the same thing in the other language.
    /// An event's name is not one: 「곡 | 2026 Conference」 and 「곡 |
    /// 새노래배우기ㅣ예배캠프」 are songs sung there. Nor is 「이야기」 or
    /// 「story」 alone (「요셉 이야기」, 「We've a Story to Tell」), nor
    /// 「강의」 (「요단강의」).
    static func isAboutTheMinistry(_ title: String) -> Bool {
        if title.unicodeScalars.contains(where: { ministryMarks.contains($0.value) }) { return true }
        let lower = title.lowercased()
        if ministryWords.contains(where: { lower.contains($0) }) { return true }
        // 「메시지」 is a sermon — 「노래 메시지」 a song with a word to it.
        if lower.rangeOfPattern(#"(?<!노래 )메시지"#) != nil { return true }
        // A playlist is no one song, unless it names its songs: 「[고난주간
        // Playlist] 곡+곡+곡」 is a medley.
        return (lower.contains("playlist") || lower.contains("플레이리스트")) && !lower.contains("+")
    }

    /// About what is coming, not a song sung: a title that names a year
    /// after the one it went up in. 「다음세대, 이 시대를 위해 기도하다 |
    /// 2027 … Conference」, uploaded in 2026, invites to the conference —
    /// and reads exactly as 「곡 | 2026 Conference」 does, a song sung
    /// there, uploaded after it. Every such title of a real feed was a
    /// camp's or a conference's notice (22 of 4,427, 2026-11-25).
    static func isAhead(_ title: String, published: Date?) -> Bool {
        guard let published, let regex = NSRegularExpression.cached(#"(?<!\d)(20\d\d)(?!\d)"#) else { return false }
        let year = Calendar(identifier: .gregorian).component(.year, from: published)
        return regex.matches(in: title, range: NSRange(title.startIndex..., in: title)).contains { match in
            Range(match.range(at: 1), in: title).flatMap { Int(title[$0]) }.map { $0 > year } ?? false
        }
    }

    /// 📢 📣 a notice, 🗣 someone speaking, 🎬 🎥 a film of the making.
    private static let ministryMarks: Set<UInt32> = [0x1F4E2, 0x1F4E3, 0x1F5E3, 0x1F3AC, 0x1F3A5]

    private static let ministryWords = [
        "설교", "세미나", "교육", "리트릿", "자주 묻는 질문", "q&a", "인터뷰", "interview",
        "line up", "lineup", "라인업", "speaker", "credit", "크레딧",
        "behind story", "behind the scene", "비하인드", "메이킹", "song story",
        "브이로그", "vlog", "챌린지", "전곡", "발매", "full album",
        // The Bible read aloud, a live chat, an invitation.
        "함께 읽는", "라방", "coming soon", "초대합니다", "초청합니다", "추천요",
        // A talk, a broadcast, a report, a lesson, a call for members, a
        // rehearsal — and a list of songs, which is no one song.
        "message", "방송", "사역보고", "recap", "tutorial", "튜토리얼", "응원법",
        "노래이야기", "노래 이야기", "모집", "리허설", "new ep", "정규앨범"
    ]

    /// What a set list names that is the service, not a song in it.
    private static let serviceParts: Set<String> = [
        "광고", "기도", "축도", "헌금", "말씀", "설교", "폐회", "개회", "중보기도", "결단기도", "마무리기도",
        "합심기도", "대표기도", "적용", "강의", "메시지", "message", "intro", "outro", "opening", "ending",
        "엔딩", "오프닝", "인트로", "예배시작", "노래시작", "예배인도", "예배를시작합니다", "블레싱타임",
        "엔딩찬양", "메시지간증", "간증", "선교사", "사도신경", "주기도문", "입례송", "환영", "교제", "나눔"
    ]

    /// 「광고」「축도」, and someone named by their office: 「곽○○ 목사」
    /// 「소○○ 인도」.
    static func isServicePart(_ title: String) -> Bool {
        if serviceParts.contains(SongSearchSuggestions.normalised(title)) { return true }
        // 「누구 누구 목사」 too: a guest by a longer name.
        return title.rangeOfPattern(#"^[가-힣]{2,4}\s*(?:목사|간사|교수|전도사|선교사|장로|강사|인도)님?$|(?:^|\s)[가-힣]{2,5}\s*(?:목사|전도사|선교사)님?$"#) != nil
    }

    /// Read from a video, but not a song's title: a Short's caption —
    /// long, or punctuated like a sentence, 「우리 함께 찬양하며 걸어갈 이
    /// 길을, 기쁨과 믿음으로 함께 갑시다」 — or a service's theme, 「화목제 :
    /// 하나님과 더욱 친밀하게」, or a sermon's question, 「… 무엇일까」.
    /// Each song of a medley is judged alone.
    ///
    /// A title the catalog has is not judged by how it ends: 「거기 너
    /// 있었는가」 is a hymn. By its shape it still is — a theme with a
    /// colon is no song for being listed somewhere as one.
    static func isSentence(_ title: String, known: Bool = false) -> Bool {
        title.components(separatedBy: "+").contains { part in
            let part = part.trimmingCharacters(in: .whitespaces)
            if part.count > 30 || part.contains(" : ") || part.contains(": ") || part.contains("~~") { return true }
            guard !known else { return false }
            return part.count > 20 && part.rangeOfCharacter(from: CharacterSet(charactersIn: ",?!…~.")) != nil
                || part.rangeOfPattern(#"(?:일까|나요|는가|까요)$"#) != nil
                || part.count >= 10 && (part.hasSuffix("이유") || part.hasSuffix("방법"))
        }
    }

    // MARK: - The 최신 list

    /// Where one feed video stands in the 최신 list (LatestSong).
    enum FeedPlace: Equatable {
        /// A song the index has: one row with its other uploads.
        case song(String)
        /// No index yet: the song its title names, by the same reading.
        case read(String)
        /// Longer than a song — a service, a set: as itself.
        case set
        /// Not a song: a talk, a notice, a clip of the ministry's news.
        case left
    }

    /// `entry` is the index's song for the video, when it has one;
    /// `hasIndex`, whether an index is built at all.
    ///
    /// A set is never judged as a song: the index reads it only for its
    /// set list, so it has no song of its own — and choosing 「긴 묶음」
    /// once showed nothing but 「곡이 아닌 영상 120개는 뺐습니다」. And
    /// before the index is there, a video is judged by its title alone
    /// rather than shown raw: the notices and talks stood in the list for
    /// the seconds the index took, then vanished.
    static func feedPlace(entry: String?, hasIndex: Bool, isSet: Bool, title: String, channel: String?,
                          published: Date? = nil) -> FeedPlace {
        if let entry { return .song(entry) }
        if isSet { return .set }
        if hasIndex { return .left }
        let parts = songParts(title, channel: channel, published: published)
        return parts.isEmpty ? .left : .read(parts.joined(separator: " + "))
    }

    /// A title is not a song when it is empty or far too long to be one.
    private static func usable(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.count <= 40
    }

    /// `isKnownSong` says whether a title is a song known apart from the
    /// feed — the song catalog's (SongIndexStore) — for a clip to stand in.
    /// `isAnother` says whether a title, on a channel (its id), is another
    /// song than the one known by it (SongCatalog.isAnother): that video
    /// is then no video of the song — unless someone named it one.
    static func build(notes: [SongNote] = [], services: [Service], videos: [Video],
                      known: [KnownKey] = [], isKnownSong: (String) -> Bool = { _ in false },
                      isAnother: (String, String?) -> Bool = { _, _ in false }) -> Built {
        var entries: [Entry] = []
        var at: [String: Int] = [:]

        func slot(for title: String) -> Int? {
            let id = identity(title)
            guard !id.isEmpty else { return nil }
            if let index = at[id] { return index }
            // 「곡」 and 「곡 English Title」: one song, as SongGroups reads it.
            // Of several it could be, the first there was — the leader's
            // or the team's before a video's, a newer video's before an
            // older. Never whichever the dictionary happens to hold first:
            // that changes from one launch to the next, and 「shalom」 was
            // 「shalom shalom shalom」 on one and 「shalom! Peace of God」
            // on another.
            guard id.count >= 6 else { return nil }
            let near = at.filter { key, _ in key.count >= 6 && (id.hasPrefix(key) || key.hasPrefix(id)) }
            guard let first = near.map(\.value).min() else { return nil }
            // Not two songs the catalog has apart: 「하나님이 세상을
            // 사랑하사」 begins as 「하나님이 세상을」 does and is another
            // song — its videos stood under the shorter one, and the
            // catalog's own song of that name had none (user, 2026-11-28).
            // A title is the song it begins with by the catalog's
            // reckoning (ownStart); one the catalog does not know joins as
            // before.
            guard let own = ownStart(title) else { return first }
            return near.values.filter { (ownStart(entries[$0].title) ?? own) == own }.min()
        }

        var ownStarts: [String: String?] = [:]
        func ownStart(_ title: String) -> String? { Self.ownStart(title, kept: &ownStarts) }

        func add(_ title: String) -> Int? {
            let split = PlanSongTitle.split(title)
            let song = split.title
            guard usable(song) else { return nil }
            if let index = slot(for: song) {
                if entries[index].hymn == nil { entries[index].hymn = split.hymn }
                // Joined by how it begins to a title the catalog does not
                // know, and itself the catalog's: the song is called by
                // this one. The newest upload named the song, and one that
                // wrote a church after it (「곡 어느교회」) gave a name the
                // catalog has no song for — every team's videos of the
                // song then stood apart from it (2026-12-01). Not a song
                // the team sang or noted: theirs is the title they chose.
                // The id stays the first one's; what the catalog is asked
                // is the title.
                // Only the shorter of the two: a title with more written
                // after the song. The other way — 「Everyday」 called
                // 「Everyday Christmas」 because the catalog has that one —
                // gives a song the name of another (tried, 2026-12-01).
                let id = identity(song)
                if entries[index].id != id, entries[index].id.hasPrefix(id),
                   !entries[index].isTeamSong, !entries[index].isNoted,
                   SongSearchSuggestions.isKnown(song), !SongSearchSuggestions.isKnown(entries[index].title) {
                    entries[index].title = song
                }
                return index
            }
            let id = identity(song)
            guard !id.isEmpty else { return nil }
            var entry = Entry(id: id, title: song)
            entry.hymn = split.hymn
            entries.append(entry)
            at[id] = entries.count - 1
            return entries.count - 1
        }

        // The leader's notes first: their titles are the ones a leader chose.
        for note in notes where !note.isEmpty {
            guard let index = add(note.title) else { continue }
            entries[index].title = PlanSongTitle.split(note.title).title
            entries[index].isNoted = true
            entries[index].originalKey = note.songKey
            entries[index].tempo = note.pace
            for tag in note.tags {
                if let theme = SongThemes.theme(forTag: tag) {
                    if !entries[index].confirmedThemes.contains(theme.name) {
                        entries[index].confirmedThemes.append(theme.name)
                    }
                } else if let place = Slot(tag: tag) {
                    entries[index].slots.insert(place)
                } else if !entries[index].otherTags.contains(tag) {
                    entries[index].otherTags.append(tag)
                }
            }
        }

        // The 순서, oldest first, so the last key written is the latest.
        var sets: [SungSet] = []
        var together: [String: [String: Int]] = [:]
        var followed: [String: [String: Int]] = [:]
        var teamSets: [[String]] = []
        var teamDays: [Built.TeamDay] = []
        for service in services.sorted(by: { $0.date < $1.date }) {
            var ids: [String] = []
            let songs = service.songs.flatMap { sung -> [Sung] in
                // A medley is its songs, one after another.
                let parts = PlanSongTitle.split(sung.title).title.components(separatedBy: " + ")
                guard parts.count > 1 else { return [sung] }
                return parts.map { Sung(title: $0, key: sung.key, slot: sung.slot) }
            }
            for (position, sung) in songs.enumerated() {
                guard let index = add(sung.title) else { continue }
                let day = Calendar.current.startOfDay(for: service.date)
                if entries[index].sung.last != day { entries[index].sung.append(day) }
                if let key = sung.key.flatMap(SongKey.init) { entries[index].teamKey = key }
                if let place = sung.slot { entries[index].slots.insert(place) }
                else if position == 0 { entries[index].slots.insert(.opening) }
                else if position == songs.count - 1, songs.count >= 3 { entries[index].slots.insert(.closing) }
                ids.append(entries[index].id)
            }
            for (i, a) in ids.enumerated() {
                for b in ids where b != a { together[a, default: [:]][b, default: 0] += 1 }
                if i + 1 < ids.count, ids[i + 1] != a { followed[a, default: [:]][ids[i + 1], default: 0] += 1 }
            }
            if ids.count > 1 { teamSets.append(ids) }
            if !ids.isEmpty {
                teamDays.append(.init(day: Calendar.current.startOfDay(for: service.date), ids: ids))
            }
        }

        // The videos, newest first, and what their lyrics say.
        // Which channels have each song whole, in a video of its own.
        var wholeBy: [Int: Set<String>] = [:]
        let boilerplate = channelBoilerplate(videos)
        var lyricHits: [Int: [String: Int]] = [:]
        let newestFirst = videos.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        // Each video in a pool of its own, as each title is (songParts):
        // what reading one leaves behind is let go before the next.
        for video in newestFirst where video.isSong { autoreleasepool {
            // A title no song could be read out of — a dated meeting, a
            // notice, a sermon — is not a song, unless someone named it one.
            let parts = video.chosenTitle.map { $0.components(separatedBy: " + ") }
                ?? songParts(video.title, channel: video.channel, published: video.published)
            guard !parts.isEmpty else { return }
            // A namesake on this channel: not the song this title is.
            let named = video.chosenTitle != nil
            func other(_ part: String) -> Bool { !named && isAnother(part, video.channelId) }
            if parts.count > 1 {
                let ids = parts.compactMap { other($0) ? nil : add($0).map { entries[$0].id } }
                if Set(ids).count > 1 {
                    sets.append(SungSet(kind: .medley, videoId: video.videoId, channel: video.channel,
                                        date: video.published, songs: ids.map { ($0, nil) }))
                }
            }
            for part in parts {
                guard !other(part), let index = add(part) else { continue }
                if !entries[index].videos.contains(video.videoId) { entries[index].videos.append(video.videoId) }
                // A medley's key, hymn number and description are every
                // song's; read them for none.
                guard parts.count == 1 else { continue }
                wholeBy[index, default: []].insert(video.channelId ?? video.channel ?? "")
                if entries[index].hymn == nil { entries[index].hymn = PlanSongTitle.split(video.title, channel: video.channel).hymn }
                if entries[index].otherKeys[.video] == nil,
                   let key = statedKey(title: video.title) ?? video.description.flatMap(statedKey(description:)) {
                    entries[index].otherKeys[.video] = key
                }
                guard let description = video.description else { continue }
                let lines = SongThemes.lyricLines(description, boilerplate: boilerplate[video.channelId ?? video.channel ?? ""] ?? [])
                var seen: [String: Int] = [:]
                for line in lines {
                    for name in SongThemes.hits(in: line).keys { seen[name, default: 0] += 1 }
                }
                // The most a description has said, of all this song's videos.
                for (name, lines) in seen { lyricHits[index, default: [:]][name] = max(lyricHits[index]?[name] ?? 0, lines) }
            }
        } }
        // A channel's set list: its songs, and the key it gives each —
        // the key that team played it in, said by them.
        for video in newestFirst { autoreleasepool {
            guard let description = video.description else { return }
            var order: [(id: String, key: SongKey?)] = []
            for item in WorshipSetParser.parse(description) {
                // 「예배 인도 : 누구」「[말씀]」 are in the list too.
                let parts = songParts(item.title, channel: video.channel)
                for song in parts {
                    guard !isAnother(song, video.channelId), let index = add(song) else { continue }
                    if order.last?.id != entries[index].id {
                        order.append((entries[index].id, parts.count == 1 ? item.key.flatMap(SongKey.init) : nil))
                    }
                    // A medley's one key is said of none of its songs.
                    if parts.count == 1, entries[index].otherKeys[.video] == nil,
                       let key = item.key.flatMap(SongKey.init) {
                        entries[index].otherKeys[.video] = key
                    }
                }
            }
            if Set(order.map(\.id)).count > 1 {
                sets.append(SungSet(kind: .setList, videoId: video.videoId, channel: video.channel,
                                    date: video.published, songs: order))
            }
        } }
        // A clip stands for a team's version of a song when the song is
        // known and that team has no video of it whole — its newest such
        // clip, alone.
        //
        // A Short is not a song's video: most are a minute of a song the
        // same channel has whole, and the whole one is the one to hear.
        // But a team's Short is sometimes the only place its version is
        // played (user, 2026-11-24, of one team's Short of a hymn many
        // have sung: 「이 버전으로 연주한 full clip을 못 봐서」). So by
        // the channel, as FeedFilter.original is: another team's video is
        // another version, and a medley is not the song alone.
        // Known, because a clip's title is as often a caption — 「잠시만요
        // 할 말 있어요..!」 — and nothing else tells the two apart (user:
        // 「알려진 곡이어야 해」): a song the team sang, the leader noted,
        // a set list names or another video is of, which made its entry
        // above, or one the catalog has.
        //
        // What none of this can hear is the arrangement: a team with the
        // song whole and a Short of another way of playing it has, to a
        // title, the same song twice. That Short stands only once someone
        // has named it (SongTitleChoices: put into a 콘티, or its title
        // confirmed) — a clip named by hand is wanted, whatever else is.
        var standIns: Set<String> = []
        for video in newestFirst where video.isClip { autoreleasepool {
            let index: Int
            if let chosen = video.chosenTitle {
                guard let named = add(chosen) else { return }
                index = named
            } else {
                let parts = songParts(video.title, channel: video.channel, published: video.published)
                guard parts.count == 1, let song = parts.first, !isAnother(song, video.channelId),
                      let known = slot(for: song) ?? (isKnownSong(song) ? add(song) : nil),
                      wholeBy[known, default: []].insert(video.channelId ?? video.channel ?? "").inserted
                else { return }
                index = known
            }
            guard !entries[index].videos.contains(video.videoId) else { return }
            entries[index].videos.append(video.videoId)
            standIns.insert(video.videoId)
        } }
        // What this device knows by title: a chart's key, 작업실's.
        for fact in known.sorted(by: { $0.source < $1.source }) {
            guard let index = slot(for: PlanSongTitle.split(fact.title).title),
                  entries[index].otherKeys[fact.source] == nil else { continue }
            entries[index].otherKeys[fact.source] = fact.key
        }

        // Suggested themes: the title's, then the lyrics' — a theme every
        // song's lyrics have (사랑) counting for less than one few have.
        let songsWithLyrics = max(lyricHits.count, 1)
        var spread: [String: Int] = [:]
        for hits in lyricHits.values { for name in hits.keys { spread[name, default: 0] += 1 } }
        for index in entries.indices { autoreleasepool {
            var suggested = SongThemes.inTitle(entries[index].title)
            if let hits = lyricHits[index] {
                var ranked: [(name: String, score: Double)] = []
                for (name, lines) in hits where lines >= 2 {
                    let rarity = log(Double(songsWithLyrics + 1) / Double(spread[name] ?? 1))
                    let score = Double(lines) * rarity
                    if score > 0 { ranked.append((name, score)) }
                }
                ranked.sort { $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name }
                for pick in ranked.prefix(2) where !suggested.contains(pick.name) { suggested.append(pick.name) }
            }
            entries[index].suggestedThemes = Array(suggested
                .filter { !entries[index].confirmedThemes.contains($0) }
                .prefix(max(0, 3 - entries[index].confirmedThemes.count)))
        } }

        var built = Built(entries: entries, together: together, followed: followed)
        built.standIns = standIns
        built.teamSets = teamSets
        built.teamDays = teamDays
        built.positions = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        // One set posted twice — a live stream and its edit, a set list
        // copied to the next week's video — is one set.
        var shapes: Set<String> = []
        built.sets = sets.filter { set in
            shapes.insert("\(set.channel ?? "")>" + set.songs.map(\.id).joined(separator: ">")).inserted
        }
        for (i, set) in built.sets.enumerated() {
            for id in Set(set.songs.map(\.id)) { built.setsWith[id, default: []].append(i) }
        }
        return built
    }

    /// The key a video's title states: 「(G)」「[A key]」「E키」「Key of D」.
    /// Not 「(C)」 before a year — that is a copyright line.
    static func statedKey(title: String) -> SongKey? {
        if let key = afterOriginalKey(title) ?? startOfSteps(title) { return key }
        guard let found = SongKey.found(in: title) else { return nil }
        let said = title[found.range]
        if said.uppercased().replacingOccurrences(of: " ", with: "") == "(C)",
           title.rangeOfPattern(#"\(C\)\s*(?:19|20)\d{2}"#, caseInsensitive: true) != nil
            || title.contains("©") { return nil }
        return found.key
    }

    /// The key a description states on a line of its own about the key —
    /// 「Key : A」「원키 G」「E키」. A line that only happens to hold a
    /// letter (a credit, a lyric, 「(C) 2024」) says nothing.
    static func statedKey(description: String) -> SongKey? {
        for line in description.components(separatedBy: .newlines) {
            guard line.count <= 60,
                  line.rangeOfPattern(#"(?i)(?<![a-z])key(?![a-z])|[A-G][#♯b♭]?m?\s*키|원키"#) != nil,
                  let key = afterOriginalKey(line) ?? startOfSteps(line) ?? SongKey.found(in: line)?.key else { continue }
            return key
        }
        return nil
    }

    /// 「E-F Key」「F-Gb-G Key」: a song that steps up starts in the first.
    private static func startOfSteps(_ line: String) -> SongKey? {
        let note = #"[A-G][#♯b♭]?m?"#
        guard let range = line.rangeOfPattern(#"(?<![A-Za-z])"# + note + #"(?:\s*[-–—~→]\s*"# + note + #")+\s*(?i:key|키)(?![a-z])"#),
              let first = line[range].rangeOfPattern(note) else { return nil }
        return SongKey(String(line[range][first]))
    }

    /// 「원키 G」「원키: F#m」 — a key said after the word, which keyIn,
    /// reading keys said before 「키」, does not see.
    private static func afterOriginalKey(_ line: String) -> SongKey? {
        guard let range = line.rangeOfPattern(#"원키\s*[:：=-]?\s*[A-G][#♯b♭]?m?(?![A-Za-z])"#) else { return nil }
        let said = line[range].replacingPattern(#"^원키\s*[:：=-]?\s*"#, with: "")
        return SongKey(said)
    }

    /// Lines a channel puts under three or more of its videos: its sign-off,
    /// its links, its team list. Read as lyrics they made every song of the
    /// channel about 경배.
    static func channelBoilerplate(_ videos: [Video]) -> [String: Set<String>] {
        var counts: [String: [String: Int]] = [:]
        for video in videos {
            guard let description = video.description else { continue }
            let channel = video.channelId ?? video.channel ?? ""
            let lines = Set(description.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty })
            for line in lines { counts[channel, default: [:]][line, default: 0] += 1 }
        }
        return counts.mapValues { lines in Set(lines.filter { $0.value >= 3 }.map(\.key)) }
    }
}

// MARK: - Keys, one to the next

/// How a song's key leads into the next's — what a 콘티 has to get across.
struct KeyMove: Equatable {
    /// Semitones up, 0…11.
    let up: Int
    /// The same signature: 「G」 to 「Em」.
    let relative: Bool

    init?(from a: SongKey?, to b: SongKey?) {
        guard let a, let b else { return nil }
        up = ((b.root - a.root) % 12 + 12) % 12
        relative = a.minor != b.minor
            && ((a.minor ? (a.root + 3) % 12 : a.root) == (b.minor ? (b.root + 3) % 12 : b.root))
    }

    var label: String {
        if relative { return "나란한조" }
        switch up {
        case 0: return "같은 키"
        case 1: return "반음 위"
        case 2: return "온음 위"
        case 3: return "단3도 위"
        case 4: return "장3도 위"
        case 5: return "4도 위"
        case 6: return "증4도"
        case 7: return "5도 위"
        case 8: return "장3도 아래"
        case 9: return "단3도 아래"
        case 10: return "온음 아래"
        default: return "반음 아래"
        }
    }

    /// Every label a step can have.
    static let labels: Set<String> = Set((0..<12).flatMap { up in
        [false, true].compactMap { minor in
            KeyMove(from: SongKey(root: 0, minor: false), to: SongKey(root: up, minor: minor))?.label
        }
    })

    /// 2: no seam to hide. 1: a usual step — a lift, a fourth, a fifth.
    /// 0: wants a bridge, an interlude or a pause.
    var ease: Int {
        if relative || up == 0 { return 2 }
        switch up {
        case 1, 2, 5, 7, 10, 11: return 1
        default: return 0
        }
    }
}

extension Tempo {
    /// 0 느림 … 2 빠름: where it stands on the flow's axis.
    var step: Int {
        switch self {
        case .slow: return 0
        case .medium: return 1
        case .fast: return 2
        }
    }
}

// MARK: - Neighbours

extension SongIndex.Built {

    enum Relation: String, CaseIterable, Identifiable {
        case together = "함께 불린 곡"
        case next = "이어 부르기 좋은 곡"
        case theme = "같은 주제"
        case key = "같은 키"
        var id: String { rawValue }
    }

    struct Neighbour: Identifiable {
        let entry: SongIndex.Entry
        let score: Double
        /// What connects them, said in a few words: 「같은 키」 「감사」
        /// 「3번 함께」.
        let reasons: [String]
        var id: String { entry.id }
    }

    /// The songs connected to `id`, by one kind of connection, best first.
    func neighbours(of id: String, by relation: Relation, limit: Int = 12) -> [Neighbour] {
        guard let song = entry(id) else { return [] }
        var found: [Neighbour] = []
        for other in entries where other.id != id {
            switch relation {
            case .together:
                let both = together[id]?[other.id] ?? 0
                guard both > 0 else { continue }
                let after = followed[id]?[other.id] ?? 0
                var reasons = ["\(both)번 함께"]
                if after > 0 { reasons.append("바로 다음 \(after)번") }
                found.append(.init(entry: other, score: Double(both + after * 2), reasons: reasons))
            case .theme:
                let shared = song.themes.filter(other.themes.contains)
                guard !shared.isEmpty else { continue }
                let score = Double(shared.count) * 2 + (other.isTeamSong ? 1 : 0) + (other.isNoted ? 0.5 : 0)
                found.append(.init(entry: other, score: score, reasons: shared))
            case .key:
                guard let key = song.key, other.key == key else { continue }
                var reasons = [key.name]
                if let pace = other.tempo { reasons.append(pace.rawValue) }
                found.append(.init(entry: other, score: (other.isTeamSong ? 2 : 0) + (other.isNoted ? 1 : 0),
                                   reasons: reasons))
            case .next:
                if let next = nextScore(from: song, to: other) { found.append(next) }
            }
        }
        return Array(found.sorted { $0.score != $1.score ? $0.score > $1.score : $0.entry.title < $1.entry.title }
            .prefix(limit))
    }

    /// How well `b` follows `a`: the team's habit, the key, the 빠르기 and
    /// what they are about. Nil when nothing is known to connect them.
    func nextScore(from a: SongIndex.Entry, to b: SongIndex.Entry) -> Neighbour? {
        var score = 0.0
        var reasons: [String] = []
        if let after = followed[a.id]?[b.id], after > 0 {
            score += Double(after) * 2
            reasons.append("팀이 \(after)번 이어 부름")
        } else if let both = together[a.id]?[b.id], both > 0 {
            score += Double(both) * 0.5
            reasons.append("\(both)번 함께")
        }
        if let move = KeyMove(from: a.key, to: b.key) {
            score += Double(move.ease) * 1.5
            if move.ease > 0 { reasons.append(move.label) }
            else { score -= 1 }
        }
        if let from = a.tempo, let to = b.tempo {
            let jump = abs(from.step - to.step)
            score += jump == 0 ? 1 : jump == 1 ? 0.5 : -1
            if jump == 0 { reasons.append(to.rawValue) }
        }
        let shared = a.themes.filter(b.themes.contains)
        score += Double(shared.count) * 1.2
        reasons += shared.prefix(2)
        guard score > 1, !reasons.isEmpty else { return nil }
        return Neighbour(entry: b, score: score, reasons: reasons)
    }
}

// MARK: - A set's flow

extension SongIndex.Built {

    struct Seam: Identifiable {
        let index: Int
        let move: KeyMove?
        /// Steps of 빠르기 crossed: 2 is 빠름 straight into 느림.
        let tempoJump: Int?
        var id: Int { index }

        /// What to get ready for between the two, if anything.
        var note: String? {
            var parts: [String] = []
            if let move, move.ease == 0 { parts.append("\(move.label) — 간주나 전조 준비") }
            if let tempoJump, tempoJump >= 2 { parts.append("빠르기 급변 — 멈춤이나 기도로 잇기") }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// Between each song and the next.
    func seams(_ set: [SongIndex.Entry]) -> [Seam] {
        guard set.count >= 2 else { return [] }
        return (0..<(set.count - 1)).map { i in
            let a = set[i], b = set[i + 1]
            let jump: Int? = {
                guard let x = a.tempo, let y = b.tempo else { return nil }
                return abs(x.step - y.step)
            }()
            return Seam(index: i, move: KeyMove(from: a.key, to: b.key), tempoJump: jump)
        }
    }

    /// Songs that would sit well between `a` and `b` — or after `a` at the
    /// end, or before `b` at the start — not already in the set.
    func bridges(after a: SongIndex.Entry?, before b: SongIndex.Entry?, excluding: Set<String>,
                 limit: Int = 8) -> [Neighbour] {
        var found: [Neighbour] = []
        for c in entries where !excluding.contains(c.id) {
            var score = 0.0
            var reasons: [String] = []
            if let a {
                guard let n = nextScore(from: a, to: c) else { continue }
                score += n.score
                reasons += n.reasons
            }
            if let b {
                guard let n = nextScore(from: c, to: b) else { continue }
                score += n.score
                for r in n.reasons where !reasons.contains(r) { reasons.append(r) }
            }
            if let from = a?.tempo, let to = b?.tempo, let mid = c.tempo,
               (min(from.step, to.step)...max(from.step, to.step)).contains(mid.step) {
                score += 1
            }
            if c.isTeamSong { score += 0.5 }
            // Two key steps said bare — 「온음 위 · 4도 위」 — do not say
            // which side is which; the path does: 「D → E → A」.
            var said = reasons.filter { !KeyMove.labels.contains($0) }
            let path = [a?.key, c.key, b?.key].enumerated()
                .filter { $0.offset == 1 || ($0.offset == 0 ? a != nil : b != nil) }
                .map { $0.element?.name ?? "?" }
            if c.key != nil { said.insert(path.joined(separator: " → "), at: 0) }
            var unique: [String] = []
            for reason in said where !unique.contains(reason) { unique.append(reason) }
            found.append(.init(entry: c, score: score, reasons: Array(unique.prefix(4))))
        }
        return Array(found.sorted { $0.score != $1.score ? $0.score > $1.score : $0.entry.title < $1.entry.title }
            .prefix(limit))
    }
}

// MARK: - Shelves

extension SongIndex.Built {

    enum Lens: String, CaseIterable, Identifiable {
        case latest = "최신"
        case theme = "주제"
        /// Songs made from a passage, by book and chapter — the catalog's,
        /// sung by the team or not (SongScripture, ScriptureLensView).
        case scripture = "말씀"
        case key = "키"
        case tempo = "빠르기"
        case slot = "자리"
        /// The whole 새찬송가 by number and topic, sung or not: a hymn is
        /// chosen by what is in the hymnal, not by what the feed has.
        case hymns = "찬송가"
        /// What the team sings — coming, often, resting, not yet. Shown
        /// as 「CCC 예배」 (user, 2026-11-27; 「부른 곡」 since 11-20, 「팀
        /// 기억」 before): see `title`.
        case memory = "부른 곡"
        /// The whole catalog: a pad between two axes whose flow the knobs
        /// join, and the hymnal, songbooks and teams' albums to look up
        /// (CatalogLensView). In place of Song Map (user, 2026-11-23).
        case catalog = "카탈로그"
        var id: String { rawValue }

        /// The name on its chip. Not the raw value: that is what a device
        /// has stored as the lens it was left on, and stays.
        var title: String { self == .memory ? "CCC 예배" : rawValue }

        /// The lenses there is a chip for, in order — for iPhone and iPad
        /// alike. Two are down (user, 2026-11-27):
        /// - 자리: 「현재 쓸모가 없으니 내리자」.
        /// - 빠르기: 「현재 정보가 없으니」 — few songs have a 빠르기 yet.
        ///   To come back when they do; its shelves are still made.
        ///
        /// 「CCC 예배」 leads (user, 2026-11-28): it holds the team's 콘티
        /// playlist and what the team sings, and it stood sixth — on an
        /// iPhone, cut off at the edge of the row.
        static let shown: [Lens] = [opening] + allCases.filter { $0 != opening && $0 != .slot && $0 != .tempo }

        /// The lens the 찬양 tab opens on until a person has chosen one,
        /// and the first chip — one answer, so the row and the page it
        /// opens on cannot come apart. A device that has chosen a lens
        /// stays on it.
        static let opening: Lens = .memory

        var symbol: String {
            switch self {
            case .latest: return "square.grid.2x2"
            case .theme:  return "tag"
            case .scripture: return "text.book.closed"
            case .key:    return "music.quarternote.3"
            case .tempo:  return "metronome"
            case .slot:   return "list.number"
            case .hymns:  return "book.closed"
            case .memory: return "calendar"
            case .catalog: return "point.3.connected.trianglepath.dotted"
            }
        }
    }

    struct Shelf: Identifiable {
        let title: String
        var subtitle: String? = nil
        let entries: [SongIndex.Entry]
        var id: String { title }
    }

    /// Team songs first — they are the ones a 콘티 is made of — then the
    /// leader has noted, then the rest as the feed has them.
    private func ranked(_ list: [SongIndex.Entry], now: Date) -> [SongIndex.Entry] {
        let order = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })
        return list.sorted { a, b in
            let x = a.timesSung(before: now), y = b.timesSung(before: now)
            if x != y { return x > y }
            if a.isNoted != b.isNoted { return a.isNoted }
            return (order[a.id] ?? 0) < (order[b.id] ?? 0)
        }
    }

    /// Every song the team has sung, the latest service's first — and in a
    /// service, in the order they were sung there: the opening song before
    /// the 헌신 찬양, as it was on the day (user, 2026-11-29: 「그 안에서는
    /// 순서를 지키자. 헌신찬양이 먼저 나오면 이상해」). It was by title
    /// within a day, which is no order anyone sang in. A song sung at
    /// several services stands at the latest one.
    func everSung(now: Date = Date()) -> [SongIndex.Entry] {
        var seen = Set<String>()
        var out: [SongIndex.Entry] = []
        for service in teamDays.reversed() where service.day <= now {
            for id in service.ids where seen.insert(id).inserted {
                if let entry = entry(id) { out.append(entry) }
            }
        }
        // A song with a day and no service to place it by — none is
        // expected — is not lost: after the rest, latest first.
        let rest = entries.compactMap { entry in
            seen.contains(entry.id) ? nil : entry.lastSung(before: now).map { (entry, $0) }
        }
        return out + rest.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.title < $1.0.title }.map(\.0)
    }

    func shelves(_ lens: Lens, now: Date = Date()) -> [Shelf] {
        switch lens {
        case .latest, .catalog, .hymns, .scripture:
            return []
        case .theme:
            var byTheme: [String: [SongIndex.Entry]] = [:]
            for entry in entries {
                for name in entry.themes { byTheme[name, default: []].append(entry) }
                for tag in entry.otherTags { byTheme[tag, default: []].append(entry) }
            }
            return byTheme
                .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
                .map { name, list in
                    let confirmed = list.filter { $0.confirmedThemes.contains(name) || $0.otherTags.contains(name) }.count
                    let lent = list.filter { $0.passageThemes.contains { $0.theme == name } }.count
                    let hymnal = list.filter { $0.hymnThemes.contains(name) }.count
                    var subtitle = confirmed > 0 ? "\(list.count)곡 · 확정 \(confirmed)" : "\(list.count)곡 · 제안"
                    if hymnal > 0 { subtitle += " · 찬송가 \(hymnal)" }
                    if lent > 0 { subtitle += " · 말씀으로 \(lent)" }
                    return Shelf(title: name, subtitle: subtitle, entries: ranked(list, now: now))
                }
        case .key:
            let byKey = Dictionary(grouping: entries.filter { $0.key != nil }, by: { $0.key! })
            return byKey
                .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
                .map { key, list in
                    let paces = Dictionary(grouping: list.compactMap(\.tempo), by: { $0 })
                    let detail = Tempo.allCases.compactMap { pace in paces[pace].map { "\(pace.rawValue) \($0.count)" } }
                    return Shelf(title: key.name, subtitle: (["\(list.count)곡"] + detail).joined(separator: " · "),
                                 entries: ranked(list, now: now))
                }
        case .tempo:
            return Tempo.allCases.compactMap { pace in
                let list = entries.filter { $0.tempo == pace }
                guard !list.isEmpty else { return nil }
                let keys = Set(list.compactMap(\.key)).sorted().map(\.name)
                return Shelf(title: pace.rawValue, subtitle: "\(list.count)곡" + (keys.isEmpty ? "" : " · " + keys.prefix(6).joined(separator: " ")),
                             entries: ranked(list, now: now))
            }
        case .slot:
            return SongIndex.Slot.allCases.compactMap { place in
                let list = entries.filter { $0.slots.contains(place) }
                guard !list.isEmpty else { return nil }
                return Shelf(title: place.rawValue, subtitle: "\(list.count)곡", entries: ranked(list, now: now))
            }
        case .memory:
            let calendar = Calendar.current
            let halfYear = calendar.date(byAdding: .month, value: -6, to: now) ?? now
            var shelves: [Shelf] = []
            let coming = entries.filter { $0.isComing(after: now) }
            if !coming.isEmpty { shelves.append(Shelf(title: "곧 부를 곡", entries: coming)) }
            let often = entries.filter { $0.timesSung(before: now) >= 2 }
                .sorted { $0.timesSung(before: now) > $1.timesSung(before: now) }
            if !often.isEmpty { shelves.append(Shelf(title: "자주 부른 곡", subtitle: "두 번 이상", entries: Array(often.prefix(30)))) }
            // Every song sung even once, the latest first — not only the
            // often sung (user, 2026-11-23).
            let ever = everSung(now: now)
            if !ever.isEmpty {
                shelves.append(Shelf(title: "한 번이라도 부른 곡", subtitle: "\(ever.count)곡 · 최근 부른 순", entries: ever))
            }
            let resting = entries.filter { entry in
                guard let last = entry.lastSung(before: now) else { return false }
                return last < halfYear && !entry.isComing(after: now)
            }.sorted { $0.timesSung(before: now) > $1.timesSung(before: now) }
            if !resting.isEmpty { shelves.append(Shelf(title: "한동안 안 부른 곡", subtitle: "6개월 넘게", entries: resting)) }
            let unsung = entries.filter { $0.isNoted && !$0.isTeamSong }
            if !unsung.isEmpty { shelves.append(Shelf(title: "아직 안 불러 본 곡", subtitle: "정해 두었지만 아직", entries: unsung)) }
            return shelves
        }
    }
}

// MARK: - Song Map

extension SongIndex.Built {

    /// What a song can be looked for by, on Song Map: pick one, split by
    /// another — 감사 split by key, or G split by theme.
    enum MapAxis: String, CaseIterable, Identifiable {
        case theme = "주제", key = "키", tempo = "빠르기"
        var id: String { rawValue }
    }

    /// What `entry` is on an axis: its themes, its key, its 빠르기 —
    /// 「모름」 where nothing is known, so no song falls out of a split.
    static func values(_ entry: SongIndex.Entry, on axis: MapAxis) -> [String] {
        switch axis {
        case .theme: return entry.themes.isEmpty ? [] : entry.themes
        case .key: return [entry.key?.name ?? unknown]
        case .tempo: return [entry.tempo?.rawValue ?? unknown]
        }
    }

    static let unknown = "모름"

    /// The choices on an axis, with how many songs each has: themes and
    /// keys the most first, 빠르기 in its own order; 「모름」 last.
    func mapChoices(_ axis: MapAxis) -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for entry in entries { for value in Self.values(entry, on: axis) { counts[value, default: 0] += 1 } }
        let order: (String, String) -> Bool = { a, b in
            if a == Self.unknown || b == Self.unknown { return b == Self.unknown && a != Self.unknown }
            if axis == .tempo {
                let steps = Tempo.allCases.map(\.rawValue)
                return (steps.firstIndex(of: a) ?? 9) < (steps.firstIndex(of: b) ?? 9)
            }
            return counts[a]! != counts[b]! ? counts[a]! > counts[b]! : a < b
        }
        return counts.keys.sorted(by: order).map { ($0, counts[$0]!) }
    }

    /// The songs with `value` on `axis`, in columns by `split` — each
    /// column's songs the team's most sung first, then those with a video.
    func mapColumns(_ axis: MapAxis, _ value: String, by split: MapAxis,
                    now: Date = Date()) -> [(name: String, entries: [SongIndex.Entry])] {
        var columns: [String: [SongIndex.Entry]] = [:]
        for entry in entries where Self.values(entry, on: axis).contains(value) {
            for name in Self.values(entry, on: split) { columns[name, default: []].append(entry) }
        }
        let order = mapChoices(split).map(\.name)
        return order.compactMap { name in
            guard let list = columns[name] else { return nil }
            return (name, list.sorted { a, b in
                let x = a.timesSung(before: now), y = b.timesSung(before: now)
                if x != y { return x > y }
                if a.videos.isEmpty != b.videos.isEmpty { return !a.videos.isEmpty }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            })
        }
    }
}

// MARK: - Six ways on from a song

extension SongIndex.Built {

    /// The ways to go on from a song. None is 「the」 next song: a leader
    /// wanders, and each way is a reason to (user, 2026-11-19).
    enum Direction: String, CaseIterable, Identifiable {
        case after = "뒤에 이어 부른"
        case before = "앞에 부른"
        case together = "같은 예배에 함께"
        /// After, before and in the same set at once: the order is a
        /// detail of one connection, not three (user, 2026-11-19).
        case sungWith = "콘티에서 함께 부른 곡"
        case confession = "같은 주제·말씀"
        case hands = "같은 작곡가·앨범·원곡"
        case sound = "키로 이어지는 곡"
        var id: String { rawValue }

        /// The ways a song's page shows, in this order.
        static let shown: [Direction] = [.sungWith, .confession, .hands, .sound]

        var symbol: String {
            switch self {
            case .after: return "arrow.right"
            case .before: return "arrow.left"
            case .together, .sungWith: return "square.stack"
            case .confession: return "text.quote"
            case .hands: return "person.crop.circle"
            case .sound: return "music.note"
            }
        }
    }

    /// One step on from a song, with the reason in words.
    struct Step: Identifiable {
        let entry: SongIndex.Entry
        /// 「우리 팀 3번 · 마커스 외 1팀」「헌신 · 감사」「E → A 4도 위」.
        let why: String
        /// How strong: times sung so, for the width of a line.
        let weight: Double
        var id: String { entry.id }
    }

    /// The steps one way from `id`, strongest first. 같은 손에서 needs the
    /// catalog and is made where the catalog is (SongIndexStore).
    func steps(_ direction: Direction, from id: String, limit: Int = 8) -> [Step] {
        guard let song = entry(id) else { return [] }
        var found: [Step] = []
        switch direction {
        case .after, .before:
            // The team's 순서 and other teams' sets, one song either side.
            var team: [String: Int] = [:]
            if direction == .after {
                team = followed[id] ?? [:]
            } else {
                for (other, next) in followed { if let times = next[id] { team[other] = times } }
            }
            var heard: [String: [SongIndex.SungSet]] = [:]
            for i in setsWith[id] ?? [] {
                let set = sets[i]
                for (at, sung) in set.songs.enumerated() where sung.id == id {
                    let other = direction == .after ? at + 1 : at - 1
                    guard set.songs.indices.contains(other), set.songs[other].id != id else { continue }
                    heard[set.songs[other].id, default: []].append(set)
                }
            }
            for other in Set(team.keys).union(heard.keys) {
                guard let next = entry(other) else { continue }
                var said: [String] = []
                if let times = team[other] { said.append("우리 팀 \(times)번") }
                if let sets = heard[other] { said.append(Self.who(sets)) }
                let weight = Double(team[other] ?? 0) * 3 + Double(heard[other]?.count ?? 0)
                found.append(Step(entry: next, why: said.joined(separator: " · "), weight: weight))
            }
        case .together:
            // In one service or one set, not side by side: the songs a
            // worship was made of.
            var team: [String: Int] = [:]
            for (other, both) in together[id] ?? [:] {
                let beside = (followed[id]?[other] ?? 0) + (followed[other]?[id] ?? 0)
                if both > beside { team[other] = both - beside }
            }
            var heard: [String: [SongIndex.SungSet]] = [:]
            for i in setsWith[id] ?? [] {
                let set = sets[i]
                let at = set.songs.firstIndex { $0.id == id } ?? 0
                for (n, sung) in set.songs.enumerated() where sung.id != id && abs(n - at) > 1 {
                    heard[sung.id, default: []].append(set)
                }
            }
            for other in Set(team.keys).union(heard.keys) {
                guard let next = entry(other) else { continue }
                var said: [String] = []
                if let times = team[other] { said.append("우리 예배 \(times)번") }
                if let sets = heard[other] { said.append(Self.who(sets)) }
                found.append(Step(entry: next, why: said.joined(separator: " · "),
                                  weight: Double(team[other] ?? 0) * 3 + Double(heard[other]?.count ?? 0)))
            }
        case .confession:
            for other in entries where other.id != id {
                let shared = song.themes.filter(other.themes.contains)
                guard !shared.isEmpty else { continue }
                let weight = Double(shared.count) * 2 + (other.isTeamSong ? 1 : 0) + (other.videos.isEmpty ? 0 : 0.3)
                    + Double(song.confirmedThemes.filter(other.confirmedThemes.contains).count)
                found.append(Step(entry: other, why: shared.prefix(3).joined(separator: " · "), weight: weight))
            }
        case .hands:
            return []
        case .sungWith:
            // One row a song: how it was sung with this one, the order said
            // as a detail — 「이 곡 다음 3번 · 같은 세트 2번 · 우리 팀」.
            var next: [String: Int] = [:], prev: [String: Int] = [:], same: [String: Int] = [:]
            var teams: [String: Set<String>] = [:], ours: Set<String> = []
            for (other, times) in followed[id] ?? [:] { next[other, default: 0] += times; ours.insert(other) }
            for (other, after) in followed { if let times = after[id] { prev[other, default: 0] += times; ours.insert(other) } }
            for (other, both) in together[id] ?? [:] {
                let beside = (followed[id]?[other] ?? 0) + (followed[other]?[id] ?? 0)
                if both > beside { same[other, default: 0] += both - beside; ours.insert(other) }
            }
            for i in setsWith[id] ?? [] {
                let set = sets[i]
                guard let at = set.songs.firstIndex(where: { $0.id == id }) else { continue }
                for (n, sung) in set.songs.enumerated() where sung.id != id {
                    switch n - at {
                    case 1: next[sung.id, default: 0] += 1
                    case -1: prev[sung.id, default: 0] += 1
                    default: same[sung.id, default: 0] += 1
                    }
                    if let channel = set.channel { teams[sung.id, default: []].insert(channel) }
                }
            }
            func times(_ n: Int?, _ label: String) -> String? {
                guard let n, n > 0 else { return nil }
                return n > 1 ? "\(label) \(n)번" : label
            }
            for other in Set(next.keys).union(prev.keys).union(same.keys) {
                guard let song = entry(other) else { continue }
                var line = [times(next[other], "이 곡 다음"), times(prev[other], "이 곡 앞"), times(same[other], "같은 세트")]
                    .compactMap { $0 }
                if ours.contains(other) { line.append("우리 팀") }
                if let names = teams[other], let first = names.sorted().first {
                    line.append(names.count > 1 ? "\(first) 외 \(names.count - 1)팀" : first)
                }
                let weight = Double(next[other] ?? 0) * 2 + Double(prev[other] ?? 0) * 1.5 + Double(same[other] ?? 0) * 0.5
                    + (ours.contains(other) ? 3 : 0)
                found.append(Step(entry: song, why: line.joined(separator: " · "), weight: weight))
            }
        case .sound:
            // A key a band moves to without a seam, and the same pace or the
            // same mode: what the ear would carry on with.
            guard let from = song.key else { return [] }
            for other in entries where other.id != id {
                guard let to = other.key, let move = KeyMove(from: from, to: to), move.ease >= 1 else { continue }
                let samePace = song.tempo != nil && song.tempo == other.tempo
                guard move.ease == 2 || samePace else { continue }
                var said = ["\(from.name) → \(to.name) \(Self.saying(move))"]
                if samePace, let pace = other.tempo { said.append(pace.rawValue) }
                let weight = Double(move.ease) + (samePace ? 1 : 0) + (other.isTeamSong ? 1 : 0)
                    + (other.videos.isEmpty ? 0 : 0.5) + (song.isHymn == other.isHymn ? 0.3 : 0)
                found.append(Step(entry: other, why: said.joined(separator: " · "), weight: weight))
            }
        }
        return Array(found.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.entry.title < $1.entry.title }
            .prefix(limit))
    }

    /// 「마커스 · 2026」; 「마커스 · 3번」; 「마커스 외 1팀 · 3번」.
    static func who(_ sets: [SongIndex.SungSet]) -> String {
        let newest = sets.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        let teams = Set(sets.compactMap(\.channel))
        let name = newest?.channel ?? "다른 팀"
        if sets.count == 1 {
            let year = newest?.date.map { Calendar.current.component(.year, from: $0) }.flatMap { $0 > 1990 ? " · \($0)" : nil } ?? ""
            return name + year
        }
        return (teams.count > 1 ? "\(name) 외 \(teams.count - 1)팀" : name) + " · \(sets.count)번"
    }

    /// 「4도 위, 전조 쉬움」 — the step and what it asks of the band.
    static func saying(_ move: KeyMove) -> String {
        switch move.ease {
        case 2: return move.label
        case 1: return "\(move.label), 전조 쉬움"
        default: return "\(move.label), 간주로 이어야"
        }
    }
}
