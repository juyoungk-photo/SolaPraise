//
//  SongLibrary.swift
//  SolaPraise
//
//  찬양 곡 목록: the songs a team knows or might sing, each with its 원키 —
//  kept in a Google Sheet of its own, one row per song, and looked
//  through by key while a 콘티 is being put together.
//
//  WHY: choosing the next song, the question is often "what else is in
//  G?", and nothing answered it. The 순서 only knows what was sung, in the
//  key it was sung in; a song the team has never sung is nowhere. This is
//  a list apart from the 예배 준비 sheet — songs, not Sundays — and the key
//  on it is the song's own. What the team played it in is the song's
//  history (곡 메모), not its key.
//
//  A sheet rather than something inside the app, so it can be filled in
//  from a laptop: a title heard about by email goes straight into a row.
//  Columns are found by their header, as on the team's tabs, so a column
//  added or moved by hand does not break the reading.
//
//  Foundation only: Tools/check-song-library.swift runs it.
//

import Foundation

enum SongLibrary {

    /// The spreadsheet's name when the app makes one.
    static let title = "SolaPraise 찬양 곡 목록"
    /// The tab the app makes and reads first. No space: a tab name with
    /// one has to be quoted in every range.
    static let tab = "곡목록"
    static let header = ["곡", "원키", "빠르기", "태그", "아티스트", "영상", "메모", "넣은 사람", "넣은 때"]

    /// Each column's names, lowercased, the first being the one written.
    enum Column {
        static let song = ["곡", "제목", "곡명", "찬양", "title", "song"]
        static let key = ["원키", "키", "key", "original key"]
        static let tempo = ["빠르기", "템포", "tempo", "speed"]
        static let tags = ["태그", "tags", "tag", "분류"]
        static let artist = ["아티스트", "가수", "팀", "artist", "by"]
        static let video = ["영상", "링크", "youtube", "video", "url", "link"]
        static let memo = ["메모", "memo", "note", "notes", "비고"]
        static let addedBy = ["넣은 사람", "added by"]
        static let addedAt = ["넣은 때", "added", "added at"]
    }

    struct Layout: Equatable {
        let song: Int
        let key: Int?, tempo: Int?, tags: Int?, artist: Int?, video: Int?, memo: Int?

        init?(header: [String]) {
            guard let song = TeamSheet.column(header, Column.song) else { return nil }
            self.song = song
            key = TeamSheet.column(header, Column.key)
            tempo = TeamSheet.column(header, Column.tempo)
            tags = TeamSheet.column(header, Column.tags)
            artist = TeamSheet.column(header, Column.artist)
            video = TeamSheet.column(header, Column.video)
            memo = TeamSheet.column(header, Column.memo)
        }
    }

    struct Song: Identifiable, Equatable {
        /// 1-based sheet row: where an edit writes.
        let row: Int
        var title: String
        /// As written on the sheet; `songKey` is what it is grouped by.
        var key: String
        var tempo: String
        var tags: [String]
        var artist: String
        var video: String
        var memo: String

        var id: Int { row }
        var songKey: SongKey? { SongKey(key) }
        var pace: Tempo? { Tempo(tempo) }
        var videoId: String? { TeamSheet.videoKey(video) ?? (video.count == 11 && !video.contains(" ") ? video : nil) }
    }

