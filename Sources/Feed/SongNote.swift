//
//  SongNote.swift
//  SolaPraise
//
//  What the leader said of a song for the app to choose by: its 원키, its
//  빠르기 and its 태그 (themes, a place in the service, anything else) —
//  kept by the song's identity — the team's, on the sheet's hidden 곡정보
//  tab (SongNoteStore, SongInfoTab), and this device's until sent.
//
//  WHY: the list of songs and what is known of them is for the app to
//  recommend and connect by, not for the team to talk with (user,
//  2026-11-19). It was a Google Sheet of its own — 「찬양 곡 목록」 — that
//  nobody opened; what the songbooks know comes from the song catalog
//  (SongCatalog), and a note is what the team settles over it, on a
//  hidden tab the catalog's builder folds back in.
//
//  Foundation only: Tools/check-song-index.swift runs it.
//

import Foundation

struct SongNote: Codable, Equatable {
    /// The song as the leader knows it.
    var title: String
    /// As chosen: 「G」, 「F♯m」; empty for not said.
    var key: String = ""
    /// 「빠름」「보통」「느림」; empty for not said.
    var tempo: String = ""
    /// Themes, places in the service and anything else the leader filed
    /// it under.
    var tags: [String] = []

    var songKey: SongKey? { SongKey(key) }
    var pace: Tempo? { Tempo(tempo) }
    /// Nothing said: kept as no note at all.
    var isEmpty: Bool { key.isEmpty && tempo.isEmpty && tags.isEmpty }

    /// 「#감사, 성탄 #입례」 → 감사, 성탄, 입례.
    static func tags(_ text: String) -> [String] {
        var out: [String] = []
        for tag in text.components(separatedBy: CharacterSet(charactersIn: ",#·\n"))
            .map({ $0.trimmingCharacters(in: .whitespaces) }) where !tag.isEmpty && !out.contains(tag) {
            out.append(tag)
        }
        return out
    }
}

/// The team sheet's hidden 「곡정보」 tab: every 원키·빠르기·태그 a
/// signed-up member saved, one row a save, never written over — so two
/// saving at once both land, and the latest row of a song is what it is.
/// The app reads it over the song catalog; the catalog's builder folds it
/// into the catalog itself (Tools/build-song-catalog.py, 「song_info」).
///
/// WHY a sheet tab: the app's Drive access reaches only files each app
/// made, so one shared file cannot be written by every member; every
/// member who answers the sheet can already write it. Hidden: the tab is
/// the app's data, not a page for the team to read (user, 2026-11-19).
enum SongInfoTab {
    static let tab = "곡정보"
    static let header = ["곡 id", "카탈로그 id", "곡", "원키", "빠르기", "태그", "넣은 사람", "넣은 때"]

    /// A save as a row.
    static func row(_ note: SongNote, songID: String, catalogID: String?, by: String, at: String) -> [String] {
        [songID, catalogID ?? "", note.title, note.key, note.tempo, note.tags.joined(separator: ", "), by, at]
    }

    /// Each song's latest save, the header and blank rows left out. A row
    /// that clears everything stands as a note that says nothing.
    static func notes(from rows: [[String]]) -> [(songID: String, catalogID: String?, note: SongNote)] {
        var latest: [String: (String?, SongNote)] = [:]
        var order: [String] = []
        for row in rows {
            func cell(_ i: Int) -> String { row.indices.contains(i) ? row[i].trimmingCharacters(in: .whitespaces) : "" }
            let id = cell(0)
            guard !id.isEmpty, id != header[0], !cell(2).isEmpty else { continue }
            let note = SongNote(title: cell(2), key: cell(3), tempo: cell(4), tags: SongNote.tags(cell(5)))
            if latest[id] == nil { order.append(id) }
            latest[id] = (cell(1).isEmpty ? nil : cell(1), note)
        }
        return order.compactMap { id in latest[id].map { (id, $0.0, $0.1) } }
    }
}
