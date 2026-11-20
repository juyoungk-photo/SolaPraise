//
//  SongQuery.swift
//  SolaPraise
//
//  「빠른 G 감사 찬양」 read as what it asks for: key G, 빠름, about 감사 —
//  each a chip that can be taken off — and whatever is left over as words
//  to find in a title.
//
//  WHY: a search box that only matches titles cannot answer the question a
//  leader actually types. The words were already the ones a team uses to
//  talk about songs; they only needed reading as such.
//
//  Foundation only: Tools/check-song-index.swift runs it.
//

import Foundation

struct SongQuery: Equatable {
    var key: SongKey?
    var tempo: Tempo?
    var themes: [String] = []
    var slot: SongIndex.Slot?
    /// 「오래 안 부른」: sung before, not in the last six months.
    var resting = false
    /// 「요즘 많이 부른」: twice or more in the last six months.
    var often = false
    /// 「안 불러본」: never in the 순서.
    var unsung = false
    /// 「찬송가」: hymns only.
    var hymnal = false
    /// 「288장」「찬송가 288」: that hymn.
    var hymnNumber: Int?
    /// Words that are none of the above, as typed.
    var words: [String] = []

    /// Anything beyond plain words: a query the index answers rather than
    /// the title search alone.
    var isFaceted: Bool {
        key != nil || tempo != nil || !themes.isEmpty || slot != nil || resting || often || unsung
            || hymnal || hymnNumber != nil
    }

    /// Words that ask for nothing: 「G 찬양」 is 「G」, 「주일 마지막에 부를
    /// 잔잔한 곡」 is 마무리 and 느림.
    private static let filler: Set<String> = [
        "찬양", "곡", "노래", "찬양곡", "song", "songs", "worship", "의", "인", "한", "로", "으로",
        "주일", "예배", "부를", "부르기", "부르는", "좋은", "같은", "느낌", "분위기", "때", "할", "하는",
        "드릴", "올려드릴", "for", "키", "key", "정도", "위한", "용", "노래하는", "중", "중에", "중에서", "가운데"
    ]

    /// A word's particle, so 「마지막에」 reads as 마지막 and 「감사를」 as 감사.
    private static let particles = ["에서", "으로", "에게", "에", "을", "를", "의", "로", "은", "는", "이", "가", "와", "과"]

    /// Phrases of two or three words, longest first within each ask.
    private static let phrases: [(words: String, set: WritableKeyPath<SongQuery, Bool>)] = [
        ("한번도 안 부른", \.unsung), ("한 번도 안 부른", \.unsung), ("안 불러본", \.unsung),
        ("안 불러 본", \.unsung), ("새 곡", \.unsung), ("새곡", \.unsung),
        ("오래 안 부른", \.resting), ("한동안 안 부른", \.resting), ("안 부른", \.resting),
        ("오랜만에", \.resting), ("오랜만", \.resting),
        ("요즘 많이 부른", \.often), ("최근 많이 부른", \.often), ("요즘 자주 부른", \.often),
        ("자주 부른", \.often), ("많이 부른", \.often), ("요즘 부른", \.often), ("최근 부른", \.often),
        ("자주 부르는", \.often), ("많이 부르는", \.often)
    ]

    static func parse(_ text: String) -> SongQuery {
        var query = SongQuery()
        var tokens = text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        // 「오래 안 부른」 「안 부른」 「오랜만」 — two or three words for one ask.
        for phrase in phrases where !query[keyPath: phrase.set] {
            let words = phrase.words.split(separator: " ").map(String.init)
            guard let at = (0...max(0, tokens.count - words.count)).first(where: { start in
                start + words.count <= tokens.count && Array(tokens[start..<(start + words.count)]) == words
            }) else { continue }
            // One history ask: 「안 부른」 inside 「한번도 안 부른」 is not a second.
            guard !query.resting, !query.often, !query.unsung else { break }
            query[keyPath: phrase.set] = true
            tokens.removeSubrange(at..<(at + words.count))
        }
        for raw in tokens {
            let token = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#.!?"))
            // 「찬송가」「새찬송가」「hymn」; 「288장」, or a bare number after 「찬송가」.
            if ["찬송가", "새찬송가", "찬송", "hymn", "hymns"].contains(token.lowercased()) {
                query.hymnal = true
                continue
            }
            if let number = Self.hymnNumber(token, afterHymnal: query.hymnal), query.hymnNumber == nil {
                query.hymnNumber = number
                continue
            }
            if let facet = Self.reading(token) { query.take(facet); continue }
            query.words.append(raw)
        }
        return query
    }

    /// 「288장」 — or 「288」 just after 「찬송가」.
    private static func hymnNumber(_ token: String, afterHymnal: Bool) -> Int? {
        var digits = token
        if digits.hasSuffix("장") { digits.removeLast() } else if !afterHymnal { return nil }
        guard let number = Int(digits), (1...645).contains(number) else { return nil }
        return number
    }

    private enum Facet {
        case filler, tempo(Tempo), key(SongKey), slot(SongIndex.Slot), theme(String)
    }

    /// A word as what it asks for: as typed, then without its particle
    /// (「마지막에」), then without a 「찬양」 stuck on (「감사찬양」).
    private static func reading(_ token: String) -> Facet? {
        if let facet = facet(token) { return facet }
        if let particle = particles.first(where: { token.hasSuffix($0) && token.count > $0.count + 1 }),
           let facet = facet(String(token.dropLast(particle.count))) { return facet }
        for tail in ["찬양곡", "찬양", "곡"] where token.hasSuffix(tail) && token.count > tail.count {
            return facet(String(token.dropLast(tail.count)))
        }
        return nil
    }

