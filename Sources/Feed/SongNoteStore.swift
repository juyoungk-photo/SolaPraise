//
//  SongNoteStore.swift
//  SolaPraise
//
//  The team's word on songs — 원키, 빠르기, 태그 — as the app reads it:
//  what signed-up members saved to the team sheet's hidden 「곡정보」 tab
//  (SongInfoTab), with this device's saves not yet sent laid on top. Read
//  by the song index over the song catalog; written from a song's page
//  and from 「주제·빠르기 정하기」. One note per song, found by the song's
//  identity, so 「주의 이름」 and 「주의 이름 (Live)」 are one.
//
//  WHY shared: what one leader settles — a 빠르기, a theme — is the team's,
//  and the catalog itself should come to know it (user, 2026-11-19: 「결국
//  DB가 업데이트 되면 좋겠어」). The tab is that record; the catalog's
//  builder folds it in. Only the signed up write (TeamStore.isSignedUpMember).
//
//  A save shows at once and is sent in the background; one the sheet
//  refused stays here, marked, and goes with the next refresh. Notes made
//  on this device before the tab existed are sent the same way.
//

import Foundation

@MainActor
final class SongNoteStore: ObservableObject {
    static let shared = SongNoteStore()
    /// Saved here, not yet on the sheet. The key the device notes always
    /// had: notes from before the tab go up with the first refresh.
    private static let pendingKey = "songs.notes"
    /// The tab as last read, for opening offline.
    private static let teamKey = "songs.notes.team"

    /// What the app reads: the team's, this device's unsent on top.
    @Published private(set) var notes: [SongNote] = []
    /// This device's saves the sheet does not have yet.
    @Published private(set) var pending: [SongNote] = SongNoteStore.read(SongNoteStore.pendingKey)
    @Published private(set) var lastFailure: String?

    private var teamNotes: [SongNote] = SongNoteStore.read(SongNoteStore.teamKey)
    private weak var team: TeamStore?

    private init() { merge() }

    func configure(team: TeamStore) { self.team = team }

    /// Whether this device may change the team's notes at all.
    var canEdit: Bool { team?.isSignedUpMember ?? false }

    func note(for title: String) -> SongNote? {
        let id = SongIndex.identity(title)
        return notes.first { SongIndex.identity($0.title) == id }
    }

    /// The tab read again, and anything still here sent.
    func refresh() async {
        guard let team else { return }
        if let rows = await team.readSongInfo() {
            teamNotes = rows.map(\.note)
            Self.store(teamNotes, Self.teamKey)
        }
        if !pending.isEmpty, canEdit { _ = await send(pending) }
        merge()
    }

    /// Kept, shown at once, and sent to the sheet. Nil when it reached the
    /// sheet; else why not — it stays here and goes with the next refresh.
    @discardableResult
    func save(_ changed: [SongNote]) async -> String? {
        guard canEdit else { return "예배 신청을 한 팀원만 곡 정보를 고칠 수 있습니다" }
        var next = pending
        for note in changed {
            let id = SongIndex.identity(note.title)
            next.removeAll { SongIndex.identity($0.title) == id }
            next.append(note)
        }
        pending = next
        Self.store(pending, Self.pendingKey)
        merge()
        return await send(changed)
    }

    func save(_ note: SongNote) async -> String? { await save([note]) }

    private func send(_ notes: [SongNote]) async -> String? {
        guard let team else { return "팀 시트가 연결되어 있지 않습니다" }
        let index = SongIndexStore.shared.built
        let saves = notes.map { note in
            (note: note, songID: SongIndex.identity(note.title),
             catalogID: index.entry(titled: note.title)?.catalogID)
        }
        if let failure = await team.writeSongInfo(saves) {
            lastFailure = failure
            return failure
        }
        lastFailure = nil
        let sent = Set(notes.map { SongIndex.identity($0.title) })
        // Sent: the team's now, as written.
        teamNotes.removeAll { sent.contains(SongIndex.identity($0.title)) }
        teamNotes += notes
        Self.store(teamNotes, Self.teamKey)
        pending.removeAll { sent.contains(SongIndex.identity($0.title)) && notes.contains($0) }
        Self.store(pending, Self.pendingKey)
        merge()
        return nil
    }

    /// The team's notes, this device's unsent ones in their place; a note
    /// that says nothing is a song cleared, and drops out.
    private func merge() {
        var byID: [String: SongNote] = [:]
        var order: [String] = []
        for note in teamNotes + pending {
            let id = SongIndex.identity(note.title)
            if byID[id] == nil { order.append(id) }
            byID[id] = note
        }
        notes = order.compactMap { byID[$0] }.filter { !$0.isEmpty }
    }

    private static func read(_ key: String) -> [SongNote] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let notes = try? JSONDecoder().decode([SongNote].self, from: data) else { return [] }
        return notes
    }

    private static func store(_ notes: [SongNote], _ key: String) {
        if let data = try? JSONEncoder().encode(notes) { UserDefaults.standard.set(data, forKey: key) }
    }
}
