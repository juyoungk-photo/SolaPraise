//
//  PassageThemes.swift
//  SolaPraise
//
//  Themes lent between songs made from one passage: a song sung from
//  시편 23:1 with nothing said of its theme takes what the other songs of
//  that verse are known by — 「신뢰」, 「위로」 — so the 주제 lens finds it
//  beside them.
//
//  WHY: songs from one passage are one kind of song (user, 2026-11-20:
//  「그것이 주제랑 연결되고 … 같은 종류의 song으로 인식될 수도 있어」),
//  and most songs have no theme said of them at all. A passage is a
//  better guess than none, and a fact of another song, not a word read
//  out of a title.
//
//  What lends: a theme a leader confirmed, or one a hymnal or publisher
//  files the song under (SongThemes.theme(forTopic:)) — one such song is
//  enough. A theme only read from another song's lyrics, or one of a song
//  filed under many (a publisher's list of twenty), lends only when two
//  songs of the passage say it. A song takes two themes at most, the
//  best supported first, and never one it has already. A lent theme is a
//  suggestion: shown dashed, with the passage it came from, and never a
//  confirmed one.
//
//  One passage means the same verses: two songs meet where their verses
//  overlap — 23:1-6 and 23:4 do, 23:1 and 23:4 do not — and a song
//  printed over a whole chapter meets only another over that chapter. A
//  chapter is too big a unit: its verses can say different things (user,
//  2026-11-21: 「같은 장이라도 절까지 같지 않으면 주제가 다를 수 있어」).
//
//  Foundation only: checked in Tools/check-song-index.swift.
//

import Foundation

enum PassageThemes {
    /// One passage a song is made from.
    struct Passage: Hashable {
        /// Its book and chapter, as one key: 「시편 23편」.
        let chapter: String
        /// Its verses; nil for the whole chapter.
        let verses: Set<Int>?
        /// As shown with a lent theme: 「시편 23:1」.
        let display: String

        init(chapter: String, verses text: String?, display: String) {
            self.chapter = chapter
            self.verses = text.map(PassageThemes.verses)
            self.display = display
        }

        /// The same verses: overlapping ones of one chapter, or the whole
        /// chapter both.
        func meets(_ other: Passage) -> Bool {
            guard chapter == other.chapter else { return false }
            switch (verses, other.verses) {
            case (nil, nil): return true
            case let (a?, b?): return !a.isDisjoint(with: b)
            default: return false
            }
        }
    }

    struct Song {
        let id: String
        let passages: [Passage]
        /// Themes known of it: confirmed, or the hymnal's or a publisher's.
        let facts: [String]
        /// Themes only read from its title or lyrics.
        let suggested: [String]
    }

    struct Lent: Equatable {
        let theme: String
        /// The song's own passage it came through: 「시편 23:1」.
        let passage: String
        /// How much stands behind it: two for each song that is known to
        /// be of the theme, one for each it is only read of.
        var weight: Int = 0
    }

    /// What a lent theme needs behind it to be the only thing known of a
    /// song (`weight`): two songs that agree, one of them a fact. One
    /// hymn filed under 「강림」 that cites 창세기 15:1 made a song about a
    /// shield a 성탄 song.
    static let agreed = 3

    /// The themes a song with none of its own takes from what its passage
    /// lends: those two songs agree on.
    static func taken(_ lent: [Lent]?) -> [String] {
        (lent ?? []).filter { $0.weight >= agreed }.map(\.theme)
    }

    /// 「1-6」「11,14」「1-3,5」 as verse numbers; empty for one not read,
    /// which meets nothing.
    static func verses(_ text: String) -> Set<Int> {
        var out: Set<Int> = []
        for part in text.split(separator: ",") {
            let ends = part.split(whereSeparator: { "-–~".contains($0) })
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let first = ends.first, let last = ends.last, first <= last, last - first < 200 else { return [] }
            out.formUnion(first...last)
        }
        return out
    }

