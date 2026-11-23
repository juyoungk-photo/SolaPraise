//
//  ScoreChordText.swift
//  SolaPraise
//
//  Deciding whether a piece of text on a score is a chord symbol, and
//  transposing it if it is.
//
//  This is the part that has to be right. Everything else in the feature —
//  reading text off an image, drawing the new symbol back — is mechanical,
//  but a symbol wrongly RECOGNISED puts a chord on a chart that nobody
//  played, and a symbol wrongly REJECTED leaves the old key sitting in the
//  middle of a transposed page. The second is worse: a chart in two keys at
//  once is unplayable in a way an obviously missing chord is not.
//
//  So it is deliberately conservative, and it is pure string handling with
//  no Vision, no UIKit and no file access, so it can be exercised directly.
//  See Tools/check-score-chords.swift.
//
//  WHAT MAKES THIS TRACTABLE AT ALL: Korean worship scores have Korean
//  lyrics. A run of Latin letters on the page is therefore almost always a
//  chord rather than a word, which is a far better starting position than
//  an English chart would give. An English score will produce false
//  positives on "A", "Am", "Be", "Dad" — and that is called out to the user
//  rather than hidden, because the app cannot tell the difference.
//

import Foundation
public 
enum ScoreChordText {

    /// A chord symbol found in a piece of recognised text.
    public struct Parsed: Equatable {
        public let root: Int           // 0 = C
        public let suffix: String      // "m7", "sus4", "" …
        public let bass: Int?          // slash chord
        /// Whether the original was written with flats, so the transposed
        /// one can be written the same way.
        public let usesFlats: Bool
        /// The colour notes written after the quality in brackets — 「(9)」
        /// of 「C♯m7(9)」 — as written; they end `suffix` too. "" for none.
        public let tensions: String

        public init(root: Int, suffix: String, bass: Int?, usesFlats: Bool, tensions: String = "") {
            self.root = root
            self.suffix = suffix
            self.bass = bass
            self.usesFlats = usesFlats
            self.tensions = tensions
        }

        /// The chord without its bracketed tensions: what it is, where a
        /// voicing or a detector has no word for the colour — 「m7」 of
        /// 「m7(9)」.
        public var quality: String { String(suffix.dropLast(tensions.count)) }
    }

