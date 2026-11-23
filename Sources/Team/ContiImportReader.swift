//
//  ContiImportReader.swift
//  SolaPraise
//
//  Reads a 콘티 file someone else made into songs (ContiImport): each
//  page's title candidates — the PDF's own text first, where the page has
//  any (a typed lyric sheet's title is there, often too small for the
//  largest-type rule to find), then the top of the page as Vision reads it
//  (ScoreRecognition.titleLines) — named by the team's own songs first,
//  then the song catalog.
//
//  A line names a song only exactly, once spacing and punctuation are
//  gone: a lyric line is not to be taken for a title by a letter's
//  likeness. A piece of a line (SongCatalog.match's .part) is not taken
//  either: 「Korean Translation: 가나다」 would name 가나다.
//

import Foundation
import UIKit
import PDFKit

enum ContiImportReader {
    struct Result {
        let songs: [ContiImport.Song]
        let pageCount: Int
    }

    /// Nil when the file cannot be read.
    static func read(data: Data, teamTitles: [String]) async -> Result? {
        let texts: [[String]] = PDFDocument(data: data).map { document in
            (0..<document.pageCount).map { ContiImport.textTitleLines(document.page(at: $0)?.string ?? "") }
        } ?? []
        guard let read = await ScoreTransposer.read(data: data, recognise: false) else { return nil }
        let images = read.pages.compactMap { $0.image.cgImage }
        let seen = await Task.detached(priority: .userInitiated) {
            images.map(ScoreRecognition.titleLines(in:))
        }.value
        var pages: [ContiImport.Page] = []
        for index in seen.indices {
            var lines: [String] = []
            for line in (index < texts.count ? texts[index] : []) + seen[index]
            where !lines.contains(where: { SongCatalog.key($0) == SongCatalog.key(line) }) {
                lines.append(line)
            }
            pages.append(ContiImport.Page(lines: lines))
        }
        let catalog = SongCatalog.bundled
        let songs = ContiImport.songs(pages: pages) { line in
            identify(line, teamTitles: teamTitles, catalog: catalog)
        }
        return Result(songs: songs, pageCount: pages.count)
    }

    /// The song a line names: the team's own title for it where the team
    /// has sung it, else the catalog's — in the language the page printed
    /// it (「Morning Light」 stays English; 「MORNING LIGHT」 too, as
    /// the catalog writes it).
    static func identify(_ line: String, teamTitles: [String], catalog: SongCatalog?) -> ContiImport.Known? {
        let key = SongCatalog.key(line)
        guard key.count >= 2 else { return nil }
        let match = catalog?.match(line).flatMap { $0.how == .part ? nil : $0 }
        if let team = teamTitles.first(where: { SongCatalog.key($0) == key }) {
            return .init(title: team, catalogID: match?.song.id)
        }
        guard let match else { return nil }
        let names = match.song.names
        if let team = teamTitles.first(where: { title in names.contains { SongCatalog.key($0) == SongCatalog.key(title) } }) {
            return .init(title: team, catalogID: match.song.id)
        }
        let printed = names.first { SongCatalog.key($0) == key }
        return .init(title: printed ?? match.song.title, catalogID: match.song.id)
    }
}