    /// Every row with a title. Rows read with the header first, as
    /// `SheetsClient.read` gives them.
    static func parse(_ rows: [[String]]) -> [Song] {
        guard let top = rows.first, let layout = Layout(header: top) else { return [] }
        return rows.enumerated().compactMap { offset, row in
            guard offset > 0 else { return nil }
            func cell(_ i: Int?) -> String {
                guard let i, row.indices.contains(i) else { return "" }
                return row[i].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let title = cell(layout.song)
            guard !title.isEmpty else { return nil }
            return Song(row: offset + 1, title: title, key: cell(layout.key), tempo: cell(layout.tempo),
                        tags: tags(cell(layout.tags)), artist: cell(layout.artist),
                        video: cell(layout.video), memo: cell(layout.memo))
        }
    }

    /// 「#감사, 성탄 #입례」 → 감사, 성탄, 입례.
    static func tags(_ cell: String) -> [String] {
        cell.components(separatedBy: CharacterSet(charactersIn: ",#·\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - By key

    struct Group: Equatable {
        /// nil: 원키 모름.
        let key: SongKey?
        var songs: [Song]
    }

    /// Major keys from C, then minor, then the songs with no key read —
    /// each group's songs by title.
    static func group(_ songs: [Song]) -> [Group] {
        let byKey = Dictionary(grouping: songs, by: \.songKey)
        let keys = byKey.keys.compactMap { $0 }.sorted()
        var groups = keys.map { Group(key: $0, songs: sortedByTitle(byKey[$0] ?? [])) }
        if let unknown = byKey[nil], !unknown.isEmpty { groups.append(Group(key: nil, songs: sortedByTitle(unknown))) }
        return groups
    }

    private static func sortedByTitle(_ songs: [Song]) -> [Song] {
        songs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: - Adding

    /// A song to add, from a pasted list or a playlist.
    struct Incoming: Equatable, Identifiable {
        var title: String
        var key: String = ""
        var artist: String = ""
        var video: String = ""
        var memo: String = ""
        var id: String { title }
    }

    struct Fill: Equatable {
        let row: Int
        let title: String
        /// Column names and the value for each empty cell to fill.
        let values: [Value]
        struct Value: Equatable { let column: [String]; let text: String }
    }

    struct Plan: Equatable {
        var adds: [Incoming] = []
        var fills: [Fill] = []
        /// Already there, with nothing to add.
        var same: [String] = []
        var isEmpty: Bool { adds.isEmpty && fills.isEmpty }
    }

    /// What adding `incoming` would do. A song already on the list is not
    /// added again; its empty cells are filled and nothing written by a
    /// person is overwritten. The same song twice in `incoming` is one.
    static func merge(existing: [Song], incoming: [Incoming]) -> Plan {
        var plan = Plan()
        var seen: [Incoming] = []
        for song in incoming {
            let title = song.title.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, !seen.contains(where: { PlanSongTitle.sameSong($0.title, title) }) else { continue }
            seen.append(song)
            guard let there = existing.first(where: { PlanSongTitle.sameSong($0.title, title) }) else {
                plan.adds.append(song)
                continue
            }
            var values: [Fill.Value] = []
            func fill(_ current: String, _ new: String, _ column: [String]) {
                let new = new.trimmingCharacters(in: .whitespaces)
                if current.isEmpty, !new.isEmpty { values.append(.init(column: column, text: new)) }
            }
            fill(there.key, song.key, Column.key)
            fill(there.artist, song.artist, Column.artist)
            fill(there.video, song.video, Column.video)
            fill(there.memo, song.memo, Column.memo)
            if values.isEmpty { plan.same.append(there.title) }
            else { plan.fills.append(Fill(row: there.row, title: there.title, values: values)) }
        }
        return plan
    }

    /// A new row, laid out by the tab's own header.
    static func row(_ song: Incoming, by: String, at: String, header: [String]) -> [String] {
        TeamSheet.place([
            (Column.song, song.title), (Column.key, song.key), (Column.artist, song.artist),
            (Column.video, song.video), (Column.memo, song.memo),
            (Column.addedBy, by), (Column.addedAt, at)
        ], header: header)
    }

    /// An edited song's row, every column the header has written: what was
    /// read plus what was changed, so a cell nobody touched keeps its value.
    static func row(_ song: Song, over cells: [String], header: [String]) -> [String] {
        var out = cells + [String](repeating: "", count: max(0, header.count - cells.count))
        func set(_ names: [String], _ value: String) {
            if let i = TeamSheet.column(header, names), out.indices.contains(i) { out[i] = value }
        }
        set(Column.song, song.title)
        set(Column.key, song.key)
        set(Column.tempo, song.tempo)
        set(Column.tags, song.tags.joined(separator: ", "))
        set(Column.artist, song.artist)
        set(Column.memo, song.memo)
        return out
    }

    // MARK: - Settling many at once

    /// What 「N곡 저장」 writes when 빠르기 and 태그 were set for many songs
    /// in one sitting: those two cells only, and only on a row that still
    /// holds its song in the rows read just before — a tab sorted in a
    /// browser since moves every row, and a moved row is named, not written.
    struct Settle: Equatable {
        struct Cell: Equatable { let column: Int; let row: Int; let text: String }
        var cells: [Cell] = []
        var written: [String] = []
        var skipped: [String] = []
        /// A column the tab does not have, so nothing could go in it.
        var missing: [String] = []
    }

    static func settle(_ changes: [(edited: Song, original: Song)], rows: [[String]]) -> Settle {
        var out = Settle()
        guard let header = rows.first else {
            out.skipped = changes.map(\.original.title)
            return out
        }
        let tempoColumn = TeamSheet.column(header, Column.tempo)
        let tagsColumn = TeamSheet.column(header, Column.tags)
        for (edited, original) in changes {
            let at = original.row - 1
            guard at > 0, rows.indices.contains(at), TeamSheet.row(rows[at], holds: [original.title]) else {
                out.skipped.append(original.title)
                continue
            }
            var wrote = false
            if edited.tempo != original.tempo {
                if let column = tempoColumn {
                    out.cells.append(.init(column: column, row: original.row, text: edited.tempo))
                    wrote = true
                } else if !out.missing.contains("빠르기") { out.missing.append("빠르기") }
            }
            if edited.tags != original.tags {
                if let column = tagsColumn {
                    out.cells.append(.init(column: column, row: original.row, text: edited.tags.joined(separator: ", ")))
                    wrote = true
                } else if !out.missing.contains("태그") { out.missing.append("태그") }
            }
            if wrote { out.written.append(original.title) }
        }
        return out
    }

    // MARK: - Problems

    /// What a person should look at: the same song on two rows, a 원키 that
    /// reads as no key. Said, not fixed — which row to keep is theirs.
    static func problems(_ songs: [Song]) -> [String] {
        var out: [String] = []
        var reported: Set<Int> = []
        for (i, song) in songs.enumerated() where !reported.contains(song.row) {
            let twins = songs[(i + 1)...].filter { PlanSongTitle.sameSong($0.title, song.title) }
            guard !twins.isEmpty else { continue }
            twins.forEach { reported.insert($0.row) }
            out.append("「\(song.title)」이 두 줄 이상: \(([song] + twins).map { "\($0.row)행" }.joined(separator: ", "))")
        }
        for song in songs where !song.key.isEmpty && song.songKey == nil {
            out.append("「\(song.title)」 원키 「\(song.key)」를 읽지 못함 (\(song.row)행)")
        }
        return out
    }
}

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