    static let most = 2

    /// A song filed under more of the app's themes than this says little
    /// of any one: a publisher lists twenty for a song.
    static let specific = 3

    /// A song's hymnal topics or publisher themes as the app's themes: facts
    /// when they are few — a hymn filed under 「탄생」 — readings when they
    /// are many, lending only where another song agrees.
    static func themes(fromTopics topics: [String]) -> (facts: [String], read: [String]) {
        var names: [String] = []
        for topic in topics {
            if let name = SongThemes.theme(forTopic: topic)?.name, !names.contains(name) { names.append(name) }
        }
        return names.count <= specific ? (names, []) : ([], names)
    }

    /// For each song, the themes its passages lend it, the best supported
    /// first; songs given nothing are left out.
    static func lend(_ songs: [Song]) -> [String: [Lent]] {
        var byChapter: [String: [Int]] = [:]
        for (i, song) in songs.enumerated() {
            for chapter in Set(song.passages.map(\.chapter)) { byChapter[chapter, default: []].append(i) }
        }
        var out: [String: [Lent]] = [:]
        for (i, song) in songs.enumerated() {
            let own = Set(song.facts + song.suggested)
            // Each other song once, at the first of this song's passages
            // it meets.
            var mates: [(song: Int, at: String)] = []
            let near = Set(song.passages.flatMap { byChapter[$0.chapter] ?? [] }).subtracting([i]).sorted()
            for j in near {
                if let at = song.passages.first(where: { mine in songs[j].passages.contains(where: mine.meets) }) {
                    mates.append((j, at.display))
                }
            }
            // theme → (facts, readings, the passage with most behind it)
            var support: [String: (facts: Int, read: Int, at: [String: Int])] = [:]
            for mate in mates {
                let other = songs[mate.song]
                for theme in Set(other.facts) where !own.contains(theme) {
                    support[theme, default: (0, 0, [:])].facts += 1
                    support[theme, default: (0, 0, [:])].at[mate.at, default: 0] += 2
                }
                for theme in Set(other.suggested).subtracting(other.facts) where !own.contains(theme) {
                    support[theme, default: (0, 0, [:])].read += 1
                    support[theme, default: (0, 0, [:])].at[mate.at, default: 0] += 1
                }
            }
            let lent = support
                .filter { $0.value.facts >= 1 || $0.value.read >= 2 }
                .sorted { a, b in
                    let x = a.value.facts * 2 + a.value.read, y = b.value.facts * 2 + b.value.read
                    if x != y { return x > y }
                    // As well supported: a fact before a reading.
                    return a.value.facts != b.value.facts ? a.value.facts > b.value.facts : a.key < b.key
                }
                .prefix(most)
                .map { theme, total in
                    let at = total.at.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? ""
                    return Lent(theme: theme, passage: at, weight: total.facts * 2 + total.read)
                }
            if !lent.isEmpty { out[song.id] = lent }
        }
        return out
    }
}

extension SongThemes {
    /// A hymnal's topic or a publisher's theme as one of the app's themes:
    /// 「탄생」 is 성탄, 「인도와 보호」 신뢰, 「Atonement」 십자가. nil for one
    /// that is none of them — 「성도의 생애」, 「교회」, 「Praise」 — rather
    /// than a guess: a topic that says little lends nothing.
    static func theme(forTopic topic: String) -> Theme? {
        let key = topic.trimmingCharacters(in: .whitespaces)
        // A songbook's section, not what a song says: 「경배와 찬양」 holds
        // every kind of song. As a leader's 태그 「예배」 is 경배; as a
        // topic it is the section.
        guard !sections.contains(key) else { return nil }
        if let theme = theme(forTag: key) { return theme }
        return (topicThemes[key] ?? topicThemes[key.capitalized]).flatMap { byName[$0] }
    }

