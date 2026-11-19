//
//  SongLibraryStore.swift
//  SolaPraise
//
//  The 찬양 곡 목록 as the app holds it: read from its sheet, kept on the
//  device for when there is no network or no sign-in, and written only
//  from a button — 「N곡 넣기」, 「저장」, 「시트 만들기」.
//
//  A failed read is said as a failure, with the last list read still
//  shown and marked as such. An empty list that is really an error is
//  the shape every silent bug in this app has taken.
//

import Foundation
import SwiftUI

/// Which 곡 목록 this device reads: one pasted here wins over the build's.
enum SongLibrarySource {
    static var current: String? {
        if let local = ReadingSettings.songLibrarySheetId, !local.isEmpty { return local }
        return AppSecrets.songLibrarySheetId
    }

    static var isFromBuild: Bool {
        (ReadingSettings.songLibrarySheetId?.isEmpty ?? true) && AppSecrets.songLibrarySheetId != nil
    }

    static var url: URL? {
        current.flatMap { URL(string: "https://docs.google.com/spreadsheets/d/\($0)/edit") }
    }
}

@MainActor
final class SongLibraryStore: ObservableObject {

    static let shared = SongLibraryStore()

    @Published private(set) var songs: [SongLibrary.Song] = []
    /// The tab's header as read: where each column is when writing.
    @Published private(set) var header: [String] = SongLibrary.header
    @Published private(set) var isLoading = false
    @Published private(set) var isWriting = false
    /// When the list shown was read — from the sheet, or from the copy kept
    /// on this device.
    @Published private(set) var readAt: Date?
    /// The list shown is the kept copy, not this load's.
    @Published private(set) var isKeptCopy = false
    /// Why the last read or write did not happen.
    @Published var failure: String?

    private var tab = SongLibrary.tab
    private var client: SheetsClient?

    var problems: [String] { SongLibrary.problems(songs) }
    var isConnected: Bool { SongLibrarySource.current != nil || isSample }

    var isSample: Bool {
        #if DEBUG
        return DebugHarness.sampleLibrary
        #else
        return false
        #endif
    }

    /// The same account rule as the team's sheet: the church account when
    /// it is connected, else the main sign-in.
    func configure(auth: GoogleAuthManager, planning: PlanningAuth) {
        let usePlanning = planning.isSignedIn
        client = SheetsClient { [auth, planning] in
            usePlanning ? try await planning.token() : try await auth.accessToken()
        }
    }

    // MARK: - Reading

    func load() async {
        #if DEBUG
        if isSample {
            if songs.isEmpty { songs = SongLibrary.parse(DebugHarness.sampleLibraryRows); readAt = Date() }
            return
        }
        #endif
        guard let sheetId = SongLibrarySource.current else {
            songs = []; readAt = nil; failure = nil
            return
        }
        if songs.isEmpty, let kept = Kept.load(), kept.sheetId == sheetId {
            show(kept.rows, at: kept.at, kept: true)
            tab = kept.tab
        }
        guard let client else { failure = "로그인하면 곡 목록을 읽습니다."; return }
        isLoading = true
        defer { isLoading = false }
        do {
            let titles = try await client.tabTitles(sheetId: sheetId)
            var chosen: (String, [[String]])?
            // The app's own tab first; a sheet made by hand may call its
            // tab anything — the first whose header has a 곡 column.
            let candidates = ([SongLibrary.tab] + titles).reduce(into: [String]()) { list, title in
                if titles.contains(title), !list.contains(title) { list.append(title) }
            }
            for title in candidates.prefix(5) {
                let rows = Self.headerFirst(try await client.read(sheetId: sheetId, range: Self.quoted(title)))
                if let top = rows.first, SongLibrary.Layout(header: top) != nil { chosen = (title, rows); break }
            }
            guard let (title, rows) = chosen else {
                failure = "곡 목록 시트에서 「곡」 열을 찾지 못했습니다. 첫 줄에 곡 · 원키 · 빠르기 … 머리글이 있어야 합니다."
                return
            }
            tab = title
            failure = nil
            show(rows, at: Date(), kept: false)
            Kept(sheetId: sheetId, tab: title, rows: rows, at: Date()).save()
        } catch {
            failure = "곡 목록을 읽지 못했습니다 — \(Self.message(error))"
            isKeptCopy = !songs.isEmpty
        }
    }

