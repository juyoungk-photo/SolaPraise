//
//  ChartFolder.swift
//  SolaPraise
//
//  A folder of charts this device may read — the 「찬양 악보」 archive in
//  the user's iCloud Drive, each chart a PDF with its chords inside
//  (ChartAnnotations) — so a song's page can bring its chart into 작업실
//  with one tap instead of a search through Files.
//
//  OPTIONAL, AND SILENT WHEN NOT SET UP: nothing asks for it and nothing
//  changes without it. Someone who never connects a folder sees the app
//  exactly as before — no row, no button, no note. The folder is connected
//  once, from the 「파일」 button's menu in 작업실 (press and hold), and the
//  app keeps a security-scoped bookmark to it (no sign-in: iCloud Drive is
//  the device's own Apple ID).
//
//  The folder says what it holds in `archive-index.json`: the song
//  catalog's id → its charts there (path, version, whether answered),
//  written by the Mac that keeps the archive. Ids stay across catalog
//  builds, and an older one still finds its song (SongCatalog.song).
//
//  OFFLINE: a file iCloud has not brought down yet is waited for without
//  holding a thread (CloudFileRead), asked for once however often
//  작업실 is opened or a chart tapped, and said to be not here yet
//  instead of showing nothing.
//

import Foundation

@MainActor
final class ChartFolder: ObservableObject {

    static let shared = ChartFolder()

    struct Entry: Codable, Hashable, Identifiable {
        let path: String
        /// The chart's stamp id (ChartAnnotations.Stamp.id): the same
        /// chart already in 작업실 is not offered again.
        let chart: String?
        /// 「가나워십 · C 원키」 — what the chart is beside the song.
        let version: String?
        /// Another key of a chart offered in its 원키.
        let otherKey: Bool?
        let answered: Bool?
        var id: String { path }
    }

    private struct Index: Decodable {
        let songs: [String: [Entry]]
    }

    /// The connected folder's name, or nil when none is.
    @Published private(set) var folderName: String?
    /// Charts by the catalog id the index gives them.
    @Published private(set) var charts: [String: [Entry]] = [:]
    /// Why the folder could not be read, for 작업실 to say.
    @Published private(set) var problem: String?

    private let bookmarkKey = "scoreArchive.bookmark"
    /// Which connection is current: a read that finishes after a
    /// disconnect, or after another folder was picked, is dropped.
    private var connection = 0
    /// Reads still out — the index, by connection, and charts by path —
    /// with when they were asked for. One still waiting is not asked for
    /// again: offline, every open of 작업실 would add another wait.
    private var outstanding: [String: Date] = [:]
    /// A read out longer than this may be asked for again, in case the
    /// first one never answers.
    private let askAgainAfter: TimeInterval = 60

    /// Why one chart did not come in.
    struct BringError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    init() {
        #if DEBUG
        // `-chartFolder <path in Documents>`: a folder connected without the
        // picker, for testing on a simulator whose Files picker cannot step
        // into the app's own folder.
        let args = ProcessInfo.processInfo.arguments
        if let at = args.firstIndex(of: "-chartFolder"), args.indices.contains(at + 1) {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            connect(documents.appendingPathComponent(args[at + 1], isDirectory: true))
            return
        }
        #endif
        load()
    }

    // MARK: - Connecting

    /// The folder picked in Files: kept, then read.
    func connect(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData() else {
            problem = "이 폴더를 기억하지 못했습니다."
            return
        }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        connection += 1
        load()
    }

    func disconnect() {
        connection += 1
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folderName = nil
        charts = [:]
        problem = nil
    }

    private func folder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale {
            // A bookmark is made only while the folder may be read.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        }
        return url
    }

    /// Reads the folder's index — again after a connect, or when 작업실
    /// is opened. While a read of it is still out, that one's answer will
    /// do.
    func load() {
        guard let url = folder() else { folderName = nil; charts = [:]; return }
        folderName = url.lastPathComponent
        let mine = connection
        let key = "index#\(mine)"
        guard ask(key) else { return }
        CloudFileRead.read(url.appendingPathComponent("archive-index.json"), scope: url) { [weak self] outcome in
            let result = Self.index(from: outcome)     // decoded off the main thread
            Task { @MainActor in self?.finish(result, key: key, of: mine) }
        }
        // Offline the index may be waited for a long while: say so rather
        // than show an empty folder. A read still out applies when it ends.
        Task {
            try? await Task.sleep(for: .seconds(12))
            guard outstanding[key] != nil, mine == connection, folderName != nil, charts.isEmpty else { return }
            problem = Self.notDownloadedIndex
        }
    }

