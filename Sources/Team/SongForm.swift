//
//  SongForm.swift
//  SolaPraise
//
//  진행: the order a song's parts are played in this week —
//  「I V1 C V2 C B C C O」 — planned by the leader, kept in the song's
//  Notes cell on the team's sheet as 「진행: I V1 C V2 C B C C O」, beside
//  the 헌금송 mark and whatever else the notes say.
//
//  WHY THE NOTES CELL: the team reads the sheet without the app, and a
//  leader may write the 진행 there by hand. So it is read the way people
//  write it — 「1절 후렴 2절 후렴 브릿지」, 「Verse 1, Chorus x2」, 「V1-C-B」 —
//  and written back short, in the letters a band calls out.
//
//  Pure, so what is read and written is checked without the app
//  (Tools/check-song-form.swift).
//

import Foundation

struct SongForm: Equatable {
    /// Each part as played, in order: 「I」, 「V1」, 「PC」, 「C」, 「B」 …
    var parts: [String]

    var isEmpty: Bool { parts.isEmpty }

    /// 「I V1 C V2 C B C C O」.
    var text: String { parts.joined(separator: " ") }

    /// The parts a leader picks from, in the order a song usually runs.
    static let palette = ["I", "V1", "V2", "V3", "PC", "C", "B", "IT", "T", "O"]

    /// What each letter means, for whoever has not met it.
    static let names: [String: String] = [
        "I": "전주", "V": "절", "PC": "프리코러스", "C": "후렴", "B": "브릿지",
        "IT": "간주", "T": "태그", "O": "후주",
    ]

    /// The part's meaning in Korean: 「V2」 → 「2절」, 「C」 → 「후렴」.
    static func name(of part: String) -> String {
        let letters = part.prefix { $0.isLetter }
        let number = part.dropFirst(letters.count)
        guard let base = names[String(letters)] else { return part }
        if letters == "V" { return number.isEmpty ? "절" : "\(number)절" }
        return number.isEmpty ? base : "\(base) \(number)"
    }

    // MARK: - Reading

    /// Words people write for a part, to its letter. Longest first, so
    /// 「pre-chorus」 is read before 「chorus」 could be.
    private static let words: [(String, String)] = [
        ("prechorus", "PC"), ("pre-chorus", "PC"), ("프리코러스", "PC"), ("프리 코러스", "PC"),
        ("interlude", "IT"), ("instrumental", "IT"), ("inst", "IT"), ("간주", "IT"),
        ("intro", "I"), ("전주", "I"),
        ("verse", "V"), ("절", "V"),
        ("chorus", "C"), ("refrain", "C"), ("후렴", "C"),
        ("bridge", "B"), ("브릿지", "B"), ("브리지", "B"),
        ("outro", "O"), ("ending", "O"), ("엔딩", "O"), ("후주", "O"),
        ("tag", "T"), ("태그", "T"),
        ("pre", "PC"),
    ]

    /// A 진행 as written, or nil when nothing in it reads as a part.
    static func parse(_ raw: String) -> SongForm? {
        // 「2절」 puts its number first; every other way of writing puts it
        // after the part (「Verse 2」, 「V2」), so it is turned round first.
        var text = raw.lowercased()
            .replacingOccurrences(of: #"(\d)\s*절"#, with: " v$1 ", options: .regularExpression)
        for (word, letter) in words { text = text.replacingOccurrences(of: word, with: " \(letter.lowercased()) ") }
        // 「x2」, 「×2」, 「*2」 after a part: that part again.
        text = text.replacingOccurrences(of: #"\s*[x×*]\s*(\d)"#, with: " ×$1", options: .regularExpression)
        let tokens = text.split { $0.isWhitespace || ",-→>/|·".contains($0) }.map(String.init)

        var parts: [String] = []
        for token in tokens {
            if token.hasPrefix("×"), let count = Int(token.dropFirst()), let last = parts.last {
                parts += Array(repeating: last, count: max(0, min(count, 8) - 1))
            } else if token.count == 1, token.allSatisfy(\.isNumber), let last = parts.last,
                      ["V", "C", "B", "PC"].contains(last) {
                parts[parts.count - 1] = last + token          // 「Verse 2」
            } else if let part = part(token) {
                parts.append(part)
            }
        }
        return parts.isEmpty ? nil : SongForm(parts: parts)
    }

    /// One token as a part: a letter this vocabulary knows, with a number
    /// after it or not — 「v2」, 「c」, 「pc」.
    private static func part(_ token: String) -> String? {
        let upper = token.uppercased()
        let letters = String(upper.prefix { $0.isLetter })
        let number = upper.dropFirst(letters.count)
        guard ["I", "V", "PC", "C", "B", "IT", "T", "O"].contains(letters),
              number.allSatisfy(\.isNumber), number.count <= 1 else { return nil }
        return letters + number
    }

    // MARK: - The Notes cell

    static let label = "진행"

    /// The 진행 written in a song's notes, and the notes without it.
    static func read(notes: String?) -> (form: SongForm?, rest: String?) {
        guard let notes, !notes.isEmpty else { return (nil, nil) }
        var form: SongForm?
        var rest: [String] = []
        for piece in notes.components(separatedBy: CharacterSet(charactersIn: "·\n")) {
            let trimmed = piece.trimmingCharacters(in: .whitespaces)
            if let range = trimmed.range(of: #"^진행\s*[:：]?\s*"#, options: .regularExpression), form == nil {
                form = parse(String(trimmed[range.upperBound...]))
                if form != nil { continue }
            }
            if !trimmed.isEmpty { rest.append(trimmed) }
        }
        let joined = rest.joined(separator: " · ")
        return (form, joined.isEmpty ? nil : joined)
    }

    /// The notes with this 진행 in place of any earlier one, last — after
    /// the 헌금송 mark and the rest. Nil when nothing is left.
    static func notes(_ form: SongForm?, in current: String?) -> String? {
        let rest = read(notes: current).rest
        let line = form.flatMap { $0.isEmpty ? nil : "\(label): \($0.text)" }
        let parts = [rest, line].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
