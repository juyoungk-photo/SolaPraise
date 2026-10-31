//
//  SongListText.swift
//  SolaPraise
//
//  Songs out of a list someone posted — a blog or café post of 찬양 by key,
//  copied and pasted. 「G키 찬양」 as a heading, numbered titles under it,
//  an artist after a dash; the next heading starts the next key.
//
//  WHY pasted, not fetched: every blog lays its post out differently and
//  a page scraper breaks with the next post. A person finds the post and
//  copies it; this reads what they copied, and they check every line in a
//  preview before anything is written.
//
//  Foundation only: Tools/check-song-library.swift runs it.
//

import Foundation

enum SongListText {

    struct Entry: Equatable {
        var title: String
        /// As written, e.g. 「G」 or 「B♭m」; empty when no key was given.
        var key: String
        var artist: String
    }

    /// Every song in the text, in order, each with the key of the heading
    /// above it or the key written on its own line.
    static func parse(_ text: String) -> [Entry] {
        var current = ""
        var out: [Entry] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !isNoise(line) else { continue }
            let found = keyIn(line)
            if let found, isHeading(line, without: found.range) {
                current = found.key.name
                continue
            }
            var rest = line
            var key = current
            if let found {
                key = found.key.name
                rest.removeSubrange(found.range)
            }
            guard let (title, artist) = titleAndArtist(rest) else { continue }
            out.append(Entry(title: title, key: key, artist: artist))
        }
        return out
    }

    // MARK: - Lines

    /// Links, dates, hashtags, sentences: not songs.
    static func isNoise(_ line: String) -> Bool {
        let lower = line.lowercased()
        if lower.contains("http") || lower.contains("www.") { return true }
        if line.allSatisfy({ $0 == "#" || $0.isLetter || $0.isNumber || $0 == " " || $0 == "_" }),
           line.split(separator: " ").allSatisfy({ $0.hasPrefix("#") }) { return true }
        if line.range(of: #"^\d{2,4}[.\-/]\s?\d{1,2}[.\-/]\s?\d{1,2}"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// A heading is a line that is a key and words around it that say
    /// "list": 「G키 찬양」「★ A Key ★」「<D코드 찬양 모음>」「Key: E♭」.
    static func isHeading(_ line: String, without range: Range<String.Index>) -> Bool {
        var rest = line
        rest.removeSubrange(range)
        // A numbered line is a song, even with a key on it.
        if line.range(of: #"^\s*\d+\s*[.)\]:]"#, options: .regularExpression) != nil { return false }
        var words = rest.lowercased()
        for filler in ["찬양", "모음", "리스트", "목록", "추천", "곡", "송", "list", "songs", "song", "worship",
                       "키", "key", "코드", "of", "의", "로", "으로", "에서", "편"] {
            words = words.replacingOccurrences(of: filler, with: " ")
        }
        return words.unicodeScalars.allSatisfy { !CharacterSet.letters.contains($0) && !CharacterSet.decimalDigits.contains($0) }
    }

    /// The key a line names, and where — 「(G)」「[A]」「A키」「Key of E」
    /// 「E♭ key」「Bm」 standing alone. Letters inside an English word are
    /// not keys.
    static func keyIn(_ line: String) -> (key: SongKey, range: Range<String.Index>)? {
        let note = #"([A-G](?:#|♯|b|♭)?(?:m(?!aj)|minor|min)?)"#
        let patterns = [
            #"[\(\[\{<「【]\s*(?:key\s*(?:of|:)?\s*)?"# + note + #"\s*(?:키|key|코드|장조|단조|major)?\s*[\)\]\}>」】]"#,
            #"(?i:key)\s*(?:of|:)?\s*"# + note + #"(?![A-Za-z])"#,
            #"(?<![A-Za-z])"# + note + #"\s*(?:키|(?i:key)|코드|장조|단조)"#,
            #"^\s*[-–—★☆*#=:·•]*\s*"# + note + #"\s*[-–—★☆*#=:·•]*\s*$"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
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

    /// The title, and an artist after a dash, slash or bar, or in a
    /// trailing parenthesis. Numbering, bullets and emoji go.
    static func titleAndArtist(_ line: String) -> (String, String)? {
        var text = line
        text = text.replacingOccurrences(of: #"^\s*(?:\d+\s*[.)\]:]?|[-–—•·*▶►▷✔✓☞→>※○●◦❤♡♥]+)\s*"#,
                                         with: "", options: .regularExpression)
        text = String(text.unicodeScalars.filter { !($0.properties.isEmojiPresentation || $0.properties.isEmoji && $0.value > 0x2000 && !"♭♯".unicodeScalars.contains($0)) })
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t-–—:·•*\"'“”‘’"))
        var title = text, artist = ""
        for separator in [" - ", " – ", " — ", " / ", " | ", " ㅡ "] {
            if let range = text.range(of: separator) {
                title = String(text[..<range.lowerBound])
                artist = String(text[range.upperBound...])
                break
            }
        }
        if artist.isEmpty, title.hasSuffix(")"), let open = title.lastIndex(of: "("), open != title.startIndex {
            artist = String(title[title.index(after: open)..<title.index(before: title.endIndex)])
            title = String(title[..<open])
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " \t-–—:·\"'“”‘’"))
        artist = artist.trimmingCharacters(in: CharacterSet(charactersIn: " \t-–—:·()\"'“”‘’"))
        guard title.contains(where: \.isLetter), title.count <= 40 else { return nil }
        // A sentence is not a title.
        if title.hasSuffix("."), title.count > 12 { return nil }
        for ending in ["니다", "해요", "어요", "아요", "세요", "네요", "구요"] where title.hasSuffix(ending) || title.contains(ending + " ") {
            return nil
        }
        return (title, artist)
    }
}
