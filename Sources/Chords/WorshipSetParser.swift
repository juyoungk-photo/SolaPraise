//
//  WorshipSetParser.swift
//  SolaPraise
//
//  Reads a worship set list out of a video description.
//
//  Worship channels publish exactly what a musician needs, in plain text:
//
//      MARKERS WORSHIP
//      04:45 - 1. 나는 예배자입니다 I'm a Worshipper | E
//      10:15 - 2. 신령과 진정으로 In Spirit, in Truth | E
//
//      어노인팅
//      03:15 나의 예배를 받으소서
//      14:59 호흡 있는 모든 만물
//
//  This is the key the team actually played in, published by them — not a
//  guess from a degraded microphone signal. It is public metadata that
//  arrives free with the snippet we already request, and needs no audio,
//  which is why it exists instead of stream analysis.
//

import Foundation

struct WorshipSetItem: Identifiable, Hashable {
    let id = UUID()
    let start: TimeInterval
    let title: String
    /// Musical key as published, e.g. "E", "Bb", "F#m". Nil when the channel
    /// lists songs without keys.
    let key: String?

    var timeLabel: String {
        let total = Int(start)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%d:%02d", m, s)
    }
}

/// A link to official sheet music, pulled from a channel's own description.
struct SheetMusicLink: Identifiable, Hashable {
    let id = UUID()
    let label: String
    let url: URL
}

enum WorshipSetParser {

    /// Finds where a worship team publishes or sells its official 악보.
    ///
    /// Worship teams sell chord charts as ministry income — 어노인팅 links
    /// "온라인샵 (음반 악보 MR 판매) ㅣ anointingmusic.com", MARKERS has
    /// markersworship.com. That chart is authoritative; a chord estimate is a
    /// guess at something that already exists definitively, so the app points
    /// at the source rather than competing with it.
    static func sheetMusicLinks(_ description: String) -> [SheetMusicLink] {
        guard !description.isEmpty else { return [] }
        // Remembered by the description: each song's 악보 button asks on
        // every redraw of 예배 준비, scrolling included.
        let key = description as NSString
        if let known = linkCache.object(forKey: key) { return known.links }
        let links = findingSheetMusicLinks(description)
        linkCache.setObject(LinkBox(links), forKey: key)
        return links
    }

    private final class LinkBox {
        let links: [SheetMusicLink]
        init(_ links: [SheetMusicLink]) { self.links = links }
    }
    private nonisolated(unsafe) static let linkCache: NSCache<NSString, LinkBox> = {
        let cache = NSCache<NSString, LinkBox>()
        cache.countLimit = 300
        return cache
    }()

    private static func findingSheetMusicLinks(_ description: String) -> [SheetMusicLink] {

        // Domains known to publish worship sheet music.
        let knownHosts = ["anointingmusic.com", "markersworship.com",
                          "wecca.co.kr", "onward.co.kr", "praise.co.kr"]
        let keywords = ["악보", "코드", "chord", "Chord", "sheet", "Sheet", "MR"]

        var found: [SheetMusicLink] = []
        var seen = Set<String>()

        for rawLine in description.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            // Giving is not a 악보: 「PayPal | info@markersworship.com」 came
            // out as the team's chart, because the bare-domain match below
            // took the domain out of the e-mail address.
            let lower = line.lowercased()
            // Most of a description is lyrics and timestamps: a line with no
            // address in it is passed over before any pattern is run. Run
            // on every one, compiled each time, this was the bulk of drawing
            // a service's 순서 — and so of the hitch as 예배 준비 began to
            // scroll.
            guard lower.contains("http") || [".com", ".kr", ".net", ".org"].contains(where: lower.contains)
            else { continue }
            guard !["paypal", "후원", "donat", "계좌", "venmo", "zelle"].contains(where: lower.contains) else { continue }
            guard let urlRange = match(urlPattern, in: line) ?? match(barePattern, in: line)
            else { continue }

            var raw = String(line[urlRange])
            if !raw.hasPrefix("http") { raw = "https://" + raw }
            guard let url = URL(string: raw), let host = url.host else { continue }
            guard !seen.contains(host) else { continue }

            let mentionsSheet = keywords.contains { line.contains($0) }
            let isKnown = knownHosts.contains { host.contains($0) }
            guard mentionsSheet || isKnown else { continue }

            // Label from the surrounding text, falling back to the host.
            var label = line.replacingOccurrences(of: raw, with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " 👉ㅣ|•·-–—\t"))
            if label.isEmpty || label.count > 40 { label = host }