    private func show(_ rows: [[String]], at: Date, kept: Bool) {
        header = rows.first ?? SongLibrary.header
        songs = SongLibrary.parse(rows)
        readAt = at
        isKeptCopy = kept
    }

    // MARK: - Writing (buttons only)

    /// Adds what is new and fills what is empty — worked out again against
    /// the sheet as it is now, not as it was when the preview was made.
    func add(_ incoming: [SongLibrary.Incoming], by: String) async -> String? {
        #if DEBUG
        if isSample {
            let plan = SongLibrary.merge(existing: songs, incoming: incoming)
            let next = (songs.map(\.row).max() ?? 1) + 1
            songs += plan.adds.enumerated().map { offset, song in
                .init(row: next + offset, title: song.title, key: song.key, tempo: "", tags: [],
                      artist: song.artist, video: song.video, memo: song.memo)
            }
            return summary(plan)
        }
        #endif
        guard let sheetId = SongLibrarySource.current, let client else { return nil }
        isWriting = true
        defer { isWriting = false }
        do {
            let rows = Self.headerFirst(try await client.read(sheetId: sheetId, range: Self.quoted(tab)))
            let header = rows.first ?? SongLibrary.header
            let plan = SongLibrary.merge(existing: SongLibrary.parse(rows), incoming: incoming)
            let day = TeamSheet.dateFormatter.string(from: Date())
            if !plan.adds.isEmpty {
                try await client.appendRows(sheetId: sheetId, tab: Self.quoted(tab),
                                            rows: plan.adds.map { SongLibrary.row($0, by: by, at: day, header: header) })
            }
            let cells: [(range: String, rows: [[String]])] = plan.fills.flatMap { fill in
                fill.values.compactMap { value -> (range: String, rows: [[String]])? in
                    guard let column = TeamSheet.column(header, value.column) else { return nil }
                    return ("\(Self.quoted(tab))!\(TeamSheet.columnLetter(column))\(fill.row)", [[value.text]])
                }
            }
            try await client.batchWrite(sheetId: sheetId, updates: cells)
            await load()
            return summary(plan)
        } catch {
            failure = "곡 목록에 넣지 못했습니다 — \(Self.message(error))"
            return nil
        }
    }

    private func summary(_ plan: SongLibrary.Plan) -> String {
        var parts: [String] = []
        if !plan.adds.isEmpty { parts.append("\(plan.adds.count)곡 추가") }
        if !plan.fills.isEmpty { parts.append("\(plan.fills.count)곡 빈칸 채움") }
        if !plan.same.isEmpty { parts.append("\(plan.same.count)곡은 이미 있음") }
        return parts.isEmpty ? "넣을 곡이 없습니다" : parts.joined(separator: " · ")
    }

    /// One song's 원키, 빠르기, 태그, 아티스트, 메모 — written over its row
    /// only if the row still holds the song: a tab sorted in a browser
    /// since the read moves every row.
    func save(_ song: SongLibrary.Song, was original: SongLibrary.Song) async -> Bool {
        #if DEBUG
        if isSample {
            if let i = songs.firstIndex(where: { $0.row == song.row }) { songs[i] = song }
            return true
        }
        #endif
        guard let sheetId = SongLibrarySource.current, let client else { return false }
        isWriting = true
        defer { isWriting = false }
        do {
            let cells = try await client.row(sheetId: sheetId, tab: Self.quoted(tab), number: song.row)
            guard TeamSheet.row(cells, holds: [original.title]) else {
                failure = "시트가 그사이 바뀌어 저장하지 않았습니다. 새로고침한 뒤 다시 고치세요."
                return false
            }
            let row = SongLibrary.row(song, over: cells, header: header)
            let last = TeamSheet.columnLetter(max(row.count, 1) - 1)
            try await client.write(sheetId: sheetId, range: "\(Self.quoted(tab))!A\(song.row):\(last)\(song.row)", row: row)
            if let i = songs.firstIndex(where: { $0.row == song.row }) { songs[i] = song }
            return true
        } catch {
            failure = "저장하지 못했습니다 — \(Self.message(error))"
            return false
        }
    }

