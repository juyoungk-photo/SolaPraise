//
//  SongThemes.swift
//  SolaPraise
//
//  What a song is about — 감사, 영광, 십자가 — read from its title and, where
//  a video's description carries them, its lyrics. A suggestion only: the
//  leader's word is the 태그 they note on a song, and a tag always wins.
//
//  WHY: songs listed newest-first are connected by nothing but when they
//  were uploaded. Preparing a 콘티 asks "what else is about 감사?", and
//  nothing could answer it. A score of themes, each with the words that say
//  it in a Korean worship song and in an English one, and a mood — where
//  it sits between 선포·축제 and 고백·묵상 — so a set's flow can be drawn.
//
//  Lyrics are read on the device and kept nowhere: what comes out is a
//  theme's name, never a line.
//
//  Foundation only: Tools/check-song-index.swift runs it.
//

import Foundation

enum SongThemes {

    struct Theme: Hashable, Identifiable {
        let name: String
        /// −1 고백·묵상 … +1 선포·축제.
        let mood: Double
        /// Words that say it in a title or a lyric, lowercased. Korean ones
        /// match anywhere in a word; Latin ones as whole words — 「king」 is
        /// not in 「making」.
        let words: [String]
        /// What a leader might write in the 태그 column for it.
        let aliases: [String]

        var id: String { name }
    }

    /// Short Korean words that are in too many other words are left out on
    /// purpose: 피 (피아노, 피난처), 불 (불러), 길 (길게), 주 (everything) —
    /// and 「worship」, which is in half the teams' names.
    static let all: [Theme] = [
        Theme(name: "감사", mood: 0.3,
              words: ["감사", "고마우", "고맙", "thank", "grateful", "thanksgiving"],
              aliases: ["감사", "추수감사", "감사절"]),
        Theme(name: "영광", mood: 0.6,
              words: ["영광", "존귀", "위엄", "높임", "거룩", "만왕", "왕이신", "왕 되신", "주권", "광대",
                      "glory", "holy", "majesty", "worthy", "king of kings"],
              aliases: ["영광", "송영", "찬미"]),
        Theme(name: "경배", mood: -0.5,
              words: ["경배", "임재", "엎드", "주 앞에", "보좌", "예배하", "presence", "bow down"],
              aliases: ["경배", "임재", "예배"]),
        Theme(name: "십자가", mood: -0.4,
              words: ["십자가", "보혈", "갈보리", "어린양", "대속", "구속", "못 박", "흘리신", "cross", "blood",
                      "calvary", "lamb", "redeem"],
              aliases: ["십자가", "보혈", "고난", "고난주간", "성찬"]),
        Theme(name: "은혜", mood: -0.3,
              words: ["은혜", "자비", "긍휼", "grace", "mercy"],
              aliases: ["은혜", "긍휼"]),
        Theme(name: "사랑", mood: 0,
              words: ["사랑", "love"],
              aliases: ["사랑"]),
        Theme(name: "성령", mood: 0.2,
              words: ["성령", "기름 부", "생수", "단비", "부흥", "holy spirit", "spirit", "revival"],
              aliases: ["성령", "오순절", "부흥"]),
        Theme(name: "회개", mood: -0.9,
              words: ["회개", "고백", "용서", "상한 마음", "정결", "씻기", "죄", "repent", "forgive", "confess"],
              aliases: ["회개", "고백", "정결"]),
        Theme(name: "위로", mood: -0.6,
              words: ["위로", "평안", "소망", "안식", "눈물", "치유", "회복", "peace", "hope", "rest", "heal", "comfort"],
              aliases: ["위로", "평안", "소망", "치유", "회복"]),
        Theme(name: "신뢰", mood: -0.2,
              words: ["신뢰", "믿음", "의지", "인도", "목자", "반석", "피난처", "약속", "신실", "faithful", "trust",
                      "faith", "shepherd", "refuge", "promise"],
              aliases: ["신뢰", "믿음", "인도"]),
        Theme(name: "헌신", mood: -0.1,
              words: ["헌신", "결단", "따르", "살리라", "가리라", "부르심", "보내소서", "순종", "쓰임", "surrender",
                      "follow", "send me"],
              aliases: ["헌신", "결단", "순종"]),
        Theme(name: "승리", mood: 0.8,
              words: ["승리", "이기", "능력", "선포", "외치", "일어나", "군대", "victory", "power", "mighty", "shout"],
              aliases: ["승리", "선포"]),
        Theme(name: "기쁨", mood: 1,
              words: ["기쁨", "기뻐", "즐거", "춤", "할렐루야", "찬양하라", "손뼉", "축제", "joy", "rejoice",
                      "dance", "celebrate", "hallelujah"],
              aliases: ["기쁨", "축제", "축하"]),
        Theme(name: "부활", mood: 0.5,
              words: ["부활", "다시 사", "살아나", "재림", "다시 오", "risen", "resurrection"],
              aliases: ["부활", "재림", "부활절"]),
        Theme(name: "성탄", mood: 0,
              words: ["성탄", "탄생", "베들레헴", "구유", "임마누엘", "아기 예수", "christmas", "bethlehem", "emmanuel"],
              aliases: ["성탄", "성탄절", "크리스마스", "대림"]),
        // Added 2026-11-22 (user: 「주제는 늘릴 수 있을 것 같아」), from the
        // catalog's topics that fitted none of the fifteen — 구원, 선교,
        // 교회, 천국, 창조, 기도 the most common — and the two a passage
        // gives that nothing above says: 빌립보서 2장's 겸손 and 성육신.
        Theme(name: "구원", mood: 0.3,
              words: ["구원", "건지", "salvation", "savior", "saviour", "saved", "redeemer"],
              aliases: ["구원", "영접", "거듭남"]),
        Theme(name: "겸손", mood: -0.7,
              words: ["겸손", "낮아지", "낮추", "온유", "humble", "humility", "meek"],
              aliases: ["겸손", "온유"]),
        Theme(name: "성육신", mood: -0.2,
              words: ["성육신", "육신이 되", "육신을 입", "종의 형체", "사람이 되", "incarnation", "became flesh"],
              aliases: ["성육신"]),
        Theme(name: "선교", mood: 0.6,
              words: ["선교", "열방", "땅 끝", "땅끝", "복음을 전", "모든 민족", "nations", "mission", "go and tell"],
              aliases: ["선교", "전도", "열방", "세계선교"]),
        // Not 「교회」 or 「church」 as words: a video's description names
        // the church that sang it (「…교회 주일예배」, 「… Church」), and
        // every such song came out 교회. The topic and the tag still say it.
        Theme(name: "교회", mood: 0.2,
              words: ["주의 몸 된", "공동체", "한 몸", "하나 되", "body of christ", "unity"],
              aliases: ["교회", "공동체", "교제", "연합"]),
        Theme(name: "천국", mood: 0.4,
              words: ["천국", "하늘나라", "하나님 나라", "새 하늘", "새 예루살렘", "본향", "heaven", "kingdom come",
                      "new jerusalem"],
              aliases: ["천국", "하나님 나라", "본향"]),
        Theme(name: "창조", mood: 0.6,
              words: ["창조", "지으신", "만드신", "하늘과 땅", "creation", "creator", "all creation"],
              aliases: ["창조", "창조주", "자연"]),
        Theme(name: "기도", mood: -0.7,
              words: ["기도", "간구", "부르짖", "들으소서", "prayer", "pray", "hear my cry"],
              aliases: ["기도", "간구", "중보"])
    ]