    private static func facet(_ word: String) -> Facet? {
        let lower = word.lowercased()
        if filler.contains(lower) { return .filler }
        if let pace = tempo(lower) { return .tempo(pace) }
        if word.count <= 6, let key = SongKey(word) { return .key(key) }
        if let place = SongIndex.Slot(tag: lower) ?? slotPrefix(lower) { return .slot(place) }
        if let theme = theme(lower) { return .theme(theme) }
        return nil
    }

    /// The first of each kind is kept: 「빠른 느린」 is 빠름.
    private mutating func take(_ facet: Facet) {
        switch facet {
        case .filler: break
        case .tempo(let pace): if tempo == nil { tempo = pace }
        case .key(let found): if key == nil { key = found }
        case .slot(let place): if slot == nil { slot = place }
        case .theme(let name): if !themes.contains(name) { themes.append(name) }
        }
    }

    private static func tempo(_ word: String) -> Tempo? {
        if let pace = Tempo(word) { return pace }
        for (prefix, pace) in [("빠른", Tempo.fast), ("느린", .slow), ("신나는", .fast), ("잔잔한", .slow)]
        where word.hasPrefix(prefix) { return pace }
        return nil
    }

    private static func slotPrefix(_ word: String) -> SongIndex.Slot? {
        for (prefix, place) in [("입례", SongIndex.Slot.opening), ("여는", .opening), ("시작", .opening),
                                ("헌금", .offering), ("봉헌", .offering), ("헌신찬양", .dedication),
                                ("마무리", .closing), ("파송", .closing), ("마지막", .closing)]
        where word.hasPrefix(prefix) { return place }
        return nil
    }

    /// A theme by its name, a tag that means it, or a word of its own.
    private static func theme(_ word: String) -> String? {
        if let theme = SongThemes.theme(forTag: word) { return theme.name }
        return SongThemes.all.first { theme in
            theme.words.contains(word) || theme.aliases.contains { word.hasPrefix($0) && $0.count >= 2 }
        }?.name
    }

    /// The query, said back as chips.
    var chips: [String] { parts.map(\.label) }

    /// Each chip and the words that ask for it again — so taking one chip
    /// off is the query typed without it.
    var parts: [(label: String, token: String)] {
        var out: [(String, String)] = []
        if let key { out.append((key.name, key.name)) }
        if let tempo { out.append((tempo.rawValue, tempo.rawValue)) }
        out += themes.map { ($0, $0) }
        if let slot { out.append((slot.rawValue, slot.rawValue.replacingOccurrences(of: " ", with: ""))) }
        if resting { out.append(("오래 안 부른", "오래 안 부른")) }
        if often { out.append(("요즘 많이 부른", "요즘 많이 부른")) }
        if unsung { out.append(("안 불러본", "안 불러본")) }
        if hymnal { out.append(("찬송가", "찬송가")) }
        if let hymnNumber { out.append(("\(hymnNumber)장", "\(hymnNumber)장")) }
        out += words.map { ($0, $0) }
        return out
    }

    /// The text that asks for this query less one of its chips.
    func text(without index: Int) -> String {
        parts.enumerated().filter { $0.offset != index }.map(\.element.token).joined(separator: " ")
    }

    func matches(_ entry: SongIndex.Entry, now: Date = Date()) -> Bool {
        // Any key it is known in: played, 원키, a chart's, a video's.
        if let key, !entry.keys.contains(where: { $0.key == key }) { return false }
        if let tempo, entry.tempo != tempo { return false }
        for theme in themes where !entry.themes.contains(theme) { return false }
        if let slot, !entry.slots.contains(slot) { return false }
        if resting {
            guard let last = entry.lastSung(before: now),
                  let halfYear = Calendar.current.date(byAdding: .month, value: -6, to: now),
                  last < halfYear, !entry.isComing(after: now) else { return false }
        }
        if often {
            guard let halfYear = Calendar.current.date(byAdding: .month, value: -6, to: now),
                  entry.sung.filter({ $0 >= halfYear && $0 <= now }).count >= 2 else { return false }
        }
        if unsung, entry.isTeamSong { return false }
        if hymnal, !entry.isHymn { return false }
        if let hymnNumber, entry.hymn != hymnNumber { return false }
        if !words.isEmpty {
            let title = SongSearchSuggestions.normalised(entry.title)
            for word in words where !title.contains(SongSearchSuggestions.normalised(word)) { return false }
        }
        return true
    }
}

extension SongIndex.Built {
    /// The songs a query asks for, and the words it left out: a word no
    /// title has — 「주일」, 「축복송」 — would otherwise leave nothing at all
    /// of a question the rest of it answers.
    func answer(_ query: SongQuery, now: Date = Date()) -> (entries: [SongIndex.Entry], unknown: [String]) {
        guard query.isFaceted else { return (search(query, now: now), []) }
        let unknown = query.words.filter { word in
            let wanted = SongSearchSuggestions.normalised(word)
            return !wanted.isEmpty && !entries.contains { SongSearchSuggestions.normalised($0.title).contains(wanted) }
        }
        var asked = query
        asked.words.removeAll { unknown.contains($0) }
        return (search(asked, now: now), unknown)
    }

    /// The songs a query asks for: the team's first.
    func search(_ query: SongQuery, now: Date = Date()) -> [SongIndex.Entry] {
        entries.filter { query.matches($0, now: now) }.sorted { a, b in
            let x = a.timesSung(before: now), y = b.timesSung(before: now)
            if x != y { return x > y }
            if a.isNoted != b.isNoted { return a.isNoted }
            // A theme the leader confirmed beats one only suggested.
            let ca = query.themes.filter(a.confirmedThemes.contains).count
            let cb = query.themes.filter(b.confirmedThemes.contains).count
            if ca != cb { return ca > cb }
            return a.title < b.title
        }
    }
}
