//
//  SongNoteStore.swift
//  SolaPraise
//
//  The leader's notes on songs (SongNote), on this device: read by the
//  song index, written from a song's 별자리 and from 「주제·빠르기 정하기」.
//  One note per song, found by the song's identity, so 「주의 이름」 and
//  「주의 이름 (Live)」 are one.
//

import Foundation

@MainActor
final class SongNoteStore: ObservableObject {
    static let shared = SongNoteStore()
    private static let key = "songs.notes"

    @Published private(set) var notes: [SongNote] = SongNoteStore.read()

    func note(for title: String) -> SongNote? {
        let id = SongIndex.identity(title)
        return notes.first { SongIndex.identity($0.title) == id }
    }

    /// Kept, or let go when it says nothing.
    func save(_ note: SongNote) {
        save([note])
    }

    /// Many at once — 「N곡 저장」 — in one write.
    func save(_ changed: [SongNote]) {
        var next = notes
        for note in changed {
            let id = SongIndex.identity(note.title)
            next.removeAll { SongIndex.identity($0.title) == id }
            if !note.isEmpty { next.append(note) }
        }
        notes = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    private static func read() -> [SongNote] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let notes = try? JSONDecoder().decode([SongNote].self, from: data) else { return [] }
        return notes
    }
}
