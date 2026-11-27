//
//  SongSearchSuggestions.swift
//  SolaPraise
//
//  What to search next, from the song that is playing.
//
//  Not a general search box. Every suggestion here leads back to the same
//  four things — a 찬양, a passage of 성경, a 말씀 or 설교, a 기도 — because
//  the question being answered is "where does this song lead", not "what
//  else is on YouTube".
//
//    제목       other versions of this song
//    찬송가 N장  every recording of a hymn, which the title alone misses
//    중심 가사   the line the song keeps returning to, which finds both this
//              song and others that make the same confession
//    첫소절      how most people remember a song they cannot name
//    말씀       the passage the song is built on, which leads to readings
//              and sermons on it
//
//  WHERE THE LYRICS COME FROM: the video's own description. Worship teams
//  very often paste the lyrics there, and that is the only source the app
//  uses — nothing is scraped, nothing is fetched from a lyrics site. When a
//  description has no lyrics, 중심 가사 and 첫소절 simply do not appear.
//
//  Pure string handling, so it can be checked without a device. See
//  Tools/check-song-suggestions.swift.
//

import Foundation

struct SongSearchSuggestion: Identifiable, Equatable {
    enum Kind: String { case title, hymn, hook, firstLine, scripture }

    let kind: Kind
    /// What the chip says.
    let label: String
    /// What is searched.
    let query: String

    var id: String { kind.rawValue + query }

    var caption: String {
        switch kind {
        case .title:     return "다른 버전"
        case .hymn:      return "찬송가"
        case .hook:      return "중심 가사"
        case .firstLine: return "첫소절"
        case .scripture: return "말씀"
        }
    }
}

enum SongSearchSuggestions {

    /// - song: the song as a person named it (SongTitleChoices, a 순서's
    ///   title) — searched for instead of what the title reads as.
    static func make(title: String, description: String?,
                     channel: String? = nil, song: String? = nil) -> [SongSearchSuggestion] {
        var out: [SongSearchSuggestion] = []
        var seen = Set<String>()

        func add(_ kind: SongSearchSuggestion.Kind, _ text: String) {
            let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard query.count >= 2 else { return }
            // Two suggestions that search the same thing are one suggestion.
            // 첫소절 is very often the title — 「어려운 일 당할 때」 starts
            // with 어려운 일 당할 때 — and offering both is offering one twice.
            let key = normalised(query)
            guard !seen.contains(where: { $0 == key || $0.contains(key) || key.contains($0) })
            else { return }
            seen.insert(key)
            out.append(SongSearchSuggestion(kind: kind, label: query, query: query))
        }

        // A medley names two songs; both are worth searching. A song named
        // by a person stands in for the reading — which is what was wrong.
        if let song, !song.trimmingCharacters(in: .whitespaces).isEmpty {
            add(.title, song)
        } else {
            for song in songTitles(title: title, description: description ?? "", channel: channel) {
                add(.title, song)
            }
        }

        let corpus = title + "\n" + (description ?? "")
        // The title's number first: a description can mention others —
        // 「찬송가 1장부터 645장까지」 is a channel's blurb, not this song.
        if let hymn = hymnNumber(in: title) ?? hymnNumber(in: description ?? "") {
            add(.hymn, "찬송가 \(hymn)장")
        }

        // Lines that name the team or the channel are not lyrics, however
        // much they read like one — 「어노인팅 채널」, 「마커스 목요예배」.
        let team = teamWords(channel: channel)
        let notTeam: (String) -> Bool = { line in !mentionsTeam(line, team) }
        let lyrics = lyricLines(in: description ?? "").filter(notTeam)
        if let hook = mostRepeated(lyrics) { add(.hook, hook) }
        if let first = lyricBlock(in: description ?? "").first(where: notTeam) {
            add(.firstLine, first)
        }

        if let passage = ScriptureReferenceText.passage(in: corpus) {
            add(.scripture, passage)
        }
        return out
    }

    // MARK: - Title

    /// The song (or songs, for a medley) a video is of, best first. Empty
    /// when the title names no song at all — a service stream, a teaser.
    ///
    /// The title is cut at every separator teams use, and each part is
    /// judged on its own. Keeping simply the part before the first
    /// separator — the old rule — was right for 「은혜 | 손경민」 and wrong
    /// for most of a real feed, measured on 96 recent uploads:
    ///
    ///   간미연 - 너 근심 걱정 말아라 | Delivery Project   → the singer
    ///   출근길에 딱 - 선하신 목자                          → the headline
    ///   은밀한 곳 조용한 곳에ㅣANOINTING CLIP             → kept 「ㅣANOINTING CLIP」
    ///   2026_1001ㅣ어노인팅목요예배ㅣ인도_ 소병찬          → a service, not a song
    ///   01. 은혜                                           → the track number
    ///
    /// The description settles the hard ones. Teams tag the song itself
    /// (#선하신목자), open with its title, and list singers in credits —
    /// so a part that matches a hashtag or the first line wins, and one
    /// that appears in a credit line is a person.
    ///
    /// And where the app knows songs apart from this video — the song
    /// catalog — a part that is one of them is the song (isKnownSong):
    /// 「기타 한 대로 경쾌하게 - 선하신 목자」 has a headline and a hymn,
    /// and only knowing the hymn tells which is which.
    static func songTitles(title: String, description: String, channel: String?) -> [String] {
        // Split BEFORE the compatibility mapping that turns 𝑳𝒊𝒗𝒆 into
        // Live: it also turns the 「ㅣ」 teams use as a bar into a different
        // character, and 「은밀한 곳 조용한 곳에ㅣANOINTING CLIP」 stopped
        // splitting at all.
        // (The canonical mapping is another matter: it only writes
        // separate jamo as whole syllables, which every test here needs.)
        let text = title.precomposedStringWithCanonicalMapping
        let team = teamWords(channel: channel)
        let tags = hashtags(in: text + "\n" + description)
        let firstLine = description.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") && !$0.lowercased().contains("http") }
            .map(normalised) ?? ""
        let credits = creditLines(in: description).map(normalised)

        // Hashtag-only titles: 「#깨끗한손주옵소서 #giveuscleanhands」.
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            let words = text.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            // A date among the tags: 「#어디사역 #어느교회 260530」 is a visit.
            if words.contains(where: { !$0.isEmpty && $0.allSatisfy(\.isNumber) }) { return [] }
            if let korean = words.first(where: { hangulShare(of: $0) > 0.5 }) { return [korean] }
            return words.first.map { [$0] } ?? []
        }