    private static let sharpNames = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]
    private static let flatNames  = ["C","Db","D","Eb","E","F","Gb","G","Ab","A","Bb","B"]

    /// Suffixes a chord symbol may carry. Longest first, so "maj7" is tried
    /// before "m" would ever match the "m" inside it.
    public static let suffixes: [String] = [
        "maj7#11", "maj7", "maj9", "maj13", "maj", "M7", "M9", "Maj7", "M",
        "m(maj7)", "mmaj7", "mM7", "m7(b5)", "m7b5", "m7", "m9", "m11", "m13", "m6/9", "m6", "min", "m",
        "sus2", "sus4", "sus",
        "add9", "add2", "add4", "add11",
        "dim7", "dim", "aug",
        "7sus4", "7sus2", "7sus", "9sus4", "7(b9)", "7(#9)", "7b9", "7#9", "7b5", "7#5",
        "6/9", "69", "13", "11", "9", "7", "6", "5",
        // 「A2」, 「D4」: how worship charts write add2 and sus4.
        "2", "4",
        "°", "ø", "+", ""
    ]

    // MARK: - Parsing

    /// Reads a chord symbol, or returns nil when the text is not one.
    ///
    /// The whole token must be a chord. A partial match is how "Faith"
    /// becomes F and "Amen" becomes Am, which would scatter invented chords
    /// across a page of English lyrics.
    public static func parse(_ raw: String) -> Parsed? {
        let text = normalise(raw)
        guard !text.isEmpty, text.count <= 10 else { return nil }

        guard let (root, rootFlats, afterRoot) = readNote(text) else { return nil }
        var usesFlats = rootFlats

        var remainder = afterRoot
        var bass: Int?
        if let slash = remainder.firstIndex(of: "/") {
            let bassText = String(remainder[remainder.index(after: slash)...])
            guard let (bassNote, bassFlats, rest) = readNote(bassText), rest.isEmpty else { return nil }
            bass = bassNote
            remainder = String(remainder[..<slash])
            // 「C/B♭」: a root with no accidental says nothing, and the
            // bass is written in flats — spelled from the root alone it
            // came back 「C/A#」.
            if afterRoot.count == text.count - 1, bassFlats { usesFlats = true }
        }

        // Whatever is left has to be a suffix this vocabulary knows. An
        // unknown tail means the token was a word that merely began like a
        // chord, which is exactly the case to reject.
        if let suffix = knownSuffix(remainder) {
            return Parsed(root: root, suffix: suffix, bass: bass, usesFlats: usesFlats)
        }
        // Or a known one with its colour notes in brackets after it.
        guard let (quality, tensions) = tensioned(remainder) else { return nil }
        return Parsed(root: root, suffix: quality + tensions, bass: bass, usesFlats: usesFlats, tensions: tensions)
    }

    /// Colour notes a chart puts in brackets after the quality: 「C♯m7(9)」,
    /// 「E♭7(sus4)」, 「G7(♭9,13)」, 「Dm7(add11)」 — how Korean and Japanese
    /// charts write what an American one calls C♯m9 or G13♭9. The chord is
    /// the quality before the bracket; the tensions colour it, and do not
    /// move when it is transposed, being counted from its root. Only these:
    /// 「G(Live)」 and 「A(1)」 are not chords.
    public static let tensionNames: Set<String> = [
        "9", "b9", "#9", "-9", "+9", "11", "#11", "+11", "13", "b13", "-13",
        "b5", "#5", "-5", "+5", "6", "69",
        "add9", "add11", "add13", "add2", "add4", "sus4", "sus2", "sus", "omit3", "omit5",
    ]

    /// A known quality and a bracket of tensions after it, or nil.
    private static func tensioned(_ text: String) -> (quality: String, tensions: String)? {
        guard text.hasSuffix(")"), let open = text.firstIndex(of: "("), text.filter({ $0 == "(" }).count == 1
        else { return nil }
        let before = String(text[..<open])
        let inside = String(text[text.index(after: open)..<text.index(before: text.endIndex)])
        // Split at commas, and where an alteration follows a number with
        // none: 「(13♭5)」 is 13 and ♭5, 「(♭9♯11)」 ♭9 and ♯11.
        let items = inside.replacingOccurrences(of: #"(?<=[0-9])(?=[b#+-])"#, with: ",", options: .regularExpression)
            .split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !items.isEmpty, items.allSatisfy({ tensionNames.contains($0) }) else { return nil }
        let quality: String
        if before.isEmpty { quality = "" } else {
            guard let known = knownSuffix(before) else { return nil }
            quality = known
        }
        return (quality, "(" + inside + ")")
    }

    /// The suffix as this vocabulary spells it, accepting how charts print
    /// it: raised in parentheses — 「G(sus4)」, 「G(SUS4)」 — or in capitals.
    /// A 「G(sus4)」 read as nothing left a G on a transposed page, in the
    /// old key, on every chart typeset that way.
    private static func knownSuffix(_ text: String) -> String? {
        var candidates = [text]
        // Not 「C(9)」: a 9 alone in brackets is a colour added to the
        // triad — C add 9 — and 「C9」 is a seventh chord. It stays as
        // printed (`tensioned`); it was moved as 「F9」.
        if text.hasPrefix("("), text.hasSuffix(")"), text.count > 2,
           !["(9)", "(11)", "(13)"].contains(text) {
            candidates.append(String(text.dropFirst().dropLast()))
        }
        for candidate in candidates {
            if suffixes.contains(candidate) { return candidate }
            // Capitals only for words: 「M7」 is major and 「m7」 minor, so a
            // two-letter suffix keeps its case.
            if candidate.count >= 3, suffixes.contains(candidate.lowercased()) { return candidate.lowercased() }
        }
        return nil
    }

    /// Note letter plus optional accidental, and what follows it.
    private static func readNote(_ text: String) -> (note: Int, flats: Bool, rest: String)? {
        guard let first = text.first,
              let base = "CDEFGAB".firstIndex(of: first) else { return nil }
        let semitonesFromC = [0, 2, 4, 5, 7, 9, 11]
        var value = semitonesFromC["CDEFGAB".distance(from: "CDEFGAB".startIndex, to: base)]

        var rest = String(text.dropFirst())
        var flats = false
        if let accidental = rest.first {
            if accidental == "#" { value += 1; rest = String(rest.dropFirst()) }
            else if accidental == "b" {
                // "b" is also the start of no suffix at all, but a lone "b"
                // after a note letter is always an accidental in practice —
                // there is no chord quality that begins with it.
                value -= 1; flats = true; rest = String(rest.dropFirst())
            }
        }
        return ((value + 12) % 12, flats, rest)
    }

    /// Unicode accidentals and the stray spaces OCR leaves behind.
    private static func normalise(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "♯", with: "#")
            .replacingOccurrences(of: "♭", with: "b")
            .replacingOccurrences(of: "∕", with: "/")
            .replacingOccurrences(of: " ", with: "")
        return conventional(optionalMarks(text).bare)
    }

    // MARK: - How charts write it

    /// A chord as a chart writes it with symbols, spelled as this
    /// vocabulary spells it. The symbols are the standard ones — those
    /// MusicXML names for printing a quality (`use-symbols`) and an
    /// alteration (`plus-minus`), and publishers' abbreviations:
    ///
    /// - a minor as a dash, 「E-7」 「B♭-7/F」 「A-」 → 「Em7」 「B♭m7/F」 「Am」;
    ///   a lyric's 「A-」 is told from it by where it stands, not here;
    /// - an alteration with a minus or a plus, 「G7-9」 「C7+5」 「E7+9/G♯」 →
    ///   ♭9, ♯5, ♯9 — never the other way: 「-」 read as a ♯ turned 「F7-9」
    ///   into F7♯9;
    /// - a major seventh as a triangle, 「CΔ」 「CΔ7」 「CΔ9」 「C-Δ7」 →
    ///   「Cmaj7」 「Cmaj9」 「Cm(maj7)」, and as 「ma7」;
    /// - 「mi7」 for m7; 「ø7」 for m7♭5; 「°7」, 「o7」 for dim7; 「+7」, 「7+」
    ///   for 7♯5.
    ///
    /// Anything else is left as it was: 「A-men」 is no chord.
    public static func conventional(_ raw: String) -> String {
        var word = raw
        let root = #"^(\(?[A-G](?:#|b|♯|♭)?)"#
        func spell(_ pattern: String, _ template: String) {
            word = word.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        spell(root + #"[-–−](?=$|[0-9/)(]|maj|Δ|△|sus|add)"#, "$1m")
        spell(root + #"mi(?=$|[0-9/)(]|maj|Δ|△)"#, "$1m")
        spell(root + #"[Mm]a(?=7|9|13)"#, "$1maj")
        spell(root + #"(m?)[Δ△](9|13)"#, "$1$2maj$3")
        spell(root + #"m[Δ△]7?"#, "$1m(maj7)")
        spell(root + #"[Δ△]7?"#, "$1maj7")
        spell(root + #"[øØ]7"#, "$1m7b5")
        spell(root + #"[°ºo]7"#, "$1dim7")
        spell(root + #"º(?=$|[/)])"#, "$1°")
        spell(root + #"\+7"#, "$17#5")
        spell(root + #"7\+(?=$|[/)])"#, "$17#5")
        // An alteration after the number it alters: 「7-9」, 「(13-5)」.
        spell(#"(?<=[0-9])[-–−](5|9|11|13)"#, "b$1")
        spell(#"(?<=[0-9])\+(5|9|11|13)"#, "#$1")
        return word
    }

    // MARK: - Optional chords

    /// 「(E7)」 — or a run of them, 「(A  E/G#  F#m)」, the bracket opening
    /// on the first and closing on the last: chords to play or leave out.
    /// The brackets are not the chord's name, so it is read without them;
    /// but they are what the player is told, so they are kept with it and
    /// put back round it in any key (`marked`). A bracket inside — 「G(sus4)」,
    /// the quality raised — is the chord's own, and is no mark.
    public static func optionalMarks(_ raw: String) -> (opens: Bool, closes: Bool, bare: String) {
        var text = raw
        let opens = text.hasPrefix("(") && text.count > 1
        if opens { text.removeFirst() }
        // Closing only when it closes nothing inside: 「G(sus4)」 is whole.
        let closes = text.hasSuffix(")") && text.count > 1
            && text.filter({ $0 == ")" }).count > text.filter({ $0 == "(" }).count
        if closes { text.removeLast() }
        return (opens, closes, text)
    }

    /// A chord written as `original` was: its brackets round `symbol`.
    public static func marked(_ symbol: String, like original: String) -> String {
        let marks = optionalMarks(original.trimmingCharacters(in: .whitespaces))
        return (marks.opens ? "(" : "") + symbol + (marks.closes ? ")" : "")
    }

    /// A bass note alone — 「/B」, 「/F#」: the chord before it, over a new
    /// bass, as worship charts write a walking line (C  /B  /A). Read where
    /// a person wrote it (the stand's 코드 고치기), where it is drawn, and by
    /// the glyph reader on a chord row (ChordGlyphs): not by `parse`, which
    /// also judges text read off a page, where a stray slash is not a chord.
    public static func bassOnly(_ raw: String) -> (bass: Int, usesFlats: Bool)? {
        let text = normalise(raw)
        guard text.hasPrefix("/"), let (note, flats, rest) = readNote(String(text.dropFirst())), rest.isEmpty
        else { return nil }
        return (note, flats)
    }

    /// A bass note alone, moved: 「/B」 up two is 「/C#」.
    public static func transposeBassOnly(_ raw: String, by semitones: Int, useFlats: Bool? = nil) -> String? {
        guard let (bass, flats) = bassOnly(raw) else { return nil }
        let names = (useFlats ?? flats) ? flatNames : sharpNames
        return marked("/" + names[((bass + semitones) % 12 + 12) % 12], like: raw)
    }

    // MARK: - Transposing

    /// The transposed symbol, written the way the original was.
    ///
    /// Accidental style is preserved rather than chosen: a chart written in
    /// flats stays in flats. Picking "correctly" per key would mean deciding
    /// that a team's own chart is written wrong, and the point here is to
    /// hand back the same page a step higher.
    public static func transpose(_ parsed: Parsed, by semitones: Int) -> String {
        let names = parsed.usesFlats ? flatNames : sharpNames
        let root = names[((parsed.root + semitones) % 12 + 12) % 12]
        guard let bass = parsed.bass else { return root + parsed.suffix }
        let bassName = names[((bass + semitones) % 12 + 12) % 12]
        return root + parsed.suffix + "/" + bassName
    }

    /// Convenience: text in, transposed text out, nil when it is not a chord.
    /// An optional chord stays one: 「(E7)」 up two is 「(F#7)」.
    public static func transpose(text: String, by semitones: Int) -> String? {
        guard let parsed = parse(text) else { return nil }
        return marked(transpose(parsed, by: semitones), like: text)
    }

    /// The MAJOR key a chart is probably in, as a root (0 = C), in the
    /// order its chords appear.
    ///
    /// Not the most common root, which was the first rule and was wrong on
    /// a real chart: a song in G with one more D chord than G chords came
    /// out "in D", and the whole page was transposed six steps instead of
    /// one. A key is the set of chords that belong to it, so each of the
    /// twelve keys is scored by how well the chords fit — the I, IV and V
    /// count most, ii, iii and vi a little less, a chord outside the key
    /// counts against it — and songs tend to open and close on the tonic.
    /// A minor song comes out as its relative major, which shares its
    /// chords; ScoreRecognition.shift compares like with like.
    public static func likelyRoot(of symbols: [String]) -> Int? {
        let chords = symbols.compactMap(parse)
        guard !chords.isEmpty else { return nil }

        func isMinor(_ c: Parsed) -> Bool {
            c.suffix.hasPrefix("m") && !c.suffix.hasPrefix("maj")
        }
        var best: (key: Int, score: Double)?
        for key in 0..<12 {
            var score = 0.0
            for chord in chords {
                switch ((chord.root - key) % 12 + 12) % 12 {
                case 0, 5, 7: score += isMinor(chord) ? 0.3 : 2      // I, IV, V
                case 2, 4, 9: score += isMinor(chord) ? 1.5 : 0.5    // ii, iii, vi
                case 10:      score += 0.2                           // ♭VII, common in worship
                default:      score -= 1
                }
            }
            if let first = chords.first, first.root == key, !isMinor(first) { score += 2 }
            if let last = chords.last, last.root == key, !isMinor(last) { score += 3 }
            // The relative minor's tonic at the edges points here too.
            if let last = chords.last, last.root == (key + 9) % 12, isMinor(last) { score += 2 }
            if best == nil || score > best!.score { best = (key, score) }
        }
        return best?.key
    }

    /// A key written in a chart's file name or title — 「Album Title
    /// (G).pdf」, 「주님 뜻대로 [Bb]」, 「Key of E」, 「Key: F#m」, 「A키」.
    ///
    /// WHY: guessing the key from the chords is right most of the time and
    /// wrong when recognition missed some, or when a song lives on its IV.
    /// Publishers and teams usually name the file by its key, and what the
    /// file says is what was printed — so a key in the name wins, and the
    /// chord estimate is only a fallback and a cross-check.
    ///
    /// Only a key standing alone counts: 「(G)」 but not 「(Gospel)」, 「Key of
    /// E」 but not 「Edition」. Returns the relative MAJOR root (0 = C), to
    /// compare with likelyRoot, and the key as written.
    public static func keyHint(in name: String) -> (root: Int, written: String)? {
        var text = name.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
        if let dot = text.range(of: #"\.(pdf|png|jpe?g|heic)$"#, options: [.regularExpression, .caseInsensitive]) {
            text.removeSubrange(dot)
        }
        let key = #"([A-G][#b]?)(m(?:in(?:or)?)?|\s?[Mm]ajor|\s?minor)?"#
        let patterns = [
            #"(?i:key)\s*(?:of|:|=|-)?\s*"# + key + #"(?![A-Za-z#])"#,   // Key of G, Key: F#m
            #"[(\[]\s*"# + key + #"\s*(?:(?i:key))?\s*[)\]]"#,         // (G) [Bb] (Em) (G key)
            #"(?<![A-Za-z])"# + key + #"\s?키"#,                             // G키, Bb 키
            #"(?<![A-Za-z])"# + key + #"\s*(?i:key)(?![A-Za-z])"#,          // G Key
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let noteRange = Range(match.range(at: 1), in: text),
                  let (note, _, rest) = readNote(String(text[noteRange])), rest.isEmpty else { continue }
            let quality = Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? ""
            let minor = quality.lowercased().contains("m") && !quality.lowercased().contains("major")
            let written = String(text[noteRange]) + (minor ? "m" : "")
            return ((note + (minor ? 3 : 0)) % 12, written)
        }
        return nil
    }
}
