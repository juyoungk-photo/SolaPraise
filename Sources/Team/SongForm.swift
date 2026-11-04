//
//  SongForm.swift
//  SolaPraise
//
//  진행: the order a song's parts are played in this week —
//  「I(8마디) V1 C V2 C×2 | B C O」 — planned by the leader, each part with
//  a word of its own if wanted, kept in the song's Notes cell on the
//  team's sheet as 「진행: …」, beside the 헌금송 mark and whatever else
//  the notes say.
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
    /// One part as played: its letter, how many times in a row, and the
    /// leader's word on it — 「I(8마디)」, 「C×2」, 「V(도돌이)」 — as a
    /// leader writes the 진행 on the chart: 「8 마디 – V (도돌이) – PreC –
    /// C … C x2 – Tag x2」 (user, 2026-11-04). `newRound`: the song goes
    /// round again from here, written 「|」.
    struct Part: Equatable {
        var name: String
        var times = 1
        var note: String?
        var newRound = false

        init(_ name: String, times: Int = 1, note: String? = nil, newRound: Bool = false) {
            self.name = name
            self.times = times
            self.note = note
            self.newRound = newRound
        }

        /// 「C×2(크게)」.
        var text: String {
            name + (times > 1 ? "×\(times)" : "") + (note.map { "(\($0))" } ?? "")
        }

        /// 「후렴 두 번, 크게」, for VoiceOver.
        var spoken: String {
            [SongForm.name(of: name) + (times > 1 ? " \(times)번" : ""), note].compactMap { $0 }.joined(separator: ", ")
        }
    }

    /// Each part in order: 「I」, 「V1」, 「PC」, 「C×2」, 「B」 …
    var parts: [Part]

    init(parts: [Part]) { self.parts = parts }

    /// Parts by their letters alone, as a suggestion names them.
    init(parts names: [String]) { self.parts = names.map { Part($0) } }

    var isEmpty: Bool { parts.isEmpty }

    /// 「I(8마디) V1 C×2 | I V2 C」.
    var text: String {
        parts.enumerated().map { index, part in
            (index > 0 && part.newRound ? "| " : "") + part.text
        }.joined(separator: " ")
    }

    /// The parts one by one as they are played: 「C×2」 twice.
    var played: [String] { parts.flatMap { Array(repeating: $0.name, count: max(1, $0.times)) } }

    /// A note as it can be kept in the Notes cell: no brackets, which close
    /// it, and no 「·」 or line break, which end the 진행.
    static func cleanNote(_ text: String) -> String? {
        let cleaned = text
            .replacingOccurrences(of: "·", with: ",")
            .components(separatedBy: CharacterSet(charactersIn: "()（）").union(.whitespacesAndNewlines))
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .replacingOccurrences(of: " ,", with: ",")
        return cleaned.isEmpty ? nil : cleaned
    }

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
        ("prec", "PC"), ("pre", "PC"),
    ]

    /// A 진행 as written, or nil when nothing in it reads as a part.
    /// A word in brackets after a part is its note — 「V(도돌이)」 — kept as
    /// written; 「x2」 after one, how many times; 「|」, the song round again.
    static func parse(_ raw: String) -> SongForm? {
        // Notes out first, as they were written: what is in them is not
        // read for parts (「(key 그대로)」 is no 「ending」).
        var notes: [String] = []
        var source = raw
        while let range = source.range(of: #"[(（][^()（）]*[)）]"#, options: .regularExpression) {
            let inner = String(source[range].dropFirst().dropLast())
            source.replaceSubrange(range, with: " §\(notes.count) ")
            notes.append(inner)
        }
        // 「2절」 puts its number first; every other way of writing puts it
        // after the part (「Verse 2」, 「V2」), so it is turned round first.
        var text = source.lowercased()
            .replacingOccurrences(of: #"(\d)\s*절"#, with: " v$1 ", options: .regularExpression)
        for (word, letter) in words { text = text.replacingOccurrences(of: word, with: " \(letter.lowercased()) ") }
        // 「x2」, 「×2」, 「*2」 after a part: that many times.
        text = text.replacingOccurrences(of: #"\s*[x×*]\s*(\d)"#, with: " ×$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "|", with: " | ")
        let tokens = text.split { $0.isWhitespace || ",-→>/·".contains($0) }.map(String.init)

        var parts: [Part] = []
        var round = false
        var waiting: String?
        for token in tokens {
            if token == "|" {
                round = !parts.isEmpty
            } else if token.hasPrefix("§"), let index = Int(token.dropFirst()), index < notes.count {
                guard let note = cleanNote(notes[index]) else { continue }
                if let last = parts.indices.last {
                    parts[last].note = [parts[last].note, note].compactMap { $0 }.joined(separator: ", ")
                } else {
                    waiting = note
                }
            } else if token.hasPrefix("×"), let count = Int(token.dropFirst()), let last = parts.indices.last {
                parts[last].times = max(1, min(count, 8))
            } else if token.count == 1, token.allSatisfy(\.isNumber), let last = parts.indices.last,
                      ["V", "C", "B", "PC"].contains(parts[last].name) {
                parts[last].name += token          // 「Verse 2」
            } else if let name = part(token) {
                parts.append(Part(name, note: waiting, newRound: round))
                round = false
                waiting = nil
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

    /// This device shows the 진행 on the stand and prints it in PDFs
    /// (「진행 끄기」 on the stand; back on from its 저장·공유 menu).
    static let showsKey = "score.showsForm"

    /// A notice without its 진행 line — nil when that was all of it.
    static func withoutForm(_ notice: String) -> String? {
        let lines = notice.components(separatedBy: "\n").filter { !$0.hasPrefix(label + ":") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Whether a notice carries a 진행.
    static func hasForm(_ notice: String) -> Bool {
        notice.components(separatedBy: "\n").contains { $0.hasPrefix(label + ":") }
    }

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
