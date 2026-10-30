//
//  ContiPages.swift
//  SolaPraise
//
//  A 콘티 file uploaded whole — every song's chart in one PDF, or a stack
//  of photos — split back onto the 순서: which page is which song.
//
//  Worked out once per file on this device, by reading each page's title
//  (ScoreRecognition.titleLines) and matching it to the service's songs
//  (ScorePageMatcher), and kept: a file id is a file's contents, so the
//  answer never goes stale. Nothing is written to the sheet or Drive.
//

import Foundation
import UIKit
import PDFKit

enum ContiPages {

    private static let key = "conti.pages.v2"  // v2: the 순서-order fallback; older guesses are worked out again

    /// Page index → song title, as last worked out for this file.
    static func cached(_ fileId: String) -> [Int: String]? {
        guard let all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]],
              let pages = all[fileId] else { return nil }
        return Dictionary(uniqueKeysWithValues: pages.compactMap { k, v in Int(k).map { ($0, v) } })
    }

    /// How many pages the file has, so the pages no song took can be shown.
    static func pageCount(_ fileId: String) -> Int? {
        (UserDefaults.standard.dictionary(forKey: key + ".count") as? [String: Int])?[fileId]
    }

    private static func store(_ pages: [Int: String], count: Int, for fileId: String) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]]) ?? [:]
        all[fileId] = Dictionary(uniqueKeysWithValues: pages.map { (String($0.key), $0.value) })
        UserDefaults.standard.set(all, forKey: key)
        var counts = (UserDefaults.standard.dictionary(forKey: key + ".count") as? [String: Int]) ?? [:]
        counts[fileId] = count
        UserDefaults.standard.set(counts, forKey: key + ".count")
    }

    /// A file gone: what was worked out for it goes too.
    static func forget(_ fileId: String) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]]) ?? [:]
        all[fileId] = nil
        UserDefaults.standard.set(all, forKey: key)
        var counts = (UserDefaults.standard.dictionary(forKey: key + ".count") as? [String: Int]) ?? [:]
        counts[fileId] = nil
        UserDefaults.standard.set(counts, forKey: key + ".count")
    }

    /// What the app puts in a PDF it makes, as its creator — how any
    /// device knows the file is the app's output, not a chart.
    static let creator = "SolaPraise"

    /// A 콘티 the app made, known on this device: it uploaded it, or read
    /// the mark in it.
    static func markBuilt(_ fileId: String) {
        var built = Set(UserDefaults.standard.stringArray(forKey: key + ".built") ?? [])
        guard built.insert(fileId).inserted else { return }
        UserDefaults.standard.set(Array(built), forKey: key + ".built")
    }

    /// The app's own output — never split into songs' charts (chartContis).
    /// Its 「콘티 PDF 만들기」 by name; a 콘티 made on the stand by the list
    /// the team shares on the 교정 tab (read with the sheet, so known before
    /// the file is downloaded), by this device's own list, or by the mark.
    static func isBuilt(_ attachment: Attachment) -> Bool {
        attachment.name.hasSuffix("-콘티.pdf")
            || sharedBuilt.contains(attachment.fileId)
            || (UserDefaults.standard.stringArray(forKey: key + ".built") ?? []).contains(attachment.fileId)
    }

    /// The files the 교정 tab lists as the app's own (ContiManifest.builtPart),
    /// set by TeamStore on every read of the sheet.
    nonisolated(unsafe) static var sharedBuilt: Set<String> = []

    static func isBuilt(data: Data) -> Bool {
        (PDFDocument(data: data)?.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String) == creator
    }

    /// Works the pages out for a file, reading it if needed. Nil when the
    /// file cannot be read.
    /// Pages set by hand — here, or by a teammate and shared — which win
    /// over anything worked out.
    static func setManual(_ pages: [Int: String], for fileId: String, count: Int) {
        // "" marks a page that is no song; it is stored as unplaced.
        store(pages.filter { !$0.value.isEmpty }, count: count, for: fileId)
        var manual = Set(UserDefaults.standard.stringArray(forKey: key + ".manual") ?? [])
        manual.insert(fileId)
        UserDefaults.standard.set(Array(manual), forKey: key + ".manual")
    }

    static func isManual(_ fileId: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key + ".manual") ?? []).contains(fileId)
    }

    @discardableResult
    static func compute(for attachment: Attachment, songs: [String]) async -> [Int: String]? {
        // Someone on the team set the pages by hand: that is the answer.
        if let team = await MainActor.run(body: { TeamStore.current }),
           let shared = await team.pageAssignment(fileId: attachment.fileId) {
            let pages = Dictionary(uniqueKeysWithValues: shared.compactMap { k, v in Int(k).map { ($0, v) } })
            setManual(pages, for: attachment.fileId, count: max(pageCount(attachment.fileId) ?? 0, (pages.keys.max() ?? -1) + 1))
            return pages.filter { !$0.value.isEmpty }
        }
        if isBuilt(attachment) { return [:] }
        if let known = cached(attachment.fileId) { return known }
        let data: Data
        if let kept = ScoreFileCache.load(attachment.fileId) {
            data = kept
        } else {
            guard let (bytes, _) = try? await URLSession.shared.data(from: attachment.url.directDownload)
            else { return nil }
            data = bytes
        }
        // Made by the app, on another member's device: its output, not charts.
        if isBuilt(data: data) {
            markBuilt(attachment.fileId)
            return [:]
        }
        guard let read = await ScoreTransposer.read(data: data, recognise: false) else { return nil }
        ScoreFileCache.save(data, for: attachment.fileId)
        let images = read.pages.compactMap { $0.image.cgImage }
        let titles = await Task.detached(priority: .userInitiated) {
            images.map(ScoreRecognition.titleLines(in:))
        }.value
        let pages = ScorePageMatcher.assign(pageTitles: titles, songs: songs)
        store(pages, count: titles.count, for: attachment.fileId)
        return pages
    }

    /// Pages runs as the stand shows them: each song's pages, in order.
    static func pages(of fileId: String, for song: String) -> [Int] {
        // By the song, so pages kept against a video's long title still
        // find the tidied one.
        (cached(fileId) ?? [:]).filter { PlanSongTitle.sameSong($0.value, song) }.map(\.key).sorted()
    }
}