    private func finish(_ result: ReadResult, key: String, of mine: Int) {
        outstanding[key] = nil
        guard mine == connection, folderName != nil else { return }
        switch result {
        case .success(let songs):
            charts = songs
            problem = nil
        case .notDownloaded:
            // The list it had stays: the folder is as it was, only not here.
            if charts.isEmpty { problem = Self.notDownloadedIndex }
        case .failure(let message):
            charts = [:]
            problem = message
        }
    }

    /// Whether to ask for `key` now: not while a read of it is still out.
    private func ask(_ key: String) -> Bool {
        if let asked = outstanding[key], Date().timeIntervalSince(asked) < askAgainAfter { return false }
        outstanding[key] = Date()
        return true
    }

    private static let notDownloadedIndex =
        "악보 목록(archive-index.json)을 아직 이 기기로 내려받지 못했습니다. 인터넷에 연결된 뒤 작업실을 다시 열면 나타납니다."

    private enum ReadResult: Sendable {
        case success([String: [Entry]])
        case notDownloaded
        case failure(String)
    }

    nonisolated private static func index(from outcome: CloudFileRead.Outcome) -> ReadResult {
        switch outcome {
        case .notDownloaded:
            return .notDownloaded
        case .missing:
            return .failure("폴더에 archive-index.json이 없습니다. 「찬양 악보」 폴더를 골랐는지 확인하세요.")
        case .data(let data):
            guard let index = try? JSONDecoder().decode(Index.self, from: data) else {
                return .failure("archive-index.json을 읽지 못했습니다.")
            }
            return .success(index.songs)
        }
    }

    // MARK: - A song's charts

    /// The charts the folder has of a song, in their 원키 or only key
    /// first; none when no folder is connected.
    func entries(for song: SongCatalog.Song, in catalog: SongCatalog) -> [Entry] {
        guard !charts.isEmpty else { return [] }
        // The index may be from another build of the catalog: an id there
        // that has since merged into this song counts as this song's.
        var found = charts[song.id] ?? []
        if found.isEmpty {
            for (id, entries) in charts where id != song.id && catalog.song(id)?.id == song.id {
                found += entries
            }
        }
        return found.sorted { ($0.otherKey == true ? 1 : 0, $0.path) < ($1.otherKey == true ? 1 : 0, $1.path) }
    }

    /// Brings one chart into 작업실 — its chords and stamp with it
    /// (LocalScores.add(pdf:)). One chart failing is that chart's, said
    /// where it was asked for; the folder's own `problem` is untouched.
    func bringIn(_ entry: Entry) async throws -> LocalScores.Item {
        guard let folder = folder() else { throw BringError(message: "악보 폴더 연결이 끊겼습니다. 작업실에서 다시 연결하세요.") }
        let url = folder.appendingPathComponent(entry.path)
        let name = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        let key = "chart#" + entry.path
        guard ask(key) else {
            throw BringError(message: "「\(name)」 파일을 아직 내려받는 중입니다. 잠시 뒤 다시 누르세요.")
        }
        // Long enough for a chart on a slow connection; past it the
        // download goes on, and the next tap finds the file here.
        let outcome = await CloudFileRead.read(url, scope: folder, waitingAtMost: 30) { [weak self] in
            Task { @MainActor in self?.outstanding[key] = nil }
        }
        switch outcome {
        case .data(let data):
            guard let item = await LocalScores.shared.add(pdf: data, title: name) else {
                throw BringError(message: "「\(name)」 악보를 작업실에 넣지 못했습니다.")
            }
            return item
        case .missing:
            throw BringError(message: "「\(name)」 파일이 폴더에 없습니다. 옮겨졌거나 지워졌을 수 있습니다.")
        case .notDownloaded, nil:
            throw BringError(message: "「\(name)」 파일을 아직 이 기기로 내려받지 못했습니다. 인터넷 연결을 확인하고 잠시 뒤 다시 누르세요.")
        }
    }
}
