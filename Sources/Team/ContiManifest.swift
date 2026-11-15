//
//  ContiManifest.swift
//  SolaPraise
//
//  A 콘티 put up for the team: 「콘티 v2 올리기」.
//
//  WHY: while a 콘티 is being prepared everything is written to the sheet as
//  it happens — songs added and taken off, a chart tried and another chosen
//  — and that is the leader's working copy, which their iPad and iPhone and
//  anyone on the sheet can see. What the team plays from is a moment of it,
//  put up on purpose. This is that moment: the songs in order, the chart of
//  each, the key it is played in, and the leader's reading of its chords
//  with their corrections — so a member's stand shows what the leader's did
//  without reading the page again, and without a PDF.
//
//  A PDF is still made when it is wanted (printing, someone without the
//  app, drawings) and is always a picture of one of these.
//
//  Kept as rows of the sheet's hidden 교정 tab: written once when put up,
//  read with the sheet — never polled.
//
//  Pure, so Tools/check-conti-manifest.swift runs it.
//

import Foundation

struct ContiManifest: Codable, Equatable {

    struct Song: Codable, Equatable {
        var title: String
        var videoId: String?
        /// The key it is played in, as the leader's stand showed it.
        var key: String?
        /// The chart chosen for it: a Drive file, and the pages of it when
        /// the file is a 콘티 with several songs.
        var fileId: String?
        var pages: [Int]?
        /// The leader's reading of the chart's chords and lyric fixes, as
        /// the app encodes them (ContiManifestChart). Opaque here.
        var chart: String?
        /// When the leader last corrected that chart by hand; the later of
        /// this and a member's own correction is the one shown.
        var correctedAt: Date?
        /// Played from the print: the leader's stand was on 원본 — the page
        /// as printed, its own key, no chord drawn over it.
        var original: Bool?
    }

    var format = 1
    var version: Int
    /// The service, as ContiChoice.scope names it: 「2026-11-01|주일2부」.
    var scope: String
    var by: String
    var at: Date
    var songs: [Song]

    /// This 콘티 and no other: its number and when it was put up — one
    /// taken down and made again under the same number is another.
    var identity: String { "v\(version)@\(Int(at.timeIntervalSince1970))" }

    // MARK: - Seen on this device

    /// Not yet seen on this device: a member is told it arrived. By
    /// identity, not number — a v1 made again is news too; a device that
    /// kept only a number (before identities) compares numbers.
    static func isUnseen(_ latest: ContiManifest, defaults: UserDefaults = .standard) -> Bool {
        if let seen = defaults.string(forKey: "conti.seenId." + latest.scope) { return seen != latest.identity }
        return defaults.integer(forKey: "conti.seen." + latest.scope) < latest.version
    }

    static func markSeen(_ manifest: ContiManifest, defaults: UserDefaults = .standard) {
        defaults.set(manifest.identity, forKey: "conti.seenId." + manifest.scope)
        if defaults.integer(forKey: "conti.seen." + manifest.scope) < manifest.version {
            defaults.set(manifest.version, forKey: "conti.seen." + manifest.scope)
        }
    }

    // MARK: - Rows of the 교정 tab

    /// The 파일 cell of a manifest's rows: 「conti:2026-11-01|주일2부#v2」.
    static func fileKey(scope: String, version: Int) -> String { "conti:\(scope)#v\(version)" }

