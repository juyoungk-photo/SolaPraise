//
//  AppSecrets.swift
//  SolaPraise
//
//  The app's own YouTube API key, for readers who never sign in.
//
//  WHY: almost nothing here needs a Google account. Feeds, search, playback,
//  the readers, chord detection and 악보 all work from public data. Only two
//  things need OAuth — listing your OWN playlists, and writing to them — and
//  on a worship team that is one or two people, not everyone.
//
//  Without this, sharing the app meant adding every teammate to the OAuth
//  consent screen by hand, capped at 100, with a 7-day token expiry and an
//  "unverified app" warning each time. With it, they install and use it.
//
//  The key is read from the build, not committed: Secrets.xcconfig is
//  gitignored, and an absent key simply means the app behaves as it did
//  before — sign-in required.
//

import Foundation

enum AppSecrets {

    /// Build-time key, or one typed into Settings on this device.
    ///
    /// A key shipped in a binary can be extracted, so restrict it to this
    /// bundle id in the Cloud Console. That makes a lifted key useless
    /// anywhere else, which is the protection that actually applies here —
    /// obscurity is not one.
    static var youtubeAPIKey: String? {
        if let stored = ReadingSettings.youtubeAPIKey, !stored.isEmpty { return stored }
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "YouTubeAPIKey") as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        // An unset xcconfig variable arrives as the literal placeholder.
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    static var hasYouTubeAPIKey: Bool { youtubeAPIKey != nil }

    /// The ESV key, shipped so a teammate does not have to get their own.
    ///
    /// Crossway licenses per application, not per reader, so one key for the
    /// app is the right shape — and the alternative is every member
    /// registering at api.esv.org before they can read a verse in English.
    static var esvAPIKey: String? {
        if let stored = ReadingSettings.esvAPIKey, !stored.isEmpty { return stored }
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ESVAPIKey") as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    /// The team's sheet, shipped with the build.
    ///
    /// Without this every teammate would paste the same URL into the same
    /// box on their own device — a setup step with one correct answer, asked
    /// of everyone. It is not a secret: who can read the sheet is decided by
    /// Google's sharing, not by whether the id is guessable. It still lives
    /// in the gitignored xcconfig, because it is the team's document and does
    /// not belong in a repository.
    /// The church's information sheet, shipped with the build like the
    /// team's. Read-only, and not a secret for the same reason: Google's
    /// sharing decides who can open it.
    static var churchSheetId: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ChurchSheetId") as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    /// The church's own e-mail domain — what a teammate's church address
    /// ends in — for 「교회 주소(@…)로 로그인」. From the gitignored config:
    /// the repository is public and names no church.
    static var churchAccountDomain: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ChurchAccountDomain") as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "@")))
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    /// The team's 찬양 곡 목록, shipped with the build like the team sheet,
    /// so every member's app finds it without pasting a link.
    static var songLibrarySheetId: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "SongLibrarySheetId") as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    /// The church's short name, for labels — 「… 예배 정보 Sheet」. From the
    /// gitignored config: the repository is public and names no church.
    static var churchName: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ChurchName") as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    /// Addresses that see features still under development, each as its
    /// SHA-256 (DevGate.digest) — never the address, which would ship in
    /// the app's Info.plist for anyone to read.
    ///
    /// Out of the gitignored config rather than the source: the repository
    /// is public and these are real people's. Empty everywhere but the
    /// developer's own build, which is correct.
    static var devAccounts: Set<String> {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "DevAccounts") as? String
        else { return [] }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return [] }
        return Set(
            trimmed.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty }
        )
    }

    static var teamSheetId: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "TeamSheetId") as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }
}

// MARK: - Which sheet this device uses

enum TeamSheetSource {
    /// A sheet typed in on this device wins over the build's, so one person
    /// can point at a different sheet — a second team, or a test copy —
    /// without a rebuild for everyone.
    static var current: String? {
        if let local = ReadingSettings.teamSheetId, !local.isEmpty { return local }
        return AppSecrets.teamSheetId
    }

    static var isFromBuild: Bool {
        (ReadingSettings.teamSheetId?.isEmpty ?? true) && AppSecrets.teamSheetId != nil
    }
}

