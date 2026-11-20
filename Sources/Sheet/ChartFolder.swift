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
    /// Which read is current: a read that finishes after a disconnect, or
    /// after a newer read began, is dropped.
    private var generation = 0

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
        load()
    }

    func disconnect() {
        generation += 1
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
    /// is opened.
    func load() {
        generation += 1
        let mine = generation
        guard let url = folder() else { folderName = nil; charts = [:]; return }
        folderName = url.lastPathComponent
        Task {
            let result = await Task.detached(priority: .utility) { Self.readIndex(in: url) }.value
            guard mine == generation, folderName != nil else { return }
            switch result {
            case .success(let songs):
                charts = songs
                problem = nil
            case .failure(let message):
                charts = [:]
                problem = message
            }
        }
    }

    private enum ReadResult: Sendable {
        case success([String: [Entry]])
        case failure(String)
    }

    nonisolated private static func readIndex(in folder: URL) -> ReadResult {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        guard let data = coordinatedRead(folder.appendingPathComponent("archive-index.json")) else {
            return .failure("폴더에 archive-index.json이 없습니다. 「찬양 악보」 폴더를 골랐는지 확인하세요.")
        }
        guard let index = try? JSONDecoder().decode(Index.self, from: data) else {
            return .failure("archive-index.json을 읽지 못했습니다.")
        }
        return .success(index.songs)
    }

    /// A file in iCloud Drive may not be on the device yet: a coordinated
    /// read downloads it first.
    nonisolated private static func coordinatedRead(_ url: URL) -> Data? {
        var data: Data?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { readable in
            data = try? Data(contentsOf: readable)
        }
        return data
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
        let data: Data? = await Task.detached(priority: .userInitiated) {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            return Self.coordinatedRead(url)
        }.value
        guard let data else {
            throw BringError(message: "「\(url.deletingPathExtension().lastPathComponent)」 파일을 읽지 못했습니다. 폴더에서 옮겨졌거나, 아직 이 기기로 내려받지 못했을 수 있습니다.")
        }
        let title = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        guard let item = LocalScores.shared.add(pdf: data, title: title) else {
            throw BringError(message: "「\(title)」을 작업실에 넣지 못했습니다.")
        }
        return item
    }
}
