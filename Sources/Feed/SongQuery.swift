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
    /// Words that are none of the above, as typed.
    var words: [String] = []

    /// Anything beyond plain words: a query the index answers rather than
    /// the title search alone.
    var isFaceted: Bool { key != nil || tempo != nil || !themes.isEmpty || slot != nil || resting }

    /// Words that ask for nothing: 「G 찬양」 is 「G」.
    private static let filler: Set<String> = ["찬양", "곡", "노래", "찬양곡", "song", "songs", "worship", "의", "인", "한", "로", "으로"]

    static func parse(_ text: String) -> SongQuery {
        var query = SongQuery()
        var tokens = text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        // 「오래 안 부른」 「안 부른」 「오랜만」 — two or three words for one ask.
        let joined = tokens.joined(separator: " ")
        for phrase in ["오래 안 부른", "한동안 안 부른", "안 부른", "오랜만에", "오랜만"] where joined.contains(phrase) {
            query.resting = true
            let remove = phrase.split(separator: " ").map(String.init)
            for word in remove { if let i = tokens.firstIndex(of: word) { tokens.remove(at: i) } }
            break
        }
        for raw in tokens {
            var token = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#.!?"))
            let lower = token.lowercased()
            if filler.contains(lower) { continue }
            if query.tempo == nil, let pace = Self.tempo(lower) { query.tempo = pace; continue }
            if query.key == nil, token.count <= 6, let key = SongKey(token) { query.key = key; continue }
            if query.slot == nil, let place = SongIndex.Slot(tag: lower) { query.slot = place; continue }
            if let place = Self.slotPrefix(lower), query.slot == nil { query.slot = place; continue }
            if let theme = Self.theme(lower) {
                if !query.themes.contains(theme) { query.themes.append(theme) }
                continue
            }
            // 「감사찬양」: the filler stuck on the end.
            for tail in ["찬양곡", "찬양", "곡"] where token.hasSuffix(tail) && token.count > tail.count {
                token = String(token.dropLast(tail.count))
                break
            }
            if token != raw, let theme = Self.theme(token.lowercased()) {
                if !query.themes.contains(theme) { query.themes.append(theme) }
                continue
            }
            query.words.append(raw)
        }
        return query
    }

    private static func tempo(_ word: String) -> Tempo? {
        if let pace = Tempo(word) { return pace }
        for (prefix, pace) in [("빠른", Tempo.fast), ("느린", .slow), ("신나는", .fast), ("잔잔한", .slow)]
        where word.hasPrefix(prefix) { return pace }
        return nil
    }

    private static func slotPrefix(_ word: String) -> SongIndex.Slot? {
        for (prefix, place) in [("입례", SongIndex.Slot.opening), ("여는", .opening), ("헌금", .offering),
                                ("봉헌", .offering), ("마무리", .closing), ("파송", .closing)]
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
        out += words.map { ($0, $0) }
        return out
    }

    /// The text that asks for this query less one of its chips.
    func text(without index: Int) -> String {
        parts.enumerated().filter { $0.offset != index }.map(\.element.token).joined(separator: " ")
    }

    func matches(_ entry: SongIndex.Entry, now: Date = Date()) -> Bool {
        if let key, entry.teamKey != key, entry.originalKey != key { return false }
        if let tempo, entry.tempo != tempo { return false }
        for theme in themes where !entry.themes.contains(theme) { return false }
        if let slot, !entry.slots.contains(slot) { return false }
        if resting {
            guard let last = entry.lastSung(before: now),
                  let halfYear = Calendar.current.date(byAdding: .month, value: -6, to: now),
                  last < halfYear, !entry.isComing(after: now) else { return false }
        }
        if !words.isEmpty {
            let title = SongSearchSuggestions.normalised(entry.title)
            for word in words where !title.contains(SongSearchSuggestions.normalised(word)) { return false }
        }
        return true
    }
}

extension SongIndex.Built {
    /// The songs a query asks for: the team's first.
    func search(_ query: SongQuery, now: Date = Date()) -> [SongIndex.Entry] {
        entries.filter { query.matches($0, now: now) }.sorted { a, b in
            let x = a.timesSung(before: now), y = b.timesSung(before: now)
            if x != y { return x > y }
            if a.isInLibrary != b.isInLibrary { return a.isInLibrary }
            // A theme the leader confirmed beats one only suggested.
            let ca = query.themes.filter(a.confirmedThemes.contains).count
            let cb = query.themes.filter(b.confirmedThemes.contains).count
            if ca != cb { return ca > cb }
            return a.title < b.title
        }
    }
}
