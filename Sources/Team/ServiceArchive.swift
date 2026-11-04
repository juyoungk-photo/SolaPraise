//
//  ServiceArchive.swift
//  SolaPraise
//
//  Keeping what the team actually sang.
//
//  A 콘티 is written for one Sunday and then overwritten by the next one. The
//  songs themselves are the lasting part — what the team knows, what it has
//  sung recently, what to avoid repeating next month — and until now that
//  record only existed in a spreadsheet column that gets replaced every week.
//
//  So a finished service's songs go into one standing playlist. Not a
//  playlist per service: nobody opens fifty playlists of four songs. One
//  list, newest at the top, which is a set list history you can scroll.
//
//  One entry per song. A song sung again moves up to the newest service
//  rather than being added twice (ArchiveOrder), so archiving the same
//  service twice changes nothing the second time — the run is a tap and
//  taps get repeated.
//

import Foundation

@MainActor
final class ServiceArchive: ObservableObject {

    /// The one list. Matched by title, created if it is not there — a team
    /// should not have to make it by hand on every member's account.
    static let playlistTitle = "CCC_예배찬양곡_모음"

    struct Song: Hashable {
        let videoId: String
        let title: String
    }

    struct Outcome {
        let added: Int
        /// Already in the list, and moved up to this service.
        let alreadyThere: Int
        let playlistId: String
        var isNothingNew: Bool { added == 0 && alreadyThere > 0 }
    }

    @Published private(set) var isWorking = false
    @Published var note: String?

    /// Services already filed, by date.
    ///
    /// Content-level dedupe alone is not enough to stop a second run: it
    /// stops duplicate VIDEOS, but it still spends a read and a round trip
    /// per song to discover there is nothing to do, and it leaves the button
    /// looking like it was never pressed. Remembering the service makes the
    /// screen say so, and makes the second press free.
    @Published private(set) var archivedDays: Set<Date> = ServiceArchive.loadArchived()

    private static let archivedKey = "team.archivedServiceDays"

    private static func loadArchived() -> Set<Date> {
        let stamps = UserDefaults.standard.array(forKey: archivedKey) as? [Double] ?? []
        return Set(stamps.map { Date(timeIntervalSince1970: $0) })
    }

    private func persistArchived() {
        UserDefaults.standard.set(
            archivedDays.map(\.timeIntervalSince1970),
            forKey: Self.archivedKey
        )
    }

    static func day(of service: TeamService) -> Date {
        Calendar.current.startOfDay(for: service.date)
    }

    /// Forgets which services have been filed, so they can be filed again.
    /// The playlist itself is untouched — this is the app's memory, not the
    /// archive, and the content dedupe still stops repeats.
    func forgetAll() {
        archivedDays = []
        persistArchived()
        note = nil
    }

    func hasArchived(_ service: TeamService) -> Bool {
        archivedDays.contains(Self.day(of: service))
    }

    func archive(_ songs: [Song],
                 of service: TeamService,
                 using client: YouTubeAPIClient) async -> Outcome? {
        let wanted = songs.reduce(into: [Song]()) { list, song in
            // The same song twice in one service — a reprise — is one entry.
            if !list.contains(where: { $0.videoId == song.videoId }) { list.append(song) }
        }
        guard !wanted.isEmpty else {
            note = "보관할 찬양이 없습니다. 순서에 영상이 연결된 곡이 있어야 합니다."
            return nil
        }

        isWorking = true
        note = nil
        defer { isWorking = false }

        do {
            let playlistId = try await findOrCreate(using: client)

            // Full pagination, not a bounded read: this list grows by a few
            // songs a week for years, and a partial read would start adding
            // duplicates the moment it outgrew the window.
            let existing = try await client.playlistItems(playlistId: playlistId)
            let steps = ArchiveOrder.plan(
                existing: existing.map { .init(itemId: $0.id, videoId: $0.videoId) },
                wanted: wanted.map(\.videoId)
            )

            var added = 0
            for step in steps {
                switch step {
                case .remove(let itemId):
                    try await client.removePlaylistItem(itemId: itemId)
                case .move(let itemId, let videoId, let slot):
                    _ = try await client.movePlaylistItem(
                        itemId: itemId, playlistId: playlistId, videoId: videoId, to: slot
                    )
                case .add(let videoId, let slot):
                    _ = try await client.addVideo(videoId, to: playlistId, at: slot)
                    added += 1
                }
            }
            let outcome = Outcome(
                added: added,
                alreadyThere: wanted.count - added,
                playlistId: playlistId
            )
            archivedDays.insert(Self.day(of: service))
            persistArchived()
            note = describe(outcome)
            return outcome
        } catch {
            note = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// The list's id once it is known — found, made, or a link pasted in
    /// 설정 — and used from then on. A collaborator's account does not list
    /// a playlist it does not own, so looked for by title there it was not
    /// found, and a second list was made beside the team's. On this device.
    private static let idKey = "archive.playlistId"
    static var linkedId: String? {
        get { UserDefaults.standard.string(forKey: idKey) }
        set { UserDefaults.standard.set(newValue, forKey: idKey) }
    }

    /// The list, if it is there — the one linked, else this account's by
    /// title — for reading what was sung (찬양 곡 목록 가져오기) without
    /// making it.
    static func find(using client: YouTubeAPIClient) async throws -> String? {
        if let linkedId { return linkedId }
        let target = playlistTitle.trimmingCharacters(in: .whitespaces)
        let found = try await client.myPlaylists().first(where: {
            $0.title.trimmingCharacters(in: .whitespaces)
                .caseInsensitiveCompare(target) == .orderedSame
        })?.id
        if let found { linkedId = found }
        return found
    }

    private func findOrCreate(using client: YouTubeAPIClient) async throws -> String {
        if let found = try await Self.find(using: client) { return found }
        // Unlisted, not private: the team shares one link to it. Private
        // would mean the list exists and nobody but its creator can open it.
        let created = try await client.createPlaylist(
            title: Self.playlistTitle,
            description: "예배에서 부른 찬양 모음. SolaPraise가 예배가 끝난 뒤 채웁니다.",
            privacy: "unlisted"
        )
        Self.linkedId = created.id
        return created.id
    }

    private func describe(_ outcome: Outcome) -> String {
        if outcome.added == 0 {
            return "이미 모두 있던 곡이라 맨 위로 옮겼습니다."
        }
        if outcome.alreadyThere == 0 {
            return "\(outcome.added)곡을 「\(Self.playlistTitle)」에 보관했습니다."
        }
        return "\(outcome.added)곡 보관, 이미 있던 \(outcome.alreadyThere)곡은 맨 위로 옮겼습니다."
    }
}
