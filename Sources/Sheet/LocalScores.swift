//
//  LocalScores.swift
//  SolaPraise
//
//  작업실's 악보: charts brought in from Files or Photos and kept on this
//  device — for anyone, signed in or not, on a team or not.
//
//  WHY: reading a chart's chords, transposing it and printing it in the new
//  key lived only in 예배 준비, behind a team sheet and a sign-in. Someone
//  who installs the app to play from a chart had none of it. Here the same
//  stand (ScoreStandView) opens a file this device holds; nothing is
//  uploaded, nothing asks for an account.
//
//  Files live in Documents/Scores with a small index (index.json) holding
//  each chart's title and the order — the order is the set the stand plays
//  through, and what 「전체」 exports as one PDF.
//

import Foundation
import UIKit
import PDFKit

@MainActor
final class LocalScores: ObservableObject {

    struct Item: Codable, Identifiable, Hashable {
        let id: UUID
        /// The file name in the Scores folder.
        let file: String
        var title: String
        let addedAt: Date
        /// Where the chart came from, when its PDF says (ChartAnnotations):
        /// the same chart brought in again replaces this one.
        var stamp: ChartAnnotations.Stamp? = nil
    }

    @Published private(set) var items: [Item] = []

    static let shared = LocalScores()

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    init(folder: URL? = nil) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.folder = folder ?? documents.appendingPathComponent("Scores", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        load()
    }

    func url(for item: Item) -> URL { folder.appendingPathComponent(item.file) }

    /// The stand's view of a chart. The id is stable across launches, so
    /// the chords read, the corrections made and the key chosen stay with
    /// the chart (ScoreEditStore, ScoreKeyStore key on it).
    func standItem(for item: Item) -> ScoreStandItem {
        let attachment = Attachment(date: item.addedAt, song: item.title,
                                    name: item.title + "." + (item.file as NSString).pathExtension,
                                    fileId: "local-\(item.id.uuidString)", url: url(for: item), addedBy: "")
        return ScoreStandItem(attachment: attachment, song: item.title, teamKey: nil)
    }

    // MARK: - Bringing charts in