    static let byName: [String: Theme] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    /// How a theme read of a song on the developer's Mac came to be said
    /// (Tools/judge-song-themes.py): kept with the song, and said beside
    /// the theme, so a reading is never taken for the leader's word or the
    /// hymnal's (user, 2026-11-30: 「주제가 나온 경위에 대해서도 곡의
    /// 메타정보가 기억하게」).
    enum Reading: String, Equatable {
        /// Read from the song's lyrics, as a video of it carries them.
        case lyrics
        /// No lyrics to read: the model knows the song.
        case known

        /// Beside a theme, on a chip.
        var mark: String { self == .lyrics ? "가사" : "AI" }
        /// As a sentence.
        var phrase: String {
            self == .lyrics ? "AI가 이 곡의 가사를 읽고 붙인 주제" : "가사 없이, AI가 아는 곡이어서 붙인 주제"
        }
    }

    /// What a title alone says, beside `words`.
    ///
    /// WHY: three songs in five had no theme at all (user, 2026-11-29:
    /// 「이게 현재 취약점이네」), and among them songs every team sings
    /// whose titles say it plainly in a form the words above miss:
    /// 「예배합니다」 is not 「예배하」, 「나는 믿네」 not 「믿음」, 「나는 주만
    /// 높이리」 not 「높임」. Chosen from the catalog's titles that read as
    /// nothing, each word looked at with the titles it reaches; left out
    /// were the ones that say little or two things — 「찬양해」 and 「노래해」
    /// (every song is one), 「생명」, 「그날」, 「오소서」, 「바람」. A title
    /// ending 「…소서」 is asked of God: 기도, the last theme of the list,
    /// so it leads only where the title says nothing else.
    private static let titleSays: [String: [String]] = [
        "경배": ["예배합", "예배해", "예배자", "예배를", "예배로", "예배는", "의 예배", "예배 드", "예배드", "가까이",
                "주의 얼굴", "얼굴을 구", "임하소서", "임하시", "worship you", "draw near", "draw me"],
        "영광": ["높이세", "높이리", "높이며", "높일", "높으신", "왕의 왕", "나의 왕", "우리 왕", "왕께", "호산나",
                "송축", "hosanna", "exalt", "exalted", "lift your name", "how great"],
        "신뢰": ["믿", "붙드", "붙들", "함께 하시", "함께하시", "지키시", "believe", "faithfulness"],
        "위로": ["두려워", "두려움", "새 힘", "염려", "수고하고 무거운", "괜찮"],
        "기도": ["소서", "구하오", "구합니다"],
        "부활": ["alive"],
        "천국": ["주의 나라", "그 나라", "아버지의 나라"],
        "헌신": ["드리리", "주께 드리", "내 삶"],
        "은혜": ["선하신", "선하심", "좋으신", "goodness", "is good", "so good"],
        "구원": ["자유", "freedom", "set me free"],
        "창조": ["만물"],
        "선교": ["가서 전하", "전하라", "전하세", "전하는", "증인", "세상을 향", "민족"]
    ]