        // A title in quotes is the song, whatever surrounds it:
        // 「찬송가 543장 | '어려운 일 당할 때' 피아노 찬송가 연주」.
        // Cleaned as any part is: 「'곡 (with. 누구)' Live Clip」 is the
        // song, not the song and its guest.
        var quotedSong: String?
        if let quoted = quotedTitle(in: text), !isPackaging(quoted, team: team) {
            var hymn = false
            let song = cleanPart(quoted, hymn: &hymn)
            // 「'… (영원한 찬미)'」, 「'愛 (사랑)'」: the Korean title in
            // parentheses, beside one in another script.
            let korean = asides(in: quoted).map { cleanPart($0, hymn: &hymn) }
                .first { hangulShare(of: $0) >= 0.6 && $0.count >= 2 && !isPackaging($0, team: team) }
            if song.count >= 2, hangulShare(of: song) >= 0.5 || korean == nil, !isPackaging(song, team: team) {
                quotedSong = song
            } else if let korean {
                quotedSong = korean
            }
        }

        // A title that opens with an emoji opens with a headline — a line
        // of the song, or what to feel — and the song comes after the bar:
        // 「🔥 "할렐루야 우리 왕 다스리네" | 영원히 주님만」.
        let opensWithHeadline = text.trimmingCharacters(in: .whitespaces).first.map(isEmoji) ?? false

        /// `plain` is the score without what the catalog adds: for a
        /// medley's other songs, which need not be known to be sung.
        struct Candidate {
            let text: String
            var score: Int
            let plain: Int
            let position: Int
            let medley: Int
            var known: Bool
            /// Shared by parts that stand around a slash: 「A / B」.
            let group: Int
            let join: Character
            /// One of a list written with commas: 「A, B」.
            var listed = false
        }
        var candidates: [Candidate] = []
        let titleParts = joinedParts(of: text)
        // A title with an emoji in it is written as a caption is, and a
        // caption's comma is a breath: 「… 단 하나의 외침, 주님께 영광 🙌」.
        let captioned = text.contains(where: isEmoji)
        for (position, titlePart) in titleParts.enumerated() {
            let part = titlePart.text.precomposedStringWithCompatibilityMapping
            // 「A + B」 and 「A · B」: songs sung one after another.
            var medley = part.replacingOccurrences(of: " · ", with: " + ").components(separatedBy: " + ")
            // 「A, B」 too, where the catalog says it is a list and not one
            // song: 「샬롬, 축복」. 「봄, 그 바람」 is one song.
            var listed = false
            if medley.count == 1 {
                // Whether the rest of the title could be the song, and this
                // part its headline: 「나를 기념하라, 우리를 위해 흘리신 언약의
                // 피 — 최후의 만찬」.
                let alone = !captioned && !titleParts.enumerated().contains { other in
                    other.offset != position && namesSong(other.element.text, team: team)
                }
                if let songs = commaSongs(in: part, team: team, alone: alone) {
                    medley = songs
                    listed = true
                }
            }
            for (medleyIndex, whole) in medley.enumerated() {
                let inBrackets = asides(in: whole)
                var hymn = false
                var piece = whole
                var asideKnown = false
                if withoutAsides(whole).isEmpty {
                    // A part that is all brackets is what is in them: 「가수
                    // - (곡)」, beside a title in another script; of several,
                    // 「[입례] (곡)」, the one that is a song.
                    if let known = inBrackets.first(where: {
                        let inner = cleanPart($0, hymn: &hymn)
                        return isKnown(inner) && !isPackaging(inner, team: team)
                    }) {
                        piece = known
                    } else if inBrackets.count == 1, hangulShare(of: whole) >= 0.5 {
                        piece = inBrackets[0]
                    }
                    // 「[곡 / English Title]」.
                    piece = piece.components(separatedBy: " / ").first ?? piece
                } else if hangulShare(of: cleanPart(whole, hymn: &hymn)) < 0.2,
                          let korean = inBrackets.first(where: { isKoreanTitle($0, team: team) }) {
                    // A Korean title in brackets beside one in English is
                    // the song's name here: 「Goodness of God (주님의 선하심)」.
                    piece = korean
                } else {
                    // 「프레이즈 (Praise)」: the catalog has it by the name
                    // in the brackets. It says this part is the song; the
                    // name read out stays the one outside.
                    asideKnown = inBrackets.contains {
                        let inner = cleanPart($0, hymn: &hymn)
                        return inner.count >= 2 && isKnown(inner)
                    }
                }
                hymn = false
                // Judged without its bracketed tag: 「[주사평] 은혜 아니면」 is
                // the song with the team's tag in front, not the team.
                //
                // And not by what stands in brackets beside it, or by its
                // English title: 「순례자의 노래 (한웅재 찬송가 3집)」 was
                // thrown out whole for the singer in its parentheses — every
                // song of that channel — and 「마음의 예배 the Heart of
                // Worship」 for the word 「worship」.
                let outside = withoutAsides(piece)
                let song = cleanPart(piece, hymn: &hymn)
                let korean = hangulShare(of: song) >= 0.5
                guard korean || !isPackaging(outside.isEmpty ? piece : outside, team: team) else { continue }
                let known = isKnown(song)
                // A song title has no digits once its hymn and track
                // numbers are gone; 「27년 1/28」 is a date.
                // — unless the catalog has it so: 「시편 139편」. One
                // syllable is a title only where the catalog has it: 「길」.
                guard song.count >= 2 || known, hangulShare(of: song) >= 0.5 || song.count >= 4,
                      song.rangeOfCharacter(from: .decimalDigits) == nil || known,
                      // 「Solus Christus: 예수 그리스도」 is a theme.
                      !song.contains(": "), !song.contains(" : "),
                      !isPackaging(song, team: team) else { continue }
                let key = normalised(song)
                guard !key.isEmpty else { continue }
                var score = 0
                if tags.contains(key) { score += 6 }
                if !firstLine.isEmpty, firstLine.hasPrefix(key) || key.hasPrefix(firstLine) { score += 3 }
                if hymn { score += 3 }
                if hangulShare(of: song) >= 0.7 { score += 1 }
                // A name in the credits is a person, not a song: 「범키」,
                // 「간미연」. Only short, single-word parts — a real title
                // can appear in a credit line as 「곡: 은혜」.
                if !song.contains(" "), song.count <= 4,
                   credits.contains(where: { $0.contains(key) }) { score -= 6 }
                // A song the catalog has is the song, whatever else the
                // title says — a headline, a singer, a season.
                let counted = known || asideKnown
                candidates.append(Candidate(text: song, score: score + (counted ? 5 : 0), plain: score,
                                            position: position, medley: medleyIndex, known: counted,
                                            group: titlePart.group, join: titlePart.join, listed: listed))
            }
        }
        let isKorean: (Candidate) -> Bool = { hangulShare(of: $0.text) >= 0.5 }
        // 「곡-가수」: a hyphen set tight between Korean words has the song
        // before it — every one of a real feed's did. What stands after
        // is the singer or the kind, though the catalog has a song of that
        // name: 「서시-부활」 is 서시, sung by 부활. Two songs the catalog
        // has, 「곡-곡」, are still a medley.
        for index in candidates.indices where candidates[index].join == "~" && candidates[index].known {
            let before = candidates[index].position - 1
            if candidates.contains(where: { $0.position == before && isKorean($0) && !$0.known }) {
                candidates[index].known = false
                candidates[index].score = candidates[index].plain
            }
        }
        // A Korean song name beside Latin parts: the Latin is its English
        // title or the album, never the song to search. 「거룩하신 전능의 주 |
        // YOU ARE HOLY | OPEN WORSHIP | Sustaining Grace」 opened its
        // description with the album, and the first-line bonus made the
        // album 「다른 버전」.
        // — except a song the catalog has, standing first, where it has
        // none of the Korean: 「shalom - 내니 두려워말아라」 is 「shalom」.
        // Or standing after a headline: 「👑 문구 | Trust In God」.
        if let firstKorean = candidates.filter(isKorean).map(\.position).min() {
            let koreanKnown = candidates.contains { isKorean($0) && $0.known }
            // Nor one named in a list between Korean songs: 「곡, Deep Cries
            // Out, 곡」 is three songs.
            candidates.removeAll {
                hangulShare(of: $0.text) < 0.2 && !$0.listed
                    && !($0.known && !koreanKnown && ($0.position < firstKorean || opensWithHeadline))
            }
        }
        if opensWithHeadline, let first = candidates.map(\.position).min(),
           candidates.contains(where: { $0.position > first }) {
            quotedSong = nil
            for index in candidates.indices where candidates[index].position == first && !candidates[index].known {
                candidates[index].score -= 2
            }
        }
        let top = candidates.max(by: { a, b in
            a.score != b.score ? a.score < b.score
                : (a.position != b.position ? a.position > b.position : a.medley > b.medley)
        })
        // The quoted title, unless another part is a song the catalog has
        // and the quoted words are not: 「팀 / 곡 / … 콘서트 "행사 이름"」.
        if let quotedSong, !(top?.known == true && !isKnown(quotedSong)) { return [quotedSong] }
        guard var best = top else { return [] }