    static func parseFileKey(_ text: String) -> (scope: String, version: Int)? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("conti:"), let mark = text.range(of: "#v", options: .backwards),
              let version = Int(text[mark.upperBound...]), version > 0 else { return nil }
        let scope = String(text[text.index(text.startIndex, offsetBy: 6)..<mark.lowerBound])
        return scope.isEmpty ? nil : (scope, version)
    }

    /// The 부분 cell: 「conti-manifest」, or 「conti-manifest 2/3」 when it
    /// takes more than one cell.
    static let part = "conti-manifest"
    /// A file the app made — a PDF of one of these — so no device takes
    /// it for charts before it has read the mark inside it.
    static let builtPart = "built"

    static func partName(_ index: Int, of total: Int) -> String {
        total == 1 ? part : "\(part) \(index)/\(total)"
    }

    static func parsePart(_ text: String) -> (index: Int, total: Int)? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text == part { return (1, 1) }
        guard text.hasPrefix(part + " ") else { return nil }
        let numbers = text.dropFirst(part.count + 1).split(separator: "/").compactMap { Int($0) }
        guard numbers.count == 2, numbers[0] >= 1, numbers[0] <= numbers[1] else { return nil }
        return (numbers[0], numbers[1])
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func encoded() -> String? {
        (try? Self.encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func decode(_ text: String) -> ContiManifest? {
        try? decoder.decode(ContiManifest.self, from: Data(text.utf8))
    }

    /// The text cut into cells of at most `limit` characters — never inside
    /// a character, so the cells join back to the same text.
    static func chunks(_ text: String, limit: Int) -> [String] {
        guard limit > 0, !text.isEmpty else { return [text] }
        var out: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            let piece = rest.prefix(limit)
            out.append(String(piece))
            rest = rest.dropFirst(piece.count)
        }
        return out
    }

    /// The cells of one manifest put back together, or nil when one is
    /// missing — a write that stopped halfway, or a row cleared by hand.
    static func join(_ cells: [(index: Int, total: Int, text: String)]) -> String? {
        guard let total = cells.first?.total, total >= 1,
              cells.allSatisfy({ $0.total == total }) else { return nil }
        var byIndex: [Int: String] = [:]
        for cell in cells { byIndex[cell.index] = cell.text }
        guard byIndex.count == total, (1...total).allSatisfy({ byIndex[$0] != nil }) else { return nil }
        return (1...total).map { byIndex[$0]! }.joined()
    }

    // MARK: - The rows of the tab, as read

    /// What the 교정 tab says about 콘티s: each manifest's rows, and the
    /// files the app made.
    struct Records: Codable, Equatable {
        struct Cell: Codable, Equatable {
            let row: Int
            let index: Int
            let total: Int
            /// The 고친 때 cell: one write's mark, the same on all its cells.
            var stamp: String = ""
        }
        /// By file key: the rows that hold it — the first write's, when two
        /// devices put up the same version at once.
        var manifests: [String: [Cell]] = [:]
        /// File keys written by more than one device: the first write is
        /// the one kept; a later one has to go up as the next version.
        var clashes: Set<String> = []
        /// Built files: Drive id → the version it is a picture of (0 when
        /// unknown).
        var built: [String: Int] = [:]

        /// Versions put up for a service, highest first.
        func versions(scope: String) -> [Int] {
            manifests.keys.compactMap { key in
                parseFileKey(key).flatMap { $0.scope == scope ? $0.version : nil }
            }.sorted(by: >)
        }

        /// A manifest whose cells are not all there.
        func isComplete(_ key: String) -> Bool {
            guard let cells = manifests[key], let total = cells.first?.total else { return false }
            return Set(cells.map(\.index)) == Set(1...total) && cells.allSatisfy { $0.total == total }
        }
    }

    /// From the tab's 파일, 부분, 버전 and 고친 때 columns, top to bottom
    /// (row 1 the header).
    static func records(files: [String], parts: [String], revisions: [String], stamps: [String] = []) -> Records {
        func cell(_ column: [String], _ offset: Int) -> String {
            column.indices.contains(offset) ? column[offset].trimmingCharacters(in: .whitespaces) : ""
        }
        var out = Records()
        var writes: [String: [Records.Cell]] = [:]
        var order: [String: [String]] = [:]
        for (offset, file) in files.enumerated() where offset > 0 {
            let file = file.trimmingCharacters(in: .whitespaces)
            let part = cell(parts, offset)
            guard !file.isEmpty else { continue }
            if part == builtPart {
                out.built[file] = Int(cell(revisions, offset)) ?? 0
            } else if parseFileKey(file) != nil, let place = parsePart(part) {
                let stamp = cell(stamps, offset)
                let write = file + "\u{1F}" + stamp
                if writes[write] == nil { order[file, default: []].append(stamp) }
                writes[write, default: []].append(.init(row: offset + 1, index: place.index, total: place.total, stamp: stamp))
            }
        }
        for (file, stamps) in order {
            if stamps.count > 1 { out.clashes.insert(file) }
            // The first write down the tab is the one kept.
            out.manifests[file] = writes[file + "\u{1F}" + stamps[0]]!.sorted { $0.index < $1.index }
        }
        return out
    }

    // MARK: - Versions

    /// The version a 콘티 file's name gives: 「v2」, 「ver3」, 「(v4)」; one
    /// with no number is the first.
    static func fileVersion(_ name: String) -> Int {
        let stem = (name as NSString).deletingPathExtension
        guard let range = stem.range(of: #"(?i)(?:^|[\s_\-(])v(?:er)?\.?\s*(\d{1,2})(?:\)|$|\s)"#, options: .regularExpression),
              let number = stem[range].split(whereSeparator: { !$0.isNumber }).last.flatMap({ Int($0) })
        else { return 1 }
        return number
    }

    /// The next version of a service's 콘티: one numbering for every kind —
    /// the files in the 콘티 folder (made by hand or here) and the 콘티 put
    /// up in the app — so 「v2」 never means two things.
    static func nextVersion(fileVersions: [Int], manifestVersions: [Int]) -> Int {
        ((fileVersions + manifestVersions).max() ?? 0) + 1
    }

    // MARK: - Whose chords

    /// Whether a member's stand takes the leader's reading of a chart from
    /// the 콘티 put up, over the one it has. A reading never corrected by
    /// hand here gives way — the leader's is the team's; a correction made
    /// here stands unless the leader's is later. The room's rule, by time.
    static func takesPublished(localEdited: Bool, localCorrectedAt: Date?, publishedCorrectedAt: Date?) -> Bool {
        guard localEdited, let mine = localCorrectedAt else { return true }
        return (publishedCorrectedAt ?? .distantPast) > mine
    }

    // MARK: - What changed

    enum Change: Equatable {
        case added(String)
        case removed(String)
        case key(String, from: String?, to: String?)
        case chart(String)
        /// Played from the print (원본), or no longer.
        case original(String, on: Bool)
        case order
    }

    /// The working songs, as the 콘티 now has them, for comparing.
    struct Working: Equatable {
        var title: String
        var key: String?
        var fileId: String?
        var pages: [Int]?
        /// On 원본; nil where it is not compared — like a member's key.
        var original: Bool?
        init(title: String, key: String?, fileId: String?, pages: [Int]? = nil, original: Bool? = nil) {
            self.title = title; self.key = key; self.fileId = fileId; self.pages = pages; self.original = original
        }
    }

    /// From one 콘티 to the next: songs in and out, keys, charts, order.
    /// `same` says whether two titles are one song (PlanSongTitle.sameSong
    /// in the app — a title tidied on the sheet is not a new song).
    static func changes(from old: [Working], to new: [Working],
                        same: (String, String) -> Bool = { $0 == $1 }) -> [Change] {
        var out: [Change] = []
        for song in new where !old.contains(where: { same($0.title, song.title) }) {
            out.append(.added(song.title))
        }
        for song in old where !new.contains(where: { same($0.title, song.title) }) {
            out.append(.removed(song.title))
        }
        for song in new {
            guard let before = old.first(where: { same($0.title, song.title) }) else { continue }
            if normalisedKey(before.key) != normalisedKey(song.key) {
                out.append(.key(song.title, from: before.key, to: song.key))
            }
            if before.fileId != song.fileId || before.pages != song.pages {
                out.append(.chart(song.title))
            } else if let was = before.original, let now = song.original, was != now {
                out.append(.original(song.title, on: now))
            }
        }
        // The songs both have, in each one's order.
        let kept = new.filter { song in old.contains { same($0.title, song.title) } }.map(\.title)
        let was = old.filter { song in new.contains { same($0.title, song.title) } }.map(\.title)
        if kept.count == was.count, !zip(kept, was).allSatisfy({ same($0, $1) }) { out.append(.order) }
        return out
    }

    var working: [Working] {
        songs.map { Working(title: $0.title, key: $0.key, fileId: $0.fileId, pages: $0.pages, original: $0.original == true) }
    }

    /// 「+곡 · −곡 · 곡 G→A · 곡 악보 · 순서」, for one line under the row.
    static func summary(_ changes: [Change], title: (String) -> String = { $0 }) -> String {
        changes.map { change in
            switch change {
            case .added(let song): return "+\(title(song))"
            case .removed(let song): return "−\(title(song))"
            case .key(let song, let from, let to): return "\(title(song)) \(from ?? "?")→\(to ?? "?")"
            case .chart(let song): return "\(title(song)) 악보"
            case .original(let song, let on): return "\(title(song)) " + (on ? "원본으로" : "원본 해제")
            case .order: return "순서"
            }
        }.joined(separator: " · ")
    }

    private static func normalisedKey(_ key: String?) -> String {
        (key ?? "").trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
    }
}

/// The 콘티s put up, as last read, on the device: the tab's index and each
/// one's text. A 콘티 put up is never written over, so its text is read
/// from the sheet once; the index says when it has to be read again.
struct ContiManifestKept: Codable {
    struct Text: Codable {
        let signature: String
        let text: String
    }
    var records = ContiManifest.Records()
    var texts: [String: Text] = [:]

    var manifests: [String: ContiManifest] {
        texts.compactMapValues { ContiManifest.decode($0.text) }
    }

    /// Which rows, written when: a cell rewritten reads as another.
    static func signature(_ cells: [ContiManifest.Records.Cell]) -> String {
        cells.map { "\($0.row):\($0.index)/\($0.total)@\($0.stamp)" }.joined(separator: ",")
    }

    private static var file: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ContiManifests.json")
    }

    static func load() -> ContiManifestKept {
        guard let file, let data = try? Data(contentsOf: file),
              let kept = try? JSONDecoder().decode(ContiManifestKept.self, from: data) else { return .init() }
        return kept
    }

    func save() {
        guard let file = Self.file, let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