            seen.insert(host)
            found.append(SheetMusicLink(label: label, url: url))
        }
        return found
    }

    private static let urlPattern = try! NSRegularExpression(pattern: #"https?://[^\s]+"#)
    private static let barePattern = try! NSRegularExpression(
        pattern: #"(?<![@\w.-])[a-z0-9.-]+\.(com|kr|net|org)(/[^\s]*)?"#)

    private static func match(_ pattern: NSRegularExpression, in line: String) -> Range<String.Index>? {
        pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
            .flatMap { Range($0.range, in: line) }
    }

    /// A timestamp at the start of a line, then the song title.
    private static let linePattern = #"^\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*[-–—.)]?\s*(.+?)\s*$"#

    /// A bare musical key: A–G, optional accidental, optional minor/major/7.
    private static let keyPattern = #"^[A-G][b♭#♯]?(m|min|maj|M)?7?$"#

    /// Parses a description into a set list. Returns an empty array when the
    /// description has no timestamped lines, which is the common case.
    static func parse(_ description: String) -> [WorshipSetItem] {
        guard !description.isEmpty else { return [] }

        var items: [WorshipSetItem] = []
        for rawLine in description.components(separatedBy: .newlines) {
            guard let match = rawLine.range(of: linePattern, options: .regularExpression) else { continue }
            let line = String(rawLine[match])

            guard let stampRange = line.range(of: #"\d{1,2}:\d{2}(?::\d{2})?"#, options: .regularExpression) else { continue }
            let stamp = String(line[stampRange])
            guard let seconds = seconds(from: stamp) else { continue }

            // What stands between the time and the title, from the front
            // only: a closing 「)」 at the end is the title's.
            var rest = String(line[stampRange.upperBound...])
                .replacingOccurrences(of: #"^[\s\-–—.)/|]+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty else { continue }

            // Pull a trailing "| E" style key off the end — or "| Key: D",
            // or "| Key: E-F" for a song that steps up, which starts in E.
            var key: String?
            if let bar = rest.lastIndex(of: "|") {
                var tail = rest[rest.index(after: bar)...].trimmingCharacters(in: .whitespaces)
                tail = tail.replacingOccurrences(of: #"^(?i:key)\s*[:：]?\s*"#, with: "", options: .regularExpression)
                if let step = tail.range(of: #"\s*[-–—~→>]\s*[A-G].*$"#, options: .regularExpression) {
                    tail.removeSubrange(step)
                }
                if tail.range(of: keyPattern, options: .regularExpression) != nil {
                    key = tail
                    rest = String(rest[..<bar]).trimmingCharacters(in: .whitespaces)
                }
            }

            // Drop list numbering: "1. 나는 예배자입니다" → "나는 예배자입니다",
            // and a track's "07 영원히 신실하신 왕" ("00:00 / 07 …").
            rest = rest.replacingOccurrences(
                of: #"^\d{1,2}(?:[.)]\s*|\s+(?=\D))"#, with: "", options: .regularExpression
            )
            guard !rest.isEmpty else { continue }

            items.append(WorshipSetItem(start: seconds, title: rest, key: key))
        }

        // A single 00:00 line is a chapter marker, not a set list.
        return items.count >= 2 ? items : []
    }

    // MARK: - One line as a song of its own

    /// How far a mark may stand from a line's own time and still be that
    /// line: a link shared a moment before the song, a line's 04:57 for a
    /// link's 298.
    static let slack = 5

    /// Where a line's song stops: where the next line begins. Nil for the
    /// last, which runs to the end of the video.
    static func end(of item: WorshipSetItem, in items: [WorshipSetItem]) -> Int? {
        items.map { Int($0.start) }.filter { $0 > Int(item.start) }.min()
    }

    /// The line a marked part of the video is: the one its start falls
    /// in. None when nothing is marked — the video is then the whole set
    /// — when the mark is before the first line, or when it runs on past
    /// the line into the next song.
    static func item(from start: Int?, to end: Int?, in items: [WorshipSetItem]) -> WorshipSetItem? {
        guard start != nil || end != nil else { return nil }
        let from = start ?? 0
        guard let item = items.filter({ Int($0.start) <= from + slack })
            .max(by: { $0.start < $1.start }) else { return nil }
        if let end, let next = self.end(of: item, in: items), end > next + slack { return nil }
        return item
    }

    private static func seconds(from stamp: String) -> TimeInterval? {
        let parts = stamp.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2: return TimeInterval(parts[0] * 60 + parts[1])
        case 3: return TimeInterval(parts[0] * 3600 + parts[1] * 60 + parts[2])
        default: return nil
        }
    }
}