    /// Many songs' 빠르기 and 태그 at once, from 「주제·빠르기 정하기」: one
    /// read, one write, those two cells only. Says what was saved and what
    /// was not, or nil when nothing could be.
    func settle(_ changes: [(edited: SongLibrary.Song, original: SongLibrary.Song)]) async -> String? {
        guard !changes.isEmpty else { return nil }
        #if DEBUG
        if isSample {
            for (edited, _) in changes {
                if let i = songs.firstIndex(where: { $0.row == edited.row }) { songs[i] = edited }
            }
            return "\(changes.count)곡 저장"
        }
        #endif
        guard let sheetId = SongLibrarySource.current, let client else { return nil }
        isWriting = true
        defer { isWriting = false }
        do {
            let rows = Self.headerFirst(try await client.read(sheetId: sheetId, range: Self.quoted(tab)))
            let plan = SongLibrary.settle(changes, rows: rows)
            if !plan.cells.isEmpty {
                try await client.batchWrite(sheetId: sheetId, updates: plan.cells.map { cell in
                    ("\(Self.quoted(tab))!\(TeamSheet.columnLetter(cell.column))\(cell.row)", [[cell.text]])
                })
            }
            await load()
            var parts: [String] = []
            if !plan.written.isEmpty { parts.append("\(plan.written.count)곡 저장") }
            if !plan.skipped.isEmpty {
                parts.append("\(plan.skipped.count)곡은 시트가 그사이 바뀌어 저장 안 함")
            }
            if !plan.missing.isEmpty {
                parts.append("시트에 「\(plan.missing.joined(separator: "」「"))」 열이 없음")
            }
            if plan.written.isEmpty { failure = parts.joined(separator: " · ") }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        } catch {
            failure = "저장하지 못했습니다 — \(Self.message(error))"
            return nil
        }
    }

    /// A new 곡 목록 in the acting account's Drive, connected on this
    /// device. Sharing it with the team is done in Google Sheets.
    func createSheet() async -> Bool {
        guard let client else { failure = "로그인한 뒤에 만들 수 있습니다."; return false }
        isWriting = true
        defer { isWriting = false }
        do {
            let id = try await client.create(title: SongLibrary.title, tab: SongLibrary.tab, header: SongLibrary.header)
            ReadingSettings.songLibrarySheetId = id
            songs = []
            await load()
            return true
        } catch {
            failure = "곡 목록 시트를 만들지 못했습니다 — \(Self.message(error))"
            return false
        }
    }

    func connect(_ sheetId: String?) async {
        ReadingSettings.songLibrarySheetId = sheetId
        songs = []
        readAt = nil
        await load()
    }

    // MARK: - Helpers

    /// The rows from the header on: a title line or a blank row left above
    /// it by hand is not the header. Row numbers stay the sheet's — the
    /// rows above are kept as blanks.
    static func headerFirst(_ rows: [[String]]) -> [[String]] {
        guard let at = rows.prefix(5).firstIndex(where: { SongLibrary.Layout(header: $0) != nil }), at > 0
        else { return rows }
        var out = rows
        out[0] = rows[at]
        for i in 1...at { out[i] = [] }
        return out
    }

    /// A tab name in A1 notation, quoted so a space or a symbol in it is
    /// part of the name.
    static func quoted(_ tab: String) -> String {
        "'\(tab.replacingOccurrences(of: "'", with: "''"))'"
    }

    private static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    /// The last list read, for when there is no network or no sign-in.
    private struct Kept: Codable {
        let sheetId: String
        let tab: String
        let rows: [[String]]
        let at: Date

        private static var url: URL? {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("SongLibrary.json")
        }

        static func load() -> Kept? {
            guard let url, let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Kept.self, from: data)
        }

        func save() {
            guard let url = Self.url else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(self).write(to: url, options: .atomic)
        }
    }
}