    /// A file picked in Files: a PDF as it is, a photo as a JPEG.
    @discardableResult
    func add(fileAt source: URL) -> Item? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: source) else { return nil }
        // A Mac writes file names decomposed (ㅇ+ㅝ+ㄴ); kept composed, as typed.
        let title = source.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        if source.pathExtension.lowercased() == "pdf" { return add(pdf: data, title: title) }
        guard let jpeg = Self.chartJPEG(data) else { return nil }
        return add(data: jpeg, extension: "jpg", title: title)
    }

    /// A PDF, with what it carries of this app's (ChartAnnotations): its
    /// chords — an answer key, or a chart exported from another device —
    /// start the stand off instead of a reading, and a chart brought in
    /// again replaces its first copy, unless that one was corrected here.
    @discardableResult
    func add(pdf data: Data, title: String) -> Item? {
        guard let document = PDFDocument(data: data) else { return add(data: data, extension: "pdf", title: title) }
        let stamp = ChartAnnotations.stamp(of: document)
        let pages = ChartAnnotations.chords(in: document)
        // Kept as printed: the stand draws its own chords over the page.
        var stored = data
        if pages != nil {
            for index in 0..<document.pageCount { document.page(at: index).map(ChartAnnotations.clear) }
            stored = document.dataRepresentation() ?? data
        }
        var item: Item
        if let stamp, let index = items.firstIndex(where: { $0.stamp?.id == stamp.id }),
           (items[index].file as NSString).pathExtension.lowercased() == "pdf" {
            item = items[index]
            let key = standItem(for: item).id
            // Corrected here by hand or in the room — chords or words: those
            // corrections stay, and so does the file they are on. Writing a
            // correction clears `imported`.
            if let kept = ScoreEditStore.load(key), kept.imported != true, kept.edited || kept.correctedAt != nil {
                return item
            }
            guard (try? stored.write(to: url(for: item), options: .atomic)) != nil else { return nil }
            ScoreFileCache.remove(key)
            ScoreEditStore.remove(key)
            items[index].stamp = stamp
            save()
        } else {
            guard let added = add(data: stored, extension: "pdf", title: title) else { return nil }
            item = added
            if let stamp, let index = items.firstIndex(where: { $0.id == added.id }) {
                items[index].stamp = stamp
                item = items[index]
                save()
            }
        }
        if let pages { seed(pages, for: item) }
        return item
    }

    /// The chords a PDF brought, kept as this chart's reading: an answer
    /// key outlives a new recogniser (ScoreEditStore.Saved.imported);
    /// chords corrected by hand on another device come as corrections.
    private func seed(_ pages: [[ChartAnnotations.Chord]], for item: Item) {
        let chords = pages.map { page in
            page.map { ScoreChord(original: $0.text, box: $0.box, corrected: $0.corrected ? true : nil) }
        }
        let corrected = pages.joined().contains { $0.corrected }
        ScoreEditStore.write(.init(pages: chords, edited: corrected, version: ScoreRecognition.version,
                                   marksCorrections: true, correctedAt: corrected ? Date() : nil, imported: true),
                             for: standItem(for: item).id)
    }

    /// A photo: stored as a JPEG, whatever the camera wrote.
    @discardableResult
    func add(photo data: Data, title: String) -> Item? {
        guard let jpeg = Self.chartJPEG(data) else { return nil }
        return add(data: jpeg, extension: "jpg", title: title)
    }

    @discardableResult
    func add(data: Data, extension ext: String, title: String) -> Item? {
        let id = UUID()
        let file = "\(id.uuidString).\(ext)"
        do { try data.write(to: folder.appendingPathComponent(file), options: .atomic) }
        catch { return nil }
        let item = Item(id: id, file: file, title: title, addedAt: Date())
        items.append(item)
        save()
        return item
    }

    // MARK: - Charts of a catalog song

    /// The charts here a catalog song has: by the song ids in a chart's
    /// stamp (an archive chart, whatever it is called now — an id that
    /// merged into this song counts), else by the catalog's own title rule
    /// on the file's name, less what is in its parentheses — key, version,
    /// songbook number (「가나다 (가나워십 · C 원키)」).
    func charts(of song: SongCatalog.Song, in catalog: SongCatalog) -> [Item] {
        if catalogIndex == nil {
            var index: [String: [UUID]] = [:]
            for item in items {
                let stamped = (item.stamp?.songs ?? []).compactMap { catalog.song($0)?.id }
                if !stamped.isEmpty {
                    for id in Set(stamped) { index[id, default: []].append(item.id) }
                } else if let found = catalog.match(item.title) {
                    index[found.song.id, default: []].append(item.id)
                }
            }
            catalogIndex = index
        }
        let ids = catalogIndex?[song.id] ?? []
        return items.filter { ids.contains($0.id) }
    }

    /// Whether a chart (by its stamp id) is already here.
    func has(chart stampID: String) -> Bool {
        items.contains { $0.stamp?.id == stampID }
    }

    /// Rebuilt when the list changes.
    private var catalogIndex: [String: [UUID]]?

    /// What a chart's title says beside the song: 「가나워십 · C 원키」.
    static func versionLabel(_ title: String) -> String? {
        guard let open = title.lastIndex(of: "("), title.hasSuffix(")") else { return nil }
        let inside = title[title.index(after: open)..<title.index(before: title.endIndex)]
            .trimmingCharacters(in: .whitespaces)
        return inside.isEmpty ? nil : inside
    }

    // MARK: - Changing the list

    func rename(_ item: Item, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].title = trimmed
        save()
    }

    func delete(at offsets: IndexSet) {
        for index in offsets where items.indices.contains(index) {
            try? FileManager.default.removeItem(at: url(for: items[index]))
        }
        items.remove(atOffsets: offsets)
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
        save()
    }

    // MARK: - Index

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let stored = try? JSONDecoder().decode([Item].self, from: data) else { items = []; return }
        // A file removed behind the app's back is not offered.
        items = stored.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
        catalogIndex = nil
    }

    private func save() {
        catalogIndex = nil
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /// A chart, not a print: at most 3000 px on the long side, as JPEG —
    /// the same as a chart attached in 예배 준비. Touches nothing of the
    /// store's, so it runs off the main thread — a photo takes a second.
    nonisolated static func chartJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let long = max(image.size.width * image.scale, image.size.height * image.scale)
        let factor = min(1, 3000 / max(long, 1))
        let size = CGSize(width: image.size.width * image.scale * factor,
                          height: image.size.height * image.scale * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.88)
    }
}
