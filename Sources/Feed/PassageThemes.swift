//
//  PassageThemes.swift
//  SolaPraise
//
//  Themes lent between songs made from one passage: a song sung from
//  시편 18편 with nothing said of its theme takes what the other songs of
//  that psalm are known by — 「신뢰」, 「승리」 — so the 주제 lens finds it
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
//  A passage here is a chapter — 「시편 18편」 — as the 말씀 lens files it.
//
//  Foundation only: checked in Tools/check-song-index.swift.
//

import Foundation

enum PassageThemes {
    struct Song {
        let id: String
        /// Its chapters, as shown: 「시편 18편」, 「요한계시록 5장」.
        let chapters: [String]
        /// Themes known of it: confirmed, or the hymnal's or a publisher's.
        let facts: [String]
        /// Themes only read from its title or lyrics.
        let suggested: [String]
    }

    struct Lent: Equatable {
        let theme: String
        /// The chapter it came through.
        let chapter: String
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
            for chapter in Set(song.chapters) { byChapter[chapter, default: []].append(i) }
        }
        var out: [String: [Lent]] = [:]
        for (i, song) in songs.enumerated() {
            let own = Set(song.facts + song.suggested)
            // theme → (facts, suggestions, the chapter with most behind it)
            var support: [String: (facts: Int, read: Int, chapter: String, best: Int)] = [:]
            for chapter in song.chapters.uniqued() {
                var here: [String: (facts: Int, read: Int)] = [:]
                for j in byChapter[chapter] ?? [] where j != i {
                    for theme in Set(songs[j].facts) { here[theme, default: (0, 0)].facts += 1 }
                    for theme in Set(songs[j].suggested).subtracting(songs[j].facts) { here[theme, default: (0, 0)].read += 1 }
                }
                for (theme, count) in here where !own.contains(theme) {
                    let weight = count.facts * 2 + count.read
                    var total = support[theme] ?? (0, 0, chapter, weight)
                    total.facts += count.facts
                    total.read += count.read
                    if weight > total.best || (weight == total.best && chapter < total.chapter) {
                        total.best = weight
                        total.chapter = chapter
                    }
                    support[theme] = total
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
                .map { Lent(theme: $0.key, chapter: $0.value.chapter) }
            if !lent.isEmpty { out[song.id] = lent }
        }
        return out
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}

extension SongThemes {
    /// A hymnal's topic or a publisher's theme as one of the app's themes:
    /// 「탄생」 is 성탄, 「인도와 보호」 신뢰, 「Atonement」 십자가. nil for one
    /// that is none of them — 「성도의 생애」, 「교회」, 「Praise」 — rather
    /// than a guess: a topic that says little lends nothing.
    static func theme(forTopic topic: String) -> Theme? {
        if let theme = theme(forTag: topic) { return theme }
        let key = topic.trimmingCharacters(in: .whitespaces)
        return (topicThemes[key] ?? topicThemes[key.capitalized]).flatMap { byName[$0] }
    }

    private static let topicThemes: [String: String] = {
        var table: [String: String] = [:]
        let groups: [String: [String]] = [
            "경배": ["찬양과 경배", "경배와 찬양", "입례송", "Adoration", "Worship", "Presence", "Throne", "Sanctuary"],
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
                    "Healing", "Restoration", "Renewal", "Encouragement", "Calm", "Quietness"],
            "신뢰": ["인도와 보호", "주와 동행", "믿음과 확신", "신뢰와 확신", "Trust", "Faith", "Faithfulness",
                    "Assurance", "Confidence", "Refuge", "Rock", "Promises", "Guidance", "Anchor", "Shield",
                    "Shelter", "Cornerstone", "Belief"],
            "헌신": ["소명과 충성", "소명과 헌신", "헌신과 봉사", "봉사와 충성", "제자의도리", "제자의 길", "주를 본받음",
                    "Surrender", "Commitment", "Devotion", "Follow", "Submission", "Offering"],
            "승리": ["분투와 승리", "Victory", "Power", "Strength", "Declaration", "Proclamation", "Battle",
                    "Triumph", "Conquer", "Breakthrough"],
            "기쁨": ["Joy", "Celebration", "Rejoicing", "Dance", "Gladness", "Alleluia", "Shout"],
            "감사": ["감사의 생활", "축복과 감사", "Gratitude", "Thankfulness", "Thanksgiving"],
            "부활": ["Easter", "Resurrection", "Alive", "Second Coming", "Grave"],
            "성탄": ["탄생", "강림", "Christmas", "Christmas Eve", "Christmas Carol", "Christmas Worship", "Advent",
                    "Birth", "Incarnation"]
        ]
        for (theme, topics) in groups { for topic in topics { table[topic] = theme } }
        return table
    }()
}
