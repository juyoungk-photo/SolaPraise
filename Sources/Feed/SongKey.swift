//
//  SongKey.swift
//  SolaPraise
//
//  A song's key as something to group and compare by, and its 빠르기.
//
//  Foundation only: Tools/check-song-key.swift runs it.
//

import Foundation

// MARK: - Keys

/// A key as a group: F♯ and G♭ are one key; minor keys are their own.
struct SongKey: Hashable, Comparable, CustomStringConvertible {
    /// Pitch class, C = 0.
    let root: Int
    let minor: Bool

    init(root: Int, minor: Bool) {
        self.root = ((root % 12) + 12) % 12
        self.minor = minor
    }

    static let majorNames = ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    static let minorNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "G♯", "A", "B♭", "B"]
    static let all: [SongKey] = (0..<12).map { SongKey(root: $0, minor: false) }
        + (0..<12).map { SongKey(root: $0, minor: true) }

    var name: String { minor ? Self.minorNames[root] + "m" : Self.majorNames[root] }
    var description: String { name }

    static func < (a: SongKey, b: SongKey) -> Bool {
        a.minor != b.minor ? !a.minor : a.root < b.root
    }

    private static let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]

    /// A key cell: 「G」「G키」「G key」「Key of G」「Bb」「B♭」「F#」「Em」
    /// 「E minor」「E단조」「D장조」. The whole cell must be the key — a title
    /// with a G in it is not one.
    init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespaces)
        for wrap in ["()", "[]", "{}", "<>", "「」", "【】"] where text.first == wrap.first && text.last == wrap.last && text.count > 2 {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        let lower = text.lowercased()
        for prefix in ["원키", "key of", "key:", "key", "키:"] where lower.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            break
        }
        guard let first = text.first?.uppercased().first, let base = Self.letters[first] else { return nil }
        var rest = Substring(text.dropFirst())
        var root = base
        if let mark = rest.first, "#♯".contains(mark) { root += 1; rest = rest.dropFirst() }
        else if let mark = rest.first, "b♭".contains(mark) { root -= 1; rest = rest.dropFirst() }
        var tail = rest.trimmingCharacters(in: .whitespaces)
        var minor = false
        // Minor first: 「m」 alone, not 「maj」.
        for word in ["minor", "min", "단조"] where tail.lowercased().hasPrefix(word) {
            minor = true; tail = String(tail.dropFirst(word.count)); break
        }
        if !minor, tail.hasPrefix("m"), !tail.lowercased().hasPrefix("maj") {
            minor = true; tail = String(tail.dropFirst())
        }
        tail = tail.trimmingCharacters(in: .whitespaces)
        for word in ["major", "maj", "장조", "단조", "키", "key", "코드"] where tail.lowercased().hasPrefix(word) {
            tail = String(tail.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
        }
        for word in ["키", "key", "코드"] where tail.lowercased().hasPrefix(word) {
            tail = String(tail.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
        }
        guard tail.isEmpty else { return nil }
        self.init(root: root, minor: minor)
    }
}

/// 빠르기, three steps — enough to choose by, few enough to fill in.
enum Tempo: String, CaseIterable, Identifiable {
    case fast = "빠름", medium = "보통", slow = "느림"
    var id: String { rawValue }

    init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespaces).lowercased()
        switch text {
        case "빠름", "빠른", "빠르게", "fast", "up", "uptempo": self = .fast
        case "보통", "중간", "mid", "medium", "moderate": self = .medium
        case "느림", "느린", "느리게", "slow", "ballad", "발라드": self = .slow
        default: return nil
        }
    }
}

extension SongKey {
    /// The key a line names, and where — 「(G)」「[A]」「A키」「Key of E」
    /// 「E♭ key」「Bm」 standing alone. Letters inside an English word are
    /// not keys.
    static func found(in line: String) -> (key: SongKey, range: Range<String.Index>)? {
        let note = #"([A-G](?:#|♯|b|♭)?(?:m(?!aj)|minor|min)?)"#
        let patterns = [
            #"[\(\[\{<「【]\s*(?:key\s*(?:of|:)?\s*)?"# + note + #"\s*(?:키|key|코드|장조|단조|major)?\s*[\)\]\}>」】]"#,
            #"(?i:key)\s*(?:of|:)?\s*"# + note + #"(?![A-Za-z])"#,
            #"(?<![A-Za-z])"# + note + #"\s*(?:키|(?i:key)|코드|장조|단조)"#,
            #"^\s*[-–—★☆*#=:·•]*\s*"# + note + #"\s*[-–—★☆*#=:·•]*\s*$"#
        ]
        for pattern in patterns {
            guard let regex = NSRegularExpression.cached(pattern),
                  let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let whole = Range(match.range, in: line),
                  let noteRange = Range(match.range(at: 1), in: line) else { continue }
            var name = String(line[noteRange])
            // 「단조」 after the note makes it minor.
            if line[whole].contains("단조"), !name.hasSuffix("m") { name += "m" }
            if let key = SongKey(name) { return (key, whole) }
        }
        return nil
    }
}