        // 「가수 - 곡」: one short word, a hyphen, then a title of several
        // words, where the catalog has neither — 「범키 - 나의 하나님」.
        // The word is the singer. Only across a hyphen: after a bar the
        // longer part is as often the song's first line.
        if !best.known, !best.text.contains(" "), best.text.count <= 3,
           hangulShare(of: best.text) == 1, best.position == candidates.map(\.position).min(),
           let next = candidates.first(where: { $0.position == best.position + 1 && $0.medley == 0 }),
           next.join == "-", isKorean(next), next.text.split(separator: " ").count >= 2,
           next.plain >= best.plain, !isNameList(next.text) {
            best = next
        }

        // Known songs in parts of their own are a medley written with
        // bars: 「갈보리 산 위에 | 만왕의 왕 내 주께서 | 2026 Conference」.
        // Korean titles only: an English one beside it is the same song.
        if best.known {
            let songs = candidates.filter { $0.known && isKorean($0) }
                .sorted { ($0.position, $0.medley) < ($1.position, $1.medley) }
            var seen = Set<String>()
            let titles = songs.map(\.text).filter { seen.insert(normalised($0)).inserted }
            if titles.count > 1, Set(songs.map(\.position)).count > 1 { return Array(titles.prefix(4)) }
        }

        // The other songs of a medley ride along, in the order sung:
        // 「A + B + C」 is three songs. And across a slash, 「A / B」, a
        // Korean title of several words beside the song is the next song
        // — the catalog need not have it; one word could be the singer.
        let together = candidates.filter { other in
            if other.position == best.position {
                return other.medley == best.medley || other.plain >= best.plain - 1
            }
            return other.group == best.group && isKorean(best) && isKorean(other)
                && (other.known || (other.text.split(separator: " ").count >= 2 && !isNameList(other.text)))
                && other.plain >= best.plain - 1
        }.sorted { ($0.position, $0.medley) < ($1.position, $1.medley) }
        var seen = Set<String>()
        return Array(together.map(\.text).filter { seen.insert(normalised($0)).inserted }.prefix(4))
    }

    /// What stands in brackets in a part, without the brackets.
    static func asides(in text: String) -> [String] {
        guard let regex = NSRegularExpression.cached(#"[\[【(]([^\[\]【】()]*)[\]】)]"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]).trimmingCharacters(in: .whitespaces) }
        }.filter { !$0.isEmpty }
    }

    static func withoutAsides(_ text: String) -> String {
        text.replacingOccurrences(of: #"[\[【(][^\]】)]*[\]】)]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Whether what stands in brackets beside an English title is the
    /// song's Korean name: one the catalog has, or several words that name
    /// no person, team or kind — 「(주님의 선하심)」, not 「(작사 누구)」,
    /// 「(한국어 공식 번안)」 or the one word 「(범키)」.
    static func isKoreanTitle(_ aside: String, team: [String]) -> Bool {
        var hymn = false
        let song = cleanPart(aside, hymn: &hymn)
        guard song.count >= 2, hangulShare(of: song) >= 0.8,
              song.rangeOfCharacter(from: .decimalDigits) == nil,
              !isPackaging(song, team: team),
              aside.range(of: #"(?i)작사|작곡|편곡|원곡|인도|노래\.|곡\.|solo|feat|with"#, options: .regularExpression) == nil
        else { return false }
        // 「주님의 선하심」 reads as two names, each led by a surname; the
        // catalog says it is a song.
        return isKnown(song) || (song.split(separator: " ").count >= 2 && !isNameList(song))
    }

    /// 「A, B」 as the songs it lists. A comma is as often inside one
    /// song's name — 「봄, 그 바람」, 「낮엔 해처럼, 밤엔 달처럼」 — or a
    /// breath in a caption, and nothing in the words tells those from a
    /// list. The catalog does:
    ///
    /// - It has every piece, and not the whole as one song: 「샬롬, 축복」.
    /// - It has one piece, a title of several words, and the others read
    ///   as titles too: 「나는 하나님께 속한 자, 함께 지어져 가네 | 팀 CLIP」,
    ///   where it has the second. One word is no anchor — 「예수, 우리의
    ///   노래」 is one song, and 「예수」 another. Only where the part stands
    ///   `alone`: no other part of the title could be the song (then this
    ///   one is its headline), and the title is no caption.
    /// - Or the title says so itself: 「A, B 메들리」.
    ///
    /// A piece in two scripts is one song's two names, and its comma the
    /// English title's: 「주님의 임재를 I Love Your Presence, Lord」.
    static func commaSongs(in part: String, team: [String] = [], alone: Bool = false) -> [String]? {
        var outside = withoutAsides(part)
        guard outside.contains(","), isKnownSong != nil else { return nil }
        var hymn = false
        guard !isKnown(cleanPart(part, hymn: &hymn)) else { return nil }
        var said = false
        if let word = outside.range(of: #"(?i)\s*(?:메들리|medley)\s*$"#, options: .regularExpression) {
            outside.removeSubrange(word)
            said = true
        }
        let raw = outside.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let pieces = raw.map { cleanPart($0, hymn: &hymn) }
        guard (2...4).contains(pieces.count), Set(pieces.map(normalised)).count == pieces.count,
              pieces.allSatisfy({ $0.count >= 2 }) else { return nil }
        let korean = pieces.map { hangulShare(of: $0) >= 0.5 }
        // Korean titles: 「ARISE, Shine」 is an album, and each word a song.
        if zip(pieces, korean).allSatisfy({ $1 && isKnown($0) }) { return pieces }

        guard said || alone, korean.filter({ $0 }).count >= 2 else { return nil }
        let words: (String) -> Int = { $0.split(separator: " ").count }
        for (index, piece) in pieces.enumerated() {
            // One script to a piece; a song's name is short, and has no
            // number, team or kind in it.
            let share = hangulShare(of: raw[index])
            guard share >= 0.9 || share < 0.1, piece.count <= 20,
                  piece.rangeOfCharacter(from: .decimalDigits) == nil,
                  !isPackaging(piece, team: team) else { return nil }
            if isKnown(piece) { continue }
            if korean[index] {
                // Unknown, it is a title by its several words — or by
                // standing in a list of three: 「프레이즈, 날 세우시네, 오직 주」.
                guard said || words(piece) >= 2 || pieces.count >= 3, !isNameList(piece) else { return nil }
            } else {
                guard words(piece) >= 2 else { return nil }
            }
        }
        guard said || zip(pieces, korean).contains(where: { $1 && words($0) >= 2 && isKnown($0) }) else { return nil }
        return pieces
    }

    /// Whether a part of a title could be its song by itself: a Korean
    /// title the catalog has, or one of several words that is no team,
    /// event or list of names.
    static func namesSong(_ part: String, team: [String]) -> Bool {
        var hymn = false
        let song = cleanPart(part.precomposedStringWithCompatibilityMapping, hymn: &hymn)
        guard song.count >= 2, hangulShare(of: song) >= 0.5, !isPackaging(song, team: team),
              !isPackaging(withoutAsides(part), team: team) else { return false }
        return isKnown(song) || (song.split(separator: " ").count >= 2 && !isNameList(song)
                                    && song.rangeOfCharacter(from: .decimalDigits) == nil)
    }

    /// Whether a title is a song known apart from the video it is read out
    /// of: the song catalog's, by its exact title (SongCatalog.knows). Set
    /// once, at launch (SolaPraiseApp) and at the top of a tool that reads
    /// titles; nil where nothing is known, and reading is as it was.
    nonisolated(unsafe) static var isKnownSong: ((String) -> Bool)?

    static func isKnown(_ title: String) -> Bool { isKnownSong?(title) ?? false }

    /// Cut at every separator teams put between the song and its packaging.
    static func parts(of title: String) -> [String] { joinedParts(of: title).map(\.text) }

    /// A part of a title, and what stood before it.
    struct TitlePart {
        let text: String
        /// "/" a slash, "-" a spaced hyphen, "~" a hyphen set tight
        /// between Korean words, "|" a bar or anything else.
        let join: Character
        /// Shared by parts that stand side by side around slashes.
        let group: Int
    }

    static func joinedParts(of title: String) -> [TitlePart] {
        // What stands in brackets is one aside, whatever is written in it
        // — 「(Full band ver - Solo. 누구)」, 「[곡. 누구 / 피아노. 누구]」,
        // 「[팀 | team]」 were cut in the middle, and half a bracket was
        // read as the song. Set aside before cutting, put back after.
        var asides: [String] = []
        var text = title
        if let regex = NSRegularExpression.cached(#"[\[【(][^\[\]【】()]*[\]】)]"#) {
            let whole = text as NSString
            var masked = "", last = 0
            for match in regex.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
                masked += whole.substring(with: NSRange(location: last, length: match.range.location - last))
                masked += "\u{E000}\(asides.count)\u{E001}"
                asides.append(whole.substring(with: match.range))
                last = match.range.location + match.range.length
            }
            text = masked + whole.substring(from: last)
        }
        // Each cut leaves a mark and what kind it was: B a bar, S a slash,
        // H a hyphen, T a tight hyphen.
        let mark = "\u{1F}"
        // 「ㅣ」 (the Hangul vowel) and a spaced 「l」/「I」 are used as bars;
        // " I " only counts in a Korean title, where it cannot be the word.
        // 「 _」 too: 「가수 _곡」, 「곡 _ Live」 — not 「인도_ 누구」.
        for (separator, kind) in [(" | ", "B"), ("|", "B"), ("｜", "B"), ("ㅣ", "B"), (" / ", "S"),
                                  (" - ", "H"), (" — ", "H"), (" – ", "H"), (" l ", "B"), (" _", "B")] {
            text = text.replacingOccurrences(of: separator, with: mark + kind)
        }
        // A hyphen set tight between Korean words: 「광야-정동하」 is the
        // song and its singer, 「곡-반주음악」 the song and its kind.
        text = text.replacingOccurrences(of: #"(?<=\p{Hangul})\s?-\s?(?=\p{Hangul})"#, with: mark + "T",
                                         options: .regularExpression)
        // " I " as a bar only after Korean: in 「나의 길이 되시네 He Is the
        // Path I Walk」 it is the word, and splitting there cut the English
        // title in half.
        text = text.replacingOccurrences(of: #"(?<=[\p{Hangul})\]\x{E001}]) I "#, with: mark + "B",
                                         options: .regularExpression)
        // An emoji between words separates too: 「오직 예수로 가슴 뛰는 삶 🧡
        // 마커스목요예배」 is the song, then the service. One drawn as a
        // symbol as well — 「곡 ✝ 부제」, the heart of 「❤」.
        var cut = ""
        for character in text { cut += isEmoji(character) ? mark + "B" : String(character) }

        var out: [TitlePart] = []
        var group = 0
        for (index, piece) in cut.components(separatedBy: mark).enumerated() {
            var body = piece
            var join: Character = "|"
            if index > 0, let kind = piece.first {
                join = kind == "S" ? "/" : kind == "H" ? "-" : kind == "T" ? "~" : "|"
                body = String(piece.dropFirst())
            }
            if join != "/" { group += 1 }
            if body.contains("\u{E000}") {
                for (number, aside) in asides.enumerated() {
                    body = body.replacingOccurrences(of: "\u{E000}\(number)\u{E001}", with: aside)
                }
            }
            body = body.trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            out.append(TitlePart(text: body, join: join, group: group))
        }
        return out
    }

    /// An emoji, however it is drawn: 🧡, and ✝ or ❤ with or without the
    /// selector that colours them (the song index strips it).
    static func isEmoji(_ character: Character) -> Bool {
        character.unicodeScalars.contains {
            $0.properties.isEmojiPresentation
                || ($0.properties.isEmoji && $0.value >= 0x2600 && $0.properties.generalCategory == .otherSymbol)
        }
    }

    /// One part with its asides removed: brackets, track numbers, hymn
    /// numbers, keys, an English translation trailing the Korean.
    static func cleanPart(_ raw: String, hymn: inout Bool) -> String {
        var text = raw
        for pattern in [#"\[[^\]]*\]"#, #"\([^)]*\)"#, #"【[^】]*】"#, #"「|」|"|“|”"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        // 「찬송가 543장」, a trailing 「543장」 — the song is what is left.
        if text.range(of: #"(?:새|통일)?찬송가\s*\d{1,3}\s*장|\d{1,3}\s*장"#, options: .regularExpression) != nil {
            hymn = true
            text = text.replacingOccurrences(of: #"(?:새|통일)?찬송가\s*\d{1,3}\s*장|\d{1,3}\s*장"#,
                                             with: " ", options: .regularExpression)
        }
        // A series and its episode in front: 「찬송과 묵상 #35 우리 주 하나님」.
        text = text.replacingOccurrences(of: #"^.*?#\d{1,4}\s+(?=\S)"#, with: "", options: .regularExpression)
        // A leading track number: 「01. 은혜」, 「3) 주님」, 「#2 임재」,
        // 「Track 5 은혜」 — never a year or a hymn, both handled above.
        // — and a volume's track, 「9-2 곡」.
        text = text.replacingOccurrences(of: #"^\s*\d{1,2}-\d{1,2}\s+(?=\p{Hangul})"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"^\s*(?:track\s*)?#?\d{1,3}\s*[.)_:\-]?\s+"#,
                                         with: "", options: [.regularExpression, .caseInsensitive])
        // Packaging words inside the part.
        // Not \b: 「찬양Live」 has no word boundary before 「Live」, and
        // 「ver.」 kept its full stop, which kept the English title after it.
        text = text.replacingOccurrences(of: #"(?i)^\s*찬양\s?live\s+(?=\S)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(
            of: #"(?i)(?<![A-Za-z])(?:mr|inst|kor\s*sub|eng\s*sub|official|mv|m/v|m\.v\.?|lyrics?|live|version|ver\.?|acoustic|cover)(?![A-Za-z])|가사\s*포함|(?<!\p{Hangul})가사(?!\p{Hangul})|반주\s*음악|반주|교회에서 자유롭게 사용하세요|(?<!\p{Hangul})(?:일본어|영어|중국어)(?:\s*찬양)?(?!\p{Hangul})"#,
            with: " ", options: .regularExpression)
        // Hashtags left in the middle of a title: 「곡 #팀#특집」.
        text = text.replacingOccurrences(of: #"#[\p{L}_][\p{L}\p{N}_]*"#, with: " ", options: .regularExpression)
        // Emoji and symbols.
        text = String(text.unicodeScalars.filter {
            !($0.properties.isEmojiPresentation || $0.properties.generalCategory == .otherSymbol)
        }.map(Character.init))
        // Who else sings, after a Korean title: 「곡 feat. 누구」 — and who
        // made the video: 「곡 by. 누구」.
        text = text.replacingOccurrences(of: #"(?i)(?<=\p{Hangul})\s+(?:feat|ft|with)(?:\.\s*|\s+)\S.*$"#, with: "",
                                         options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)(?<=\p{Hangul})\s+by(?:\.\s*|\s+)\S.*$"#, with: "",
                                         options: .regularExpression)
        // An English translation trailing a Korean title.
        if let range = text.range(of: #"(?<=\p{Hangul})[,\s]+[A-Za-z][A-Za-z0-9 ,'’!?.&]*$"#,
                                  options: .regularExpression) {
            text = String(text[..<range.lowerBound])
        }
        text = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        // How it is played, after the title: 「곡 라이브」, 「곡 피아노」,
        // 「곡 칼림바 찬양」.
        return text.replacingOccurrences(
            of: #"(?<=\p{Hangul})\s+(?:라이브|(?:피아노|칼림바|바이올린|통기타|첼로|오르간|플룻|색소폰)(?:\s*(?:찬양|연주|찬송가|버전))*)$"#,
            with: "", options: .regularExpression)
    }

    /// Words that mark a part as the team, the event, or the format rather
    /// than the song.
    private static let packaging = [
        "워십", "worship", "project", "프로젝트", "clip", "클립", "streaming", "스트리밍",
        "목요예배", "주일예배", "수요예배", "금요예배", "새벽예배", "화요모임", "예배실황", "실황",
        "찬양팀", "컨퍼런스", "conference", "teaser", "티저", "camp", "캠프", "소식",
        "플레이리스트", "playlist", "연속 듣기", "연속듣기", "모음", "보컬 클래스",
        "인도_", "인도:", "설교", "sermon", "정기예배", "구역예배", "집회", "full album", "콘서트", "concert",
        "번안", "자막", "미니스트리", "ministry"
    ]

    /// A part that is one of these and nothing more names the occasion or
    /// the kind, not the song: 「찬양 - 행복」, 「고난주간 | 곡」, 「입례ㅣ곡」.
    private static let labels: Set<String> = [
        "찬양", "특송", "입례", "송영", "고난주간", "부활주일", "부활절", "성탄절", "추수감사절", "선공개", "신곡",
        "라이브", "찬송가라이브", "후기"
    ]

    static func isPackaging(_ part: String, team: [String]) -> Bool {
        let lower = part.lowercased()
        if packaging.contains(where: { lower.contains($0) }) { return true }
        if mentionsTeam(part, team) { return true }
        let joined = normalised(part)
        if labels.contains(joined) { return true }
        // The team by the front of its name: 「옹기장이 - 곡」 from
        // 「옹기장이선교단」.
        if joined.count >= 3, team.contains(where: { $0.count > joined.count && $0.hasPrefix(joined) }) { return true }
        // A church by its name, where the video was made: 「남양주
        // 엘림교회」, 「안동제일교회」 — the name set tight to 「교회」.
        // 「우리는 주의 교회」 is a song.
        if lower.range(of: #"\p{Hangul}교회$"#, options: .regularExpression) != nil,
           part.split(separator: " ").count <= 3 { return true }
        // A gathering by its name: 「화요모임」, 「내일을 여는 모임」.
        if joined.hasSuffix("모임") { return true }
        // Who sings with whom: 「손경민 X 위미션」, 「누구x누구」.
        if part.range(of: #"[\p{Hangul})]\s*[xX×]\s*\p{Hangul}|\s[xX×]\s"#, options: .regularExpression) != nil { return true }
        // A person by what they do: 「김영범 작곡가」, 「박은총 목사」.
        if part.range(of: #"(?:^|\s)\p{Hangul}{2,4}\s*(?:작곡가|작사가|목사|전도사|선교사|간사|교수|대표)님?$"#,
                      options: .regularExpression) != nil { return true }
        // An episode, a date, a key, a run time.
        if lower.range(of: #"^ep\.?\s*\d|^\d{4}[-_.]|^20\d\d\b|^\d{1,2}\.\d{1,2}\.\d{2,4}|^[a-g][#b♭]?(?:-[a-g][#b♭]?)?\s*key$|^\d+\s*(시간|분)"#,
                       options: .regularExpression) != nil { return true }
        return false
    }

    /// The channel's own name, word by word, for spotting it in titles and
    /// descriptions: 「MARKERS WORSHIP」 → markers, worship.
    static func teamWords(channel: String?) -> [String] {
        guard let channel else { return [] }
        // Latin words need four letters and must not be common words:
        // 「더라이트 The Light」 made 「the」 a team word, and every hymn
        // with an English title — 「All the Way My Savior Leads Me」 —
        // was thrown out as the team's name.
        let common: Set<String> = ["the", "and", "for", "with", "you", "our", "of", "official", "music", "church"]
        let lower = channel.precomposedStringWithCompatibilityMapping.lowercased()
        // A name written with a hyphen is one word, short as its halves
        // are: 「J-US」 — kept as written, and found as written.
        let hyphened = lower.components(separatedBy: .whitespaces)
            .filter { $0.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)+$"#, options: .regularExpression) != nil && $0.count >= 4 }
        return hyphened + lower
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { word in
                guard !common.contains(word) else { return false }
                return word.range(of: #"\p{Hangul}"#, options: .regularExpression) != nil
                    ? word.count >= 2 : word.count >= 4
            }
    }

    static func mentionsTeam(_ text: String, _ team: [String]) -> Bool {
        guard !team.isEmpty else { return false }
        let words = Set(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted))
        let joined = normalised(text)
        if team.contains(where: { words.contains($0) || ($0.count >= 4 && joined.contains($0)) }) { return true }
        let lower = text.lowercased()
        if team.contains(where: { $0.contains("-") && lower.contains($0) }) { return true }
        // The team spelled out, when its name is an acronym: 「주사평」 is
        // 「주님의 사랑 평화의 노래」 — the first syllables of its words.
        let initials = String(text.split(separator: " ").compactMap(\.first))
        if team.contains(where: { name in
            name.count >= 3 && name.range(of: #"^\p{Hangul}+$"#, options: .regularExpression) != nil
                && initials.hasPrefix(name)
        }) { return true }
        // And the other way: the channel spelled out, the title using its
        // acronym — 「주사평 | 곡」 from 「주님의 사랑 평화의 노래」.
        let acronym = text.replacingOccurrences(of: " ", with: "")
        let teamInitials = String(team.compactMap(\.first))
        return acronym.count >= 3 && acronym.range(of: #"^\p{Hangul}+$"#, options: .regularExpression) != nil
            && teamInitials.hasPrefix(acronym)
    }

    /// A title set in quotes inside a longer one — 「'어려운 일 당할 때'」,
    /// 「“은혜”」 — when it reads as a title: Korean, two characters or more.
    static func quotedTitle(in text: String) -> String? {
        guard let regex = NSRegularExpression.cached(#"['‘"“「『]([^'’"”」』]{2,40})['’"”」』]"#) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let range = Range(match.range(at: 1), in: text) else { continue }
            // Not one inside brackets: 「곡 (누구 3집 "앨범 이름")」 names
            // the album there, and the song stands outside.
            let before = text[..<whole.lowerBound]
            let opened = before.filter { "[【(".contains($0) }.count
            let closed = before.filter { "]】)".contains($0) }.count
            guard opened <= closed else { continue }
            let inner = text[range].trimmingCharacters(in: .whitespaces)
            // Korean by what is outside its brackets, 「'곡 (with. 누구)'」,
            // or by what is in them, 「'愛 (사랑)'」.
            let shares = [inner, withoutAsides(inner)] + asides(in: inner)
            guard shares.map(hangulShare).max() ?? 0 >= 0.6,
                  inner.rangeOfCharacter(from: .decimalDigits) == nil else { return nil }
            return inner
        }
        return nil
    }

    /// Which hymnal a title's number is in: 통일 or 새 — they number
    /// differently, and 「통일찬송가 342장」 searched as 새찬송가 342장 is
    /// another hymn.
    static func hymnal(in text: String) -> String {
        text.contains("통일찬송가") || text.contains("통일 찬송가") ? "통일찬송가" : "새찬송가"
    }

    /// #선하신목자 → 선하신목자, normalised.
    static func hashtags(in text: String) -> Set<String> {
        guard let regex = NSRegularExpression.cached(#"#([\p{L}\p{N}_]+)"#) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return Set(regex.matches(in: text, range: range).compactMap {
            Range($0.range(at: 1), in: text).map { normalised(String(text[$0])) }
        })
    }

    /// Lines that credit people: 「Voc | 권기범(범키)」, 「• Piano 권예은」.
    static func creditLines(in description: String) -> [String] {
        description.components(separatedBy: .newlines).filter { line in
            let lower = line.lowercased()
            let words = lower.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
            return words.contains { roleWords.contains($0) || ["voc", "lead", "인도", "보컬", "건반"].contains($0) }
        }
    }

    /// The song's name without the packaging around it.
    ///
    /// Uploads wrap the title in everything else: 「주님 뜻대로 살기로 했네
    /// No Turning Back | 더라이트 워십 Live」. Searching all of that finds this
    /// one upload; searching the name finds every version, which is the
    /// point.
    static func clean(_ title: String) -> String {
        var text = title

        // Everything after a separator is the channel, the event or the
        // English title — keep the part before it.
        for separator in [" | ", "|", " / ", " - ", " — ", "｜"] {
            if let range = text.range(of: separator) {
                let head = String(text[..<range.lowerBound])
                if head.trimmingCharacters(in: .whitespaces).count >= 2 { text = head }
            }
        }
        // Bracketed asides: [4k], (Live), 【MV】, (Official).
        for pattern in [#"\[[^\]]*\]"#, #"\([^)]*\)"#, #"【[^】]*】"#, #"「|」"#] {
            text = text.replacingOccurrences(of: pattern, with: " ",
                                             options: .regularExpression)
        }
        // An English translation trailing a Korean title.
        if let range = text.range(of: #"\s[A-Z][A-Za-z' ]{3,}$"#,
                                  options: .regularExpression),
           text[..<range.lowerBound].range(of: #"\p{Hangul}"#,
                                           options: .regularExpression) != nil {
            text = String(text[..<range.lowerBound])
        }
        return text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Hymns

    /// 「찬송가 543장」, 「새찬송가 543장」, 「통일찬송가 342장」, 「543장」.
    static func hymnNumber(in text: String) -> Int? {
        // Not a range: 「1장부터」, 「645장까지」, 「1~645장」.
        let patterns = [#"(?:새|통일)?찬송가\s*(\d{1,3})\s*장(?!\s*(?:부터|까지|~))"#,
                        #"(?<![\d~])(\d{1,3})\s*장(?!\s*(?:\d|부터|까지|~))"#]
        for pattern in patterns {
            guard let regex = NSRegularExpression.cached(pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text),
                  let number = Int(text[range]),
                  (1...645).contains(number) else { continue }
            // A bare "N장" is only trusted when the text is plainly about a
            // hymn; elsewhere it is a chapter, as in 「시편 23장」.
            if pattern.hasPrefix("(?<!") {
                guard text.contains("찬송") else { continue }
            }
            return number
        }
        return nil
    }

    // MARK: - Lyrics

    /// Lines of a description that read as lyrics rather than credits.
    ///
    /// A description is credits, links, set lists and lyrics in one block,
    /// and the lyrics are the only part worth searching. They are the short
    /// Korean lines with no link, no handle, no timestamp and no "role:"
    /// label.
    /// The first word of a credit line, as teams write them.
    private static let roleWords: Set<String> = [
        "lyrics", "lyric", "words", "music", "composed", "composer", "arrangement",
        "arranged", "arranger", "translation", "translated",
        "vocal", "vocals", "voice", "choir", "leader", "worship",
        "piano", "keys", "keyboard", "synth", "organ", "drums", "drum", "percussion",
        "guitar", "b.guitar", "e.guitar", "a.guitar", "bass", "strings", "violin",
        "cello", "sax", "trumpet",
        "producer", "produced", "director", "directed", "videographer", "camera",
        "photographer", "photo", "editor", "edited", "video", "color", "colour",
        "subtitles", "subtitle", "foh", "engineer", "assistant", "recorded",
        "recording", "mixed", "mixing", "mastered", "mastering", "sound", "audio",
        "lighting", "light", "stage", "location", "venue", "special", "thanks",
        "sponsor", "sponsored", "design", "designer", "manager", "management"
    ]

    static func lyricLines(in description: String) -> [String] {
        let creditWords = ["작사", "작곡", "편곡", "vocal", "piano", "drum", "bass",
                           "guitar", "keys", "engineer", "믹싱", "마스터링", "촬영",
                           "영상", "제작", "후원", "문의", "copyright", "ccli",
                           "all rights", "instagram", "facebook", "구독", "좋아요",
                           "알림", "인도:", "인도_", "인도 :", "찬양팀", "worship leader", "director"]
        // Not a bare 「인도」: as a role it is written 「인도: 이름」, and as
        // a word it is all over hymns — 「예수 인도하시니」 was rejected as
        // a credit, which broke the verse and moved 첫소절 to its third line.
        return description
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard (4...40).contains(line.count),
                      line.range(of: #"\p{Hangul}"#, options: .regularExpression) != nil
                else { return false }
                let lower = line.lowercased()
                if lower.contains("http") || line.contains("@") || line.contains("#") { return false }
                if line.contains(":") || line.contains("：") { return false }
                if line.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil { return false }
                if creditWords.contains(where: { lower.contains($0) }) { return false }
                // An event or a team, not a lyric: 「예수전도단 화요모임」.
                if isPackaging(line, team: []) { return false }
                // MUST LOOK LIKE A LYRIC, not merely fail to look like a
                // credit. A blocklist of non-lyrics kept leaking: after the
                // credits were caught, 「☎️032-551-0210 (오전 9시 - 오후 6시)」
                // became the 첫소절, because it has Hangul in it and is not a
                // credit. A sung line has no digits, and is nearly all
                // Hangul — 「예수 의지합니다」 is entirely Hangul, a phone line
                // or 「Lyrics 이동선」 is mostly not.
                if line.rangeOfCharacter(from: .decimalDigits) != nil { return false }
                guard hangulShare(of: line) >= 0.7 else { return false }
                // A note, not a lyric: 「*피아 목요 예배 녹화영상은…」.
                if line.hasPrefix("*") || line.hasPrefix("※") || line.hasPrefix("-") { return false }
                // Prose, not a lyric: 「어쿠스틱 기타 한 대로 다시 불렀습니다.」
                // Sung lines are not written with a closing full stop.
                if line.hasSuffix(".") || line.hasSuffix("…") || line.hasSuffix("다!") { return false }
                // A list of names: 「윤기현 조성민」, 「곽세아, 김다솜, 김서희」.
                if isNameList(line) { return false }
                // "Mixed by 이호", "Arrangement by F.I.A".
                if lower.contains(" by ") || lower.hasSuffix(" by") { return false }
                // AN ENGLISH ROLE, THEN A KOREAN NAME.
                //
                // The format most teams use for credits — 「Lyrics 이동선」,
                // 「Vocals 김경동, 김기리」, 「Location 성락성결교회」 — and each
                // one contains Hangul, so it passed every other test and
                // 「Lyrics 이동선」 was offered as the song's 첫소절. A Korean
                // lyric line opens with Hangul; one that opens with a role
                // word is a credit.
                if let first = line.split(separator: " ").first?.lowercased(),
                   roleWords.contains(first.trimmingCharacters(in: .punctuationCharacters)) {
                    return false
                }
                return true
            }
    }

    /// Common Korean surnames, for telling a list of people from a lyric.
    private static let surnames = Set("김이박최정강조윤장임한오서신권황안송류전홍고문양손배백허유남심노하곽성차주우구민나진지엄채원천방공현함변염여추도소석선설마길연위표명기반왕금옥육인맹제모탁국어은편용예경봉")

    /// Every word a three-syllable Hangul name with a common surname, and
    /// at least two of them. 「주님의 사랑이」 fails on 사; a lyric made only
    /// of surname-led three-syllable words is rare enough to accept.
    static func isNameList(_ line: String) -> Bool {
        let words = line.replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").map(String.init)
        guard words.count >= 2 else { return false }
        return words.allSatisfy { word in
            word.count == 3 && hangulShare(of: word) == 1
                && word.first.map { surnames.contains($0) } == true
        }
    }

    /// Share of non-space characters that are Hangul syllables.
    static func hangulShare(of line: String) -> Double {
        let letters = line.unicodeScalars.filter { !CharacterSet.whitespaces.contains($0) }
        guard !letters.isEmpty else { return 0 }
        let hangul = letters.filter { (0xAC00...0xD7A3).contains($0.value) }.count
        return Double(hangul) / Double(letters.count)
    }

    /// The first run of three or more consecutive lyric lines.
    ///
    /// 첫소절 is taken from here rather than from the first lyric-like line
    /// anywhere, because a single stray line that happens to pass every
    /// test is still not a song's opening — a block of them is. A
    /// description with no lyric block offers no 첫소절, which is the honest
    /// answer for an upload whose description is credits and contact
    /// details.
    static func lyricBlock(in description: String) -> [String] {
        let accepted = Set(lyricLines(in: description))
        // A run of one-word lines is a list — guest teams, places — not
        // a verse: 「제이어스」 was offered as a song's first line.
        func isVerse(_ run: [String]) -> Bool {
            guard run.count >= 3 else { return false }
            let words = run.reduce(0) { $0 + $1.split(separator: " ").count }
            return Double(words) / Double(run.count) >= 2
        }
        var run: [String] = []
        for raw in description.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if accepted.contains(line) {
                run.append(line)
            } else {
                // A run that ends in a full-stop sentence was the start of
                // that sentence: 「이 시간을 통해 조용히 주님 앞에 머물며, /
                // … / 함께 기도해 주시길 바랍니다.」 is a paragraph, not a verse.
                let closesSentence = line.hasSuffix(".") && hangulShare(of: line) > 0.5
                if isVerse(run), !closesSentence { return run }
                run = []
            }
        }
        return isVerse(run) ? run : []
    }

    /// The line sung most often — the hook — when one is sung more than once.
    ///
    /// A chorus repeats and a verse does not, so the most frequent line of
    /// the lyrics is the one the song is built around: 「예수 의지합니다」 in
    /// 「어려운 일 당할 때」. A song printed with no repeats has no hook to
    /// offer, and inventing one from a verse line would be wrong.
    static func mostRepeated(_ lines: [String]) -> String? {
        var counts: [String: (count: Int, first: Int, text: String)] = [:]
        for (index, line) in lines.enumerated() {
            let key = normalised(line)
            if let existing = counts[key] {
                counts[key] = (existing.count + 1, existing.first, existing.text)
            } else {
                counts[key] = (1, index, line)
            }
        }
        return counts.values
            .filter { $0.count >= 2 }
            .max { a, b in a.count != b.count ? a.count < b.count : a.first > b.first }?
            .text
    }

    // MARK: - Helpers

    /// For comparison only: no spaces, no punctuation, lowercased.
    static func normalised(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: #"[\s\p{P}]"#, with: "", options: .regularExpression)
    }
}

/// The scripture half, as plain text, so this file stays free of the
/// player's types and can be compiled on its own.
enum ScriptureReferenceText {
    /// "시편 23편", "요한복음 3:16" — the first reference in the text.
    static func passage(in text: String) -> String? {
        let books = ["창세기","출애굽기","레위기","민수기","신명기","여호수아","사사기","룻기",
                     "사무엘상","사무엘하","열왕기상","열왕기하","역대상","역대하","에스라",
                     "느헤미야","에스더","욥기","시편","잠언","전도서","아가","이사야",
                     "예레미야애가","예레미야","에스겔","다니엘","호세아","요엘","아모스",
                     "오바댜","요나","미가","나훔","하박국","스바냐","학개","스가랴","말라기",
                     "마태복음","마가복음","누가복음","요한복음","사도행전","로마서",
                     "고린도전서","고린도후서","갈라디아서","에베소서","빌립보서","골로새서",
                     "데살로니가전서","데살로니가후서","디모데전서","디모데후서","디도서",
                     "빌레몬서","히브리서","야고보서","베드로전서","베드로후서","요한일서",
                     "요한이서","요한삼서","유다서","요한계시록"]
        // Longest first, so 요한복음 is not read as 요한 and 예레미야애가 is
        // not read as 예레미야.
        for book in books.sorted(by: { $0.count > $1.count }) {
            let pattern = book + #"\s*(\d{1,3})\s*(?:[편장]|:\s*(\d{1,3})(?:\s*-\s*(\d{1,3}))?)"#
            guard let regex = NSRegularExpression.cached(pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let whole = Range(match.range, in: text) else { continue }
            return String(text[whole]).replacingOccurrences(of: #"\s+"#, with: " ",
                                                             options: .regularExpression)
        }
        return nil
    }
}

extension NSRegularExpression {
    /// A pattern compiled once and kept. Song titles are read on every row
    /// drawn and every video in a feed, and compiling the same expressions
    /// each time — 66 of them to find a passage of scripture — was most of
    /// what reading a title cost.
    static func cached(_ pattern: String) -> NSRegularExpression? {
        regexLock.lock()
        defer { regexLock.unlock() }
        if let known = regexCache[pattern] { return known }
        let compiled = try? NSRegularExpression(pattern: pattern)
        regexCache[pattern] = compiled
        return compiled
    }
}

nonisolated(unsafe) private var regexCache: [String: NSRegularExpression?] = [:]
private let regexLock = NSLock()