    /// Every theme with all a title may say it by, in the order of `all`.
    private static let inTitles: [(name: String, words: [String])] = all.map {
        ($0.name, $0.words + (titleSays[$0.name] ?? []))
    }

    /// A song's 태그 with `theme` said — added under the theme's own name,
    /// unless a tag already means it (「보혈」 is 십자가 already).
    static func tags(_ tags: [String], adding theme: String) -> [String] {
        guard byName[theme] != nil, !tags.contains(where: { self.theme(forTag: $0)?.name == theme }) else { return tags }
        return tags + [theme]
    }

    /// A song's 태그 without `theme`: every tag that means it goes, the
    /// rest — 입례, 찬송가 — stays as written.
    static func tags(_ tags: [String], removing theme: String) -> [String] {
        tags.filter { self.theme(forTag: $0)?.name != theme }
    }

    /// A tag as the theme it names — 「결단」 is 헌신, 「#보혈」 is 십자가 — or
    /// nil for a tag that is not one: 「찬송가」, 「입례」.
    static func theme(forTag tag: String) -> Theme? {
        let text = tag.trimmingCharacters(in: CharacterSet(charactersIn: " #")).lowercased()
        guard !text.isEmpty else { return nil }
        return all.first { $0.name == text || $0.aliases.contains(text) }
    }

    /// The themes a piece of text says, with how many times.
    static func hits(in text: String) -> [String: Int] {
        let lower = text.lowercased()
        var found: [String: Int] = [:]
        for theme in all {
            var count = 0
            for word in theme.words {
                count += occurrences(of: word, in: lower)
            }
            if count > 0 { found[theme.name] = count }
        }
        return found
    }

    /// Themes a title names, in the order of `all` — by the words a lyric
    /// says them with, and by those only a title does (`titleSays`).
    static func inTitle(_ title: String) -> [String] {
        let lower = title.lowercased()
        return inTitles.filter { theme in theme.words.contains { occurrences(of: $0, in: lower) > 0 } }.map(\.name)
    }

    /// The lines of a description that read as lyrics: not a link, a
    /// credit, a hashtag or the channel's sign-off. `boilerplate` is the
    /// lines this channel puts under every video, which say nothing about
    /// this song.
    static func lyricLines(_ description: String, boilerplate: Set<String> = []) -> [String] {
        description.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard line.count >= 4, line.count <= 80, !boilerplate.contains(line) else { return false }
                let lower = line.lowercased()
                if creditMarks.contains(where: { lower.contains($0) }) { return false }
                // A line with letters in it, not a row of symbols.
                return line.unicodeScalars.contains { CharacterSet.letters.contains($0) }
            }
    }

    private static let creditMarks = [
        "http", "www.", "@", "#", ":", "|", "©", "℗", "instagram", "youtube", "facebook", "구독", "후원", "문의",
        "credit", "vocal", "piano", "drum", "guitar", "bass", "keys", "mix", "master", "record", "produc",
        "작사", "작곡", "편곡", "영상", "촬영", "음향", "연주", "copyright", "ccli", "all rights", "license",
        "lyrics", "가사", "→", "▶", "▷", "■", "※"
    ]

    /// A word's count in already-lowercased text. Latin words only at word
    /// edges; Korean ones anywhere, since they take endings.
    static func occurrences(of word: String, in lower: String) -> Int {
        let isLatin = word.unicodeScalars.allSatisfy { $0.isASCII }
        if !isLatin {
            return lower.components(separatedBy: word).count - 1
        }
        var count = 0
        var searchRange = lower.startIndex..<lower.endIndex
        while let found = lower.range(of: word, range: searchRange) {
            let before = found.lowerBound == lower.startIndex ? nil : lower[lower.index(before: found.lowerBound)]
            let after = found.upperBound == lower.endIndex ? nil : lower[found.upperBound]
            if !(before?.isLetter ?? false) && !(after?.isLetter ?? false) { count += 1 }
            searchRange = found.upperBound..<lower.endIndex
        }
        return count
    }

    /// Where a set of themes sits between 고백 (−1) and 선포 (+1); nil with
    /// none to go by. The first themes count most.
    static func mood(_ themes: [String]) -> Double? {
        var total = 0.0, weight = 0.0
        for (index, name) in themes.enumerated() {
            guard let theme = byName[name] else { continue }
            let w = 1.0 / Double(index + 1)
            total += theme.mood * w
            weight += w
        }
        return weight > 0 ? total / weight : nil
    }
}
