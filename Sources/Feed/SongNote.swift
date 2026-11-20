//
//  SongNote.swift
//  SolaPraise
//
//  What the leader said of a song for the app to choose by: its 원키, its
//  빠르기 and its 태그 (themes, a place in the service, anything else) —
//  kept on this device, by the song's identity.
//
//  WHY on the device: the list of songs and what is known of them is for
//  the app to recommend and connect by, not for the team to talk with
//  (user, 2026-11-19). It was a Google Sheet of its own — 「찬양 곡
//  목록」 — that nobody opened; the 순서 is still where the team says what
//  it will sing. What the songbooks know comes from the song catalog
//  (SongCatalog); a note is only what the leader adds over it.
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