    private static let sections: Set<String> = [
        "경배와 찬양", "찬양과 경배", "예배", "찬양", "입례송", "Worship", "Praise", "Hymn", "Modern Hymn", "Singing"
    ]

    private static let topicThemes: [String: String] = {
        var table: [String: String] = [:]
        let groups: [String: [String]] = [
            "경배": ["Adoration", "Presence", "Throne", "Sanctuary"],
            "영광": ["송영과 영창", "Glory", "Majesty", "Holiness", "Exaltation", "Kingship", "King", "Almighty",
                    "Worthiness", "Greatness", "Reign", "Crown", "His Name"],
            "사랑": ["Love", "Love Of God"],
            "은혜": ["은혜와 사랑", "Grace", "Mercy", "Compassion", "Goodness"],
            "십자가": ["속죄", "성찬", "Cross", "Crucifixion", "Calvary", "Blood", "Atonement", "Lamb", "Sacrifice",
                     "Good Friday", "Lent", "Nails", "Communion"],
            "성령": ["Holy Spirit", "Spirit", "Pentecost", "Revival", "Fire", "Rain"],
            "회개": ["회개와 용서", "회개와 사죄", "성결", "성결한 생활", "거룩한 생활", "Forgiveness", "Cleansing",
                    "Cleanse", "Wash", "Pardon", "Sin", "Broken"],
            "위로": ["평안과 위로", "미래와 소망", "소망", "신유", "신유의 권능", "Comfort", "Peace", "Hope", "Rest",
                    "Healing", "Restoration", "Renewal", "Encouragement", "Calm", "Quietness", "시련과 극복"],
            "신뢰": ["인도와 보호", "주와 동행", "믿음과 확신", "신뢰와 확신", "Trust", "Faith", "Faithfulness",
                    "Assurance", "Confidence", "Refuge", "Rock", "Promises", "Guidance", "Anchor", "Shield",
                    "Shelter", "Cornerstone", "Belief"],
            "헌신": ["소명과 충성", "소명과 헌신", "헌신과 봉사", "봉사와 충성", "제자의도리", "제자의 길", "주를 본받음",
                    "Surrender", "Commitment", "Devotion", "Follow", "Submission", "Offering", "헌금", "봉헌"],
            "승리": ["분투와 승리", "Victory", "Power", "Strength", "Declaration", "Proclamation", "Battle",
                    "Triumph", "Conquer", "Breakthrough"],
            "기쁨": ["Joy", "Celebration", "Rejoicing", "Dance", "Gladness", "Alleluia", "Shout"],
            "감사": ["감사의 생활", "축복과 감사", "Gratitude", "Thankfulness", "Thanksgiving"],
            "부활": ["Easter", "Resurrection", "Alive", "Second Coming", "Grave"],
            "성탄": ["탄생", "강림", "Christmas", "Christmas Eve", "Christmas Carol", "Christmas Worship", "Advent",
                    "Birth"],
            "구원": ["구원", "부르심과 영접", "거듭남", "Salvation", "Savior", "Saviour", "Redeemer", "Redemption",
                    "Saved", "Born Again"],
            "겸손": ["겸손", "Humility", "Humble", "Meekness"],
            "성육신": ["성육신", "Incarnation", "Emmanuel"],
            "선교": ["전도와 선교", "세계선교", "전도", "Missions", "Mission", "Evangelism", "Nations", "Great Commission"],
            "교회": ["교회", "성도의 교제", "Church", "Unity", "Community", "Fellowship", "Body Of Christ"],
            "천국": ["천국", "하나님 나라", "Heaven", "Eternity", "Eternal Life", "Kingdom", "New Jerusalem"],
            "창조": ["창조주", "창조", "창조와 섭리", "섭리", "자연과 환경", "Creation", "Creator", "Nature"],
            "기도": ["기도와 간구", "영창과 기도송", "Prayer", "Intercession"]
        ]
        for (theme, topics) in groups { for topic in topics { table[topic] = theme } }
        return table
    }()
}
