//
//  TeamSheet.swift
//  SolaPraise
//
//  The team's master Google Sheet: what it looks like, and how to read and
//  write it.
//
//  Ported from PraiseTheLord, which built this for exactly the job now being
//  asked of SolaPraise. A sheet rather than a backend because the team
//  already lives in one: whoever leads can open it in a browser and rearrange
//  a Sunday without the app, and nobody has to be persuaded to adopt a
//  service. The app is a better window onto it, not a replacement for it.
//
//  ── TAB "Schedule" ───────────────────────────────────────────
//  Date | Title | Notes | <role-1> | <role-2> | …
//  One row per service. A role cell holds the assigned member's name.
//
//  ── TAB "Roles" ──────────────────────────────────────────────
//  Role | Order | Active
//
//  ── TAB "Songs" ──────────────────────────────────────────────
//  Date | Order | Title | YouTubeURL | Key | Transpose | Notes
//
//  ── TAB "Live" ───────────────────────────────────────────────
//  Date | CurrentOrder | UpdatedAt | UpdatedBy
//
//  One row per service, rewritten as the service moves. The sheet is a poor
//  transport for this — there is no push, so followers poll and run a few
//  seconds behind. That is fine for "what is next", and not fine for a cue;
//  the screen says which it is rather than implying precision it lacks.
//
//  ── TAB "Plan" ───────────────────────────────────────────────
//  Date | Order | Type | Title | Minutes | Person | Key | YouTubeURL | Notes
//
//  The order of service, which is the thing a 콘티 cannot express. A service
//  is not a list of songs — it is songs interleaved with a welcome, a
//  prayer, a reading, the sermon and a benediction, each with a length, and
//  the useful question on a Sunday morning is "what is next and when does it
//  start". Songs appear here too, carrying their key and link, so there is
//  one timeline rather than two half-orders.
//
//  Optional: a sheet with no Plan tab falls back to Songs, so an existing
//  setup keeps working and gains an order of service whenever it wants one.
//
//  ── TAB "Signups" ────────────────────────────────────────────
//  Date | Role | MemberEmail | MemberName | Status | UpdatedAt
//
//  ── TAB "Members" ────────────────────────────────────────────
//  Email | Name | Active
//  Who the 예배 준비 tab appears for. See TeamAccess for what that does
//  and, more importantly, what it does not do.
//
//  NOTE: these are the addresses people sign into the APP with, which is
//  often not the address that owns the sheet. A church account commonly owns
//  the document while members sign in personally — so the owner must share
//  the sheet with each member's own address as an editor, and that address is
//  what belongs here. Link sharing is not enough: it grants reading, and a
//  signup is a write.
//

import Foundation

enum TeamSheet {

    static let scheduleTab = "Schedule"
    static let rolesTab    = "Roles"
    static let songsTab    = "Songs"
    /// The Songs tab's 참고버전 column: which recording a song was taken
    /// from, apart from its title (SongTitleTidy).
    static let referenceColumnNames = ["참고버전", "참고 버전", "reference", "version"]
    static let signupsTab  = "Signups"
    static let membersTab  = "Members"
    /// The order of service. See the note on Plan below.
    static let planTab     = "Plan"
    /// Where the service currently is. One row per date.
    static let liveTab     = "Live"
    /// 악보 and other files attached to a service's songs.
    ///
    /// ── TAB "Attachments" ────────────────────────────────────
    /// Date | Song | Name | FileId | URL | AddedBy | AddedAt
    ///
    /// A tab rather than a column on Songs, because a song can have several
    /// — a lead sheet, a chord chart, a page of lyrics — and a cell that
    /// holds a list is a cell nobody can edit by hand. One row per file
    /// keeps the sheet readable and lets a leader delete one by clearing a
    /// line, which is how everything else in this document works.
    ///
    /// `Song` empty means the file belongs to the SERVICE rather than to any
    /// one song: the combined 콘티 PDF is filed that way.
    static let attachmentsTab = "Attachments"

    /// The Schedule tab's shared-playlist column, however it is spelled.
    ///
    /// Optional: a sheet without it simply has no shared playlist, and the
    /// app offers to create one, which adds the column's value for that row
    /// only — it never inserts a column into somebody else's document.
    static let playlistColumnNames = ["playlist", "재생목록", "콘티", "플레이리스트"]

    enum Schedule { static let date = 0, title = 1, notes = 2, fixedColumns = 3 }
    enum Roles    { static let name = 0, order = 1, active = 2 }
    enum Songs    { static let date = 0, order = 1, title = 2, url = 3, key = 4, transpose = 5, notes = 6 }
    enum Signups  { static let date = 0, role = 1, email = 2, name = 3, status = 4, updatedAt = 5 }
    enum Members  { static let email = 0, name = 1, active = 2 }
    enum Live { static let date = 0, order = 1, updatedAt = 2, by = 3 }
    enum Attachments {
        static let date = 0, song = 1, name = 2,
                   fileId = 3, url = 4, addedBy = 5, addedAt = 6, hash = 7, edits = 8
        static let width = 9
        /// Edits: the Drive file holding the team's hand corrections to
        /// this chart's chords — see SharedEdits.
        static let header = ["Date", "Song", "Name", "FileId", "URL", "AddedBy", "AddedAt", "Hash", "Edits"]

        /// The file already attached to this service's song with the same
        /// contents, by name — whoever uploaded it, from whichever device.
        /// Rows from before the Hash column carry none and never match.
        static func duplicate(in rows: [[String]], date: Date, song: String, hash: String) -> String? {
            guard let header = rows.first,
                  let hashCol = column(header, ["hash", "해시"]) else { return nil }
            let dateCol = column(header, ["date", "날짜"]) ?? Attachments.date
            let songCol = column(header, ["song", "곡", "찬양"]) ?? Attachments.song
            let nameCol = column(header, ["name", "이름", "파일"]) ?? Attachments.name
            let wantSong = song.trimmingCharacters(in: .whitespaces)
            for row in rows.dropFirst() {
                func cell(_ i: Int) -> String { row.indices.contains(i) ? row[i].trimmingCharacters(in: .whitespaces) : "" }
                guard cell(hashCol) == hash, !hash.isEmpty,
                      cell(songCol) == wantSong,
                      let day = TeamSheet.day(cell(dateCol)),
                      Calendar.current.isDate(day, inSameDayAs: date) else { continue }
                return cell(nameCol)
            }
            return nil
        }
    }
    enum Plan {
        static let date = 0, order = 1, type = 2, title = 3,
                   minutes = 4, person = 5, key = 6, url = 7, notes = 8
    }

    /// ISO-8601 with the date only, so Sheets cannot silently reinterpret it
    /// as one of its own date types and hand back a serial number.
    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Clock times as a planner writes them: "11:30 AM", "7:30 PM".
    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return f
    }()

    /// Dates as people actually type them.
    ///
    /// The sheet is edited by hand, and Sheets reformats what it is given, so
    /// "9/27/2026" and "2026-09-27" both turn up in the same document. Only
    /// the ISO form was accepted, which silently dropped every row of a
    /// schedule typed the ordinary American way — the tab looked empty and
    /// nothing said why.
    /// One formatter per format, made once: every date cell of every tab
    /// is read through here on each load, and a DateFormatter is costly to
    /// make. Never changed after, so safe to share.
    private static let dayFormatters: [DateFormatter] = dateFormats.map { format in
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter
    }

    private static let yearlessFormatters: [DateFormatter] = yearlessFormats.map { format in
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = format + " yyyy"
        return formatter
    }

    private static let dateFormats = [
        "yyyy-MM-dd", "M/d/yyyy", "yyyy/M/d", "M-d-yyyy",
        "MMM d yyyy", "MMM d, yyyy", "d MMM yyyy"
    ]

    /// A planner writes "Oct 4 Sun" — month, day, weekday, no year.
    private static let yearlessFormats = ["MMM d", "M/d", "d MMM"]

    static func day(_ raw: String) -> Date? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Strip a weekday wherever it sits: "Oct 4 Sun", "2026-09-27 (일)".
        if let cut = text.firstIndex(of: "(") {
            text = String(text[..<cut]).trimmingCharacters(in: .whitespaces)
        }
        for weekday in ["Sun","Mon","Tue","Wed","Thu","Fri","Sat",
                        "일","월","화","수","목","금","토"] {
            if text.hasSuffix(" " + weekday) {
                text = String(text.dropLast(weekday.count + 1))
                    .trimmingCharacters(in: .whitespaces)
                break
            }
        }

        for formatter in dayFormatters {
            if let date = formatter.date(from: text) { return date }
        }

        // No year given. A schedule is about the months ahead, so take the
        // reading that lands nearest to now rather than defaulting to this
        // year and putting next January ten months in the past.
        let calendar = Calendar(identifier: .gregorian)
        let thisYear = calendar.component(.year, from: Date())
        for formatter in yearlessFormatters {
            for year in [thisYear, thisYear + 1, thisYear - 1] {
                guard let date = formatter.date(from: "\(text) \(year)") else { continue }
                let days = calendar.dateComponents([.day], from: Date(), to: date).day ?? 0
                if days > -90, days < 300 { return date }
            }
        }
        return nil
    }

    /// 0-based column index to A1 letters: 0 → "A", 25 → "Z", 26 → "AA".
    ///
    /// A Schedule tab with a column per role gets wide, and the old
    /// single-letter arithmetic silently wrote to Z for everything past it.
    static func columnLetter(_ index: Int) -> String {
        guard index >= 0 else { return "A" }
        var n = index
        var letters = ""
        repeat {
            letters = String(UnicodeScalar(UInt8(65 + n % 26))) + letters
            n = n / 26 - 1
        } while n >= 0
        return letters
    }

    /// A row whose contents sit too far to the right.
    struct ShiftedRow: Equatable, Identifiable {
        let row: Int            // 1-based
        let shift: Int          // columns too far right
        let repaired: [String]  // the same cells, moved back
        var id: Int { row }
    }

    /// Rows that hold a date, but not in the Date column.
    ///
    /// The fingerprint of the append bug: everything to the left of the
    /// date is empty and the date is where it should not be. Such a row is
    /// invisible to every parser — they all read the date from its own
    /// column — so its song is gone from the 콘티 with no error anywhere.
    /// Detecting it is what turns silent loss into something a person can
    /// see and fix.
    static func shiftedRows(in rows: [[String]]) -> [ShiftedRow] {
        guard let header = rows.first else { return [] }
        let dateColumn = column(header, ["date", "날짜"]) ?? 0
        var out: [ShiftedRow] = []
        for (offset, cells) in rows.enumerated() where offset > 0 {
            if cells.count > dateColumn, day(cells[dateColumn]) != nil { continue }
            guard let first = cells.firstIndex(where: {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            }), first > dateColumn, day(cells[first]) != nil else { continue }

            let shift = first - dateColumn
            out.append(ShiftedRow(row: offset + 1, shift: shift,
                                  repaired: Array(cells.dropFirst(shift))))
        }
        return out
    }

    // MARK: 응답 words

    /// Every spelling of an answer the app understands, by its meaning.
    ///
    /// One list for the parser and the sheet audit alike. Anything not in
    /// it is still read as 가능 — a blank cell means "nobody objected" — but
    /// the audit reports it, because a hand-typed 「X」 or 「no」 counted as
    /// available is the opposite of what the person meant.
    static let statusWords: [String: String] = [
        "available": "available", "가능": "available", "참석": "available",
        "maybe": "maybe", "미정": "maybe", "아마": "maybe", "tentative": "maybe",
        "declined": "declined", "불가": "declined", "어려움": "declined",
        "away": "away", "자리비움": "away", "부재": "away"
    ]

    /// The answer's meaning, "available" for a blank cell, nil when the
    /// word is not one the app knows.
    static func signupStatus(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespaces).lowercased()
        return key.isEmpty ? "available" : statusWords[key]
    }

    // MARK: Songs entered more than once

    /// The same song more than once on one service, and how to tidy it.
    struct DuplicateSongs: Equatable {
        struct Renumber: Equatable { let row: Int; let order: Int }
        /// 1-based rows to clear: every copy after the first.
        let rows: [Int]
        /// Order cells to rewrite so each affected service runs 1…n again.
        let renumber: [Renumber]
        var isEmpty: Bool { rows.isEmpty }
    }

    /// Every copy after the first of a song on the same date.
    ///
    /// A song is the same when its video is the same; without a link, when
    /// its title is. The first copy — the highest on the sheet — is the one
    /// kept, because it is the one somebody added deliberately.
    ///
    /// WHY THIS EXISTS: a real 콘티 ended up with one video seven times, its
    /// Order cells reading 4, 5, 4, 5, 4, 6, 7. Each add was made while the
    /// earlier copies were invisible — written into the wrong columns — so
    /// each looked like the first, and nothing on screen said otherwise.
    ///
    /// The renumbering only touches numeric Order cells. A 헌금찬양 written
    /// in the Order column is a label the team chose, not a position.
    static func duplicateSongRows(in rows: [[String]]) -> DuplicateSongs {
        guard let header = rows.first else { return DuplicateSongs(rows: [], renumber: []) }
        let dateColumn = column(header, ["date", "날짜"]) ?? 0
        let orderColumn = column(header, ["order", "순서", "#"]) ?? 1
        let titleColumn = column(header, ["title", "곡", "곡명", "찬양"]) ?? 2
        let urlColumn = column(header, ["youtubeurl", "url", "link", "링크", "영상"])

        func cell(_ cells: [String], _ index: Int?) -> String {
            guard let index, cells.indices.contains(index) else { return "" }
            return cells[index].trimmingCharacters(in: .whitespaces)
        }

        var seen: Set<String> = []
        var duplicates: [Int] = []
        var kept: [String: [(row: Int, order: Int?)]] = [:]
        var affected: Set<String> = []

        for (offset, cells) in rows.enumerated() where offset > 0 {
            guard let date = day(cell(cells, dateColumn)) else { continue }
            let title = cell(cells, titleColumn)
            guard !title.isEmpty else { continue }
            let dayKey = dateFormatter.string(from: date)
            let song = videoKey(cell(cells, urlColumn))
                ?? title.lowercased().filter { !$0.isWhitespace }
            let row = offset + 1
            if seen.insert(dayKey + "|" + song).inserted {
                kept[dayKey, default: []].append((row, Int(cell(cells, orderColumn))))
            } else {
                duplicates.append(row)
                affected.insert(dayKey)
            }
        }

        var renumber: [DuplicateSongs.Renumber] = []
        for dayKey in affected.sorted() {
            let numbered = (kept[dayKey] ?? [])
                .compactMap { entry in entry.order.map { (row: entry.row, order: $0) } }
                .sorted { $0.order != $1.order ? $0.order < $1.order : $0.row < $1.row }
            for (index, entry) in numbered.enumerated() where entry.order != index + 1 {
                renumber.append(.init(row: entry.row, order: index + 1))
            }
        }
        return DuplicateSongs(rows: duplicates, renumber: renumber.sorted { $0.row < $1.row })
    }

    /// The YouTube video id in a link, in any of the shapes links take.
    static func videoKey(_ link: String) -> String? {
        let patterns = ["[?&]v=([A-Za-z0-9_-]{11})", "youtu\\.be/([A-Za-z0-9_-]{11})",
                        "/(?:shorts|embed|live)/([A-Za-z0-9_-]{11})"]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: link, range: NSRange(link.startIndex..., in: link)),
                  let range = Range(match.range(at: 1), in: link) else { continue }
            return String(link[range])
        }
        return nil
    }

    // MARK: Headers wherever they are

    /// The column names that identify each tab's header row.
    ///
    /// A team reorganises its sheet by hand: a title row added above the
    /// header, a blank row left at the top, rows sorted. The app read row 1
    /// as the header everywhere, so a header moved to row 2 made a tab look
    /// empty — and the Attachments check, finding row 1 blank, tried to
    /// create a tab that already existed and every upload failed. The
    /// header is now found by what it says, not where it is.
    static let headerSignatures: [String: [[String]]] = [
        scheduleTab: [["date", "날짜"], ["title", "service", "구분", "type", "예배", "행사", "예배명"],
                      ["notes", "note", "비고", "메모"], ["time", "시간"]],
        rolesTab: [["name", "role", "파트", "역할", "이름"], ["order", "순서"], ["active", "사용", "활성"]],
        songsTab: [["date", "날짜"], ["title", "곡", "곡명", "찬양"], ["order", "순서", "#"],
                   ["youtubeurl", "url", "link", "링크", "영상"], ["key", "키", "원키"]],
        signupsTab: [["date", "날짜"], ["role", "파트", "역할"], ["memberemail", "email", "이메일"],
                     ["status", "상태", "응답"]],
        membersTab: [["email", "이메일", "메일"], ["name", "이름"], ["active", "사용", "활성"]],
        planTab: [["date", "날짜"], ["type", "구분", "순서종류"], ["title", "내용", "순서"], ["order", "#"]],
        liveTab: [["date", "날짜"], ["currentorder", "order", "현재순서"], ["updatedby", "by", "진행"]],
        attachmentsTab: [["date", "날짜"], ["song", "곡", "찬양"], ["name", "이름", "파일"],
                         ["fileid", "파일id"], ["url", "link", "링크"]]
    ]

    /// Index of the header row among the first rows of a tab, or nil when
    /// none of them reads as one. Two of the tab's column names are enough.
    static func headerIndex(_ rows: [[String]], tab: String) -> Int? {
        guard let signature = headerSignatures[tab] else { return rows.isEmpty ? nil : 0 }
        var best: (index: Int, matches: Int)?
        for (index, row) in rows.prefix(15).enumerated() {
            let matches = signature.filter { column(row, $0) != nil }.count
            if matches >= 2, matches > (best?.matches ?? 0) { best = (index, matches) }
        }
        return best?.index
    }

    /// The tab with its header moved to the front and every data row left
    /// at its own index — so `offset + 1` is still the row's number on the
    /// sheet, and every parser and every write that relies on that stays
    /// correct. Rows above the header (a title, a note, blanks) are blanked
    /// in place. A tab whose header cannot be found is returned unchanged.
    static func anchorHeader(_ rows: [[String]], tab: String) -> [[String]] {
        guard let index = headerIndex(rows, tab: tab), index > 0 else { return rows }
        var out = rows
        out[0] = rows[index]
        for i in 1...index { out[i] = [] }
        return out
    }

    /// A row laid out by a tab's own header: each value in the column its
    /// names find. Values whose column the tab does not have are left out
    /// rather than written somewhere else.
    static func place(_ values: [([String], String)], header: [String]) -> [String] {
        var cells = [String](repeating: "", count: max(header.count, 1))
        for (names, value) in values {
            if let index = column(header, names), cells.indices.contains(index) { cells[index] = value }
        }
        return cells
    }

    /// Whether a row still holds what it held when it was read: every
    /// expected value appears in some cell — dates compared as days, other
    /// text case- and space-insensitively.
    ///
    /// Writes address rows by number, remembered from the last load. Sort
    /// the tab in a browser and that number points at someone else's row;
    /// an answer or an assignment written there overwrites it without a
    /// word. Every such write checks the row first.
    static func row(_ cells: [String], holds expected: [String]) -> Bool {
        func same(_ a: String, _ b: String) -> Bool {
            if let x = day(a), let y = day(b) { return Calendar.current.isDate(x, inSameDayAs: y) }
            return a.trimmingCharacters(in: .whitespaces).lowercased()
                == b.trimmingCharacters(in: .whitespaces).lowercased()
        }
        return expected.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .allSatisfy { want in cells.contains { same($0, want) } }
    }

    /// Finds a column by any of its accepted names, case-insensitively.
    ///
    /// Every tab is read this way now. A person adds a column, renames one,
    /// or builds a tab by duplicating another — all of which move the
    /// positions this used to count on.
    /// The people in a Schedule cell. A part can have several — two on
    /// VOCAL — written as 「지혜, 민수」; a slash, 「·」 or a line break
    /// typed by hand separates them too.
    static func names(inCell cell: String) -> [String] {
        cell.components(separatedBy: CharacterSet(charactersIn: ",/·、&\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// A Schedule cell holding these people.
    static func cell(of names: [String]) -> String { names.joined(separator: ", ") }

    /// The column a header names — by name, with a note in brackets after
    /// it left out: 「YouTubeURL (참고용)」 is the YouTubeURL column. Matched
    /// exactly, that one header was no column at all, and every song was
    /// read without its video and written with its title blank (2026-11-14).
    static func column(_ header: [String], _ names: [String]) -> Int? {
        header.firstIndex { names.contains(headerName($0)) }
    }

    static func headerName(_ cell: String) -> String {
        var name = cell
        if let open = name.firstIndex(where: { $0 == "(" || $0 == "（" || $0 == "[" }), open != name.startIndex {
            name = String(name[..<open])
        }
        return name.trimmingCharacters(in: .whitespaces).lowercased()
    }
}

// MARK: - Values API

/// The slice of the Sheets values API this needs: read a range, append a row,
/// overwrite a range.
actor SheetsClient {

    enum SheetsError: LocalizedError {
        case notSignedIn
        /// A write tried without an account (the app's key reads only).
        case needsAccount
        case noSheet
        case badRange(String)
        case http(Int, String?)
        case transport(Error)

        var errorDescription: String? {
            switch self {
            case .notSignedIn: return "팀 시트를 열려면 Google 로그인이 필요합니다."
            case .needsAccount: return "로그인이 필요합니다."
            case .noSheet:     return "팀 시트가 설정되지 않았습니다. 설정에서 시트 주소를 넣어 주세요."
            case .badRange(let range):
                return "시트 범위를 만들 수 없습니다: \(range)"
            case .http(404, _):
                return "시트를 찾을 수 없습니다. 주소와 공유 설정을 확인해 주세요."
            case .http(403, let message):
                // Google says which of these it is, in prose, and the three
                // fixes have nothing in common — one is a console switch, one
                // is re-consenting, one is a sharing change. Guessing wrong
                // costs an evening, so read what it actually said.
                let text = message ?? ""
                if text.contains("has not been used in project")
                    || text.contains("is disabled")
                    || text.contains("SERVICE_DISABLED") {
                    return "Google Sheets API가 이 프로젝트에서 켜져 있지 않습니다. Cloud Console → API 및 서비스 → 라이브러리에서 Google Sheets API를 사용 설정하세요. 새 사용자 인증 정보를 만들 필요는 없습니다."
                }
                if text.contains("are blocked") || text.contains("API_KEY_SERVICE_BLOCKED") {
                    return "앱의 API 키에 Google Sheets API가 허용되어 있지 않습니다. Cloud Console → 사용자 인증 정보 → 이 API 키 → API 제한사항에 Google Sheets API를 추가하세요."
                }
                if text.contains("insufficient authentication scopes")
                    || text.contains("ACCESS_TOKEN_SCOPE_INSUFFICIENT") {
                    return "로그인 토큰에 시트 권한이 없습니다. 「시트 권한 허용」을 누르거나 다시 로그인하세요. 그래도 같으면 OAuth 동의 화면에 spreadsheets 범위를 추가해야 합니다."
                }
                return "시트를 열 권한이 없습니다. 이 계정이 시트를 편집할 수 있는지 확인하세요. (\(text.isEmpty ? "사유 불명" : text))"
            case .http(let code, let message):
                return message ?? "시트 오류 (\(code))"
            case .transport(let error): return error.localizedDescription
            }
        }
    }

    private let base = URL(string: "https://sheets.googleapis.com/v4/spreadsheets/")!
    private let session: URLSession
    private let tokenProvider: @Sendable () async throws -> String
    /// No account: reads go with the app's key — which answers only for a
    /// sheet shared to anyone with the link — and writes are refused here.
    private let apiKey: String?

    init(session: URLSession = .shared,
         tokenProvider: @escaping @Sendable () async throws -> String) {
        self.session = session
        self.tokenProvider = tokenProvider
        self.apiKey = nil
    }

    /// Reading without an account.
    init(apiKey: String, session: URLSession = .shared) {
        self.session = session
        self.tokenProvider = { throw SheetsError.needsAccount }
        self.apiKey = apiKey
    }

    var isKeyed: Bool { apiKey != nil }

    /// Builds a values URL without letting Foundation encode the range twice.
    ///
    /// `URL.appendingPathComponent` percent-encodes what it is handed, and it
    /// encodes a colon as %3A inside a path segment. A Sheets range is
    /// "Signups!A9:F9" — so every WRITE went out as `Signups!A9%3AF9` and came
    /// back "unable to parse range". Reads were fine because a read asks for a
    /// whole tab, "Signups", which has no colon in it: the sheet loaded
    /// perfectly and nothing could ever be saved, which is exactly how it
    /// looked — a switch that moved and sprang back.
    ///
    /// Setting `path` on URLComponents encodes only what actually needs it and
    /// leaves `:` and `!` alone, which is what the API wants.
    private func valuesURL(sheetId: String, suffix: String) -> URL? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { return nil }
        // `base` ends in a slash. Appending another one produced
        // "/v4/spreadsheets//<id>/values/..." — a double slash, which the API
        // rejects with a 400 before it ever looks at the range. The old
        // appendingPathComponent handled that for us; building the path by
        // hand means handling it here.
        comps.path = trimmedRoot(comps.path) + "/\(sheetId)/values/\(suffix)"
        return comps.url
    }

    private func trimmedRoot(_ path: String) -> String {
        path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Same URL, but for a range that is ALREADY percent-encoded.
    ///
    /// `comps.path` escapes what it is given, which is right for every range
    /// this app writes — until a tab name contains a slash. The church
    /// sheet's tab is "찬양/설교", and a slash in a path is a segment
    /// boundary, not a character: setting `path` leaves it as a separator and
    /// the request asks for a sheet called 찬양 inside a collection called
    /// 설교. Escaping it first and assigning `percentEncodedPath` — which
    /// escapes nothing further — gets it escaped exactly once, the same
    /// once-and-only-once rule the colon bug above is about.
    private func encodedValuesURL(sheetId: String, encodedSuffix: String) -> URL? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { return nil }
        comps.percentEncodedPath =
            trimmedRoot(comps.path) + "/\(sheetId)/values/\(encodedSuffix)"
        return comps.url
    }

    /// Read a range whose name had to be escaped by the caller.
    func readEncoded(sheetId: String, encodedRange: String) async throws -> [[String]] {
        guard let url = encodedValuesURL(sheetId: sheetId, encodedSuffix: encodedRange),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange(encodedRange) }
        comps.percentEncodedQuery = "valueRenderOption=FORMATTED_VALUE"

        struct Response: Decodable { let values: [[String]]? }
        let data = try await send(url: comps.url!, method: "GET", body: Optional<Data>.none)
        return (try? JSONDecoder().decode(Response.self, from: data))?.values ?? []
    }

    func read(sheetId: String, range: String) async throws -> [[String]] {
        guard let url = valuesURL(sheetId: sheetId, suffix: range),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange(range) }
        // Formatted, so a date the leader typed comes back as they typed it
        // rather than as a serial number.
        comps.queryItems = [.init(name: "valueRenderOption", value: "FORMATTED_VALUE")]

        struct Response: Decodable { let values: [[String]]? }
        let data = try await send(url: comps.url!, method: "GET", body: Optional<Data>.none)
        return (try? JSONDecoder().decode(Response.self, from: data))?.values ?? []
    }

    /// Whole columns in one request — 「Attachments!E:E」 and its like — each
    /// top to bottom, empty cells as "". For a look every few seconds at the
    /// two columns that say what changed, not the whole tab.
    func readColumns(sheetId: String, ranges: [String]) async throws -> [[String]] {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange("batchGet") }
        comps.path = trimmedRoot(comps.path) + "/\(sheetId)/values:batchGet"
        comps.queryItems = ranges.map { URLQueryItem(name: "ranges", value: $0) } + [
            .init(name: "majorDimension", value: "COLUMNS"),
            .init(name: "valueRenderOption", value: "FORMATTED_VALUE")
        ]
        guard let url = comps.url else { throw SheetsError.badRange("batchGet") }
        struct Response: Decodable {
            struct Range: Decodable { let values: [[String]]? }
            let valueRanges: [Range]?
        }
        let data = try await send(url: url, method: "GET", rawBody: nil)
        let ranges = (try JSONDecoder().decode(Response.self, from: data).valueRanges ?? [])
        return ranges.map { $0.values?.first ?? [] }
    }

    /// Appends and reports which row it landed on.
    ///
    /// The row number matters: without it the next edit to the same entry has
    /// nowhere to write, and writing to row 0 is an invalid range rather than
    /// a no-op. Google returns it in `updates.updatedRange`.
    @discardableResult
    func append(sheetId: String, tab: String, row: [String]) async throws -> Int? {
        // NOT values:append. That call writes "starting with the first
        // column of the TABLE" it detects — not at column A — and its
        // detection is thrown off by blank rows in the middle of a tab.
        // Once one row landed in column C, the detected table started at C
        // and every later append followed it: the team's Songs tab ended up
        // with nine songs whose date sat in the Order column, two columns
        // right, where nothing reads it. They simply vanished from the
        // 콘티, and switching account looked like it changed the 순서 only
        // because the reload exposed what the sheet really held.
        //
        // So the line is computed here and written to an explicit range
        // anchored at A. The values API trims trailing empty rows, so the
        // count of what comes back is the last line in use; interior blank
        // rows are left alone rather than refilled, which keeps every
        // existing row number stable.
        //
        // The cost is a race INSERT_ROWS did not have: two people appending
        // to the same tab in the same second could pick the same line. The
        // target is re-checked immediately before writing to make that
        // window as narrow as one round trip, and for a worship team it is
        // a far smaller risk than silent, self-perpetuating column drift.
        let lastColumn = TeamSheet.columnLetter(max(row.count, 1) - 1)
        for _ in 0..<4 {
            let existing = try await read(sheetId: sheetId, range: tab)
            let target = max(existing.count, 1) + 1
            let range = "\(tab)!A\(target):\(lastColumn)\(target)"

            let occupant = try await read(sheetId: sheetId, range: range)
            let taken = occupant.first?.contains {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            } ?? false
            guard !taken else { continue }

            try await write(sheetId: sheetId, range: range, row: row)
            return target
        }
        throw SheetsError.badRange("\(tab): no free row after several tries")
    }

    /// A whole tab, with its header found and moved to the front — see
    /// TeamSheet.anchorHeader. What every reader of a team tab should use.
    func readTable(sheetId: String, tab: String) async throws -> [[String]] {
        TeamSheet.anchorHeader(try await read(sheetId: sheetId, range: tab), tab: tab)
    }

    /// The tab names in the spreadsheet — for asking whether a tab exists,
    /// which is a question about its name, not about what row 1 holds.
    func tabTitles(sheetId: String) async throws -> [String] {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange("titles") }
        comps.path = trimmedRoot(comps.path) + "/\(sheetId)"
        comps.queryItems = [.init(name: "fields", value: "sheets.properties.title")]
        guard let url = comps.url else { throw SheetsError.badRange("titles") }
        struct Spreadsheet: Decodable {
            struct Sheet: Decodable { struct P: Decodable { let title: String }; let properties: P }
            let sheets: [Sheet]?
        }
        let data = try await send(url: url, method: "GET", rawBody: nil)
        return (try JSONDecoder().decode(Spreadsheet.self, from: data).sheets ?? []).map(\.properties.title)
    }

    /// A tab's numeric id, which structural edits — moving or inserting a
    /// column — address it by.
    func tabGid(sheetId: String, title: String) async throws -> Int? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange("gid") }
        comps.path = trimmedRoot(comps.path) + "/\(sheetId)"
        comps.queryItems = [.init(name: "fields", value: "sheets.properties(sheetId,title)")]
        guard let url = comps.url else { throw SheetsError.badRange("gid") }
        struct Spreadsheet: Decodable {
            struct Sheet: Decodable { struct P: Decodable { let sheetId: Int; let title: String }; let properties: P }
            let sheets: [Sheet]?
        }
        let data = try await send(url: url, method: "GET", rawBody: nil)
        return (try JSONDecoder().decode(Spreadsheet.self, from: data).sheets ?? [])
            .first { $0.properties.title == title }?.properties.sheetId
    }

    /// One row, as it stands now.
    func row(sheetId: String, tab: String, number: Int) async throws -> [String] {
        try await read(sheetId: sheetId, range: "\(tab)!A\(number):Z\(number)").first ?? []
    }

    func write(sheetId: String, range: String, row: [String]) async throws {
        guard let url = valuesURL(sheetId: sheetId, suffix: range),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange(range) }
        comps.queryItems = [.init(name: "valueInputOption", value: "USER_ENTERED")]
        struct Body: Encodable { let values: [[String]] }
        _ = try await send(url: comps.url!, method: "PUT", body: Body(values: [row]))
    }

    /// Adds a tab.
    ///
    /// A new TAB is safe where a new COLUMN is not: a column insert shifts
    /// everything to its right in a document the whole team edits by hand,
    /// while a tab cannot disturb anything that already exists. This is why
    /// attachments get their own tab rather than a column on Songs.
    ///
    /// batchUpdate, not the values API — creating a sheet is structure, not
    /// content.
    func addSheet(sheetId: String, title: String) async throws {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange(title) }
        comps.path = trimmedRoot(comps.path) + "/\(sheetId):batchUpdate"
        guard let url = comps.url else { throw SheetsError.badRange(title) }

        struct Request: Encodable {
            struct AddSheet: Encodable {
                struct Properties: Encodable { let title: String }
                let properties: Properties
            }
            struct Item: Encodable { let addSheet: AddSheet }
            let requests: [Item]
        }
        let body = Request(requests: [
            .init(addSheet: .init(properties: .init(title: title)))
        ])
        _ = try await send(url: url, method: "POST", body: body)
    }

    /// A new spreadsheet in the signed-in account's Drive, with one tab
    /// holding `header`, frozen. Returns its id.
    ///
    /// For the 찬양 곡 목록, which a team does not have until someone makes
    /// it — and making it by hand, with the right header, is a setup step
    /// with one right answer.
    func create(title: String, tab: String, header: [String]) async throws -> String {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange(title) }
        comps.path = trimmedRoot(comps.path)
        guard let url = comps.url else { throw SheetsError.badRange(title) }

        struct Body: Encodable {
            struct Properties: Encodable { let title: String }
            struct Sheet: Encodable {
                struct P: Encodable {
                    struct Grid: Encodable { let frozenRowCount: Int }
                    let title: String
                    let gridProperties: Grid
                }
                struct Data: Encodable {
                    struct Row: Encodable {
                        struct Cell: Encodable {
                            struct Value: Encodable { let stringValue: String }
                            let userEnteredValue: Value
                        }
                        let values: [Cell]
                    }
                    let startRow: Int, startColumn: Int
                    let rowData: [Row]
                }
                let properties: P
                let data: [Data]
            }
            let properties: Properties
            let sheets: [Sheet]
        }
        let body = Body(properties: .init(title: title), sheets: [.init(
            properties: .init(title: tab, gridProperties: .init(frozenRowCount: 1)),
            data: [.init(startRow: 0, startColumn: 0, rowData: [
                .init(values: header.map { .init(userEnteredValue: .init(stringValue: $0)) })
            ])]
        )])
        struct Made: Decodable { let spreadsheetId: String }
        let data = try await send(url: url, method: "POST", body: body)
        return try JSONDecoder().decode(Made.self, from: data).spreadsheetId
    }

    /// Several rows after the last row in use, in one write — `append`'s
    /// explicit, A-anchored range for a block. Returns the first row.
    @discardableResult
    func appendRows(sheetId: String, tab: String, rows: [[String]]) async throws -> Int? {
        guard !rows.isEmpty else { return nil }
        let width = rows.map(\.count).max() ?? 1
        let lastColumn = TeamSheet.columnLetter(max(width, 1) - 1)
        for _ in 0..<4 {
            let existing = try await read(sheetId: sheetId, range: tab)
            let first = max(existing.count, 1) + 1
            let last = first + rows.count - 1
            let range = "\(tab)!A\(first):\(lastColumn)\(last)"
            let occupant = try await read(sheetId: sheetId, range: range)
            let taken = occupant.contains { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
            guard !taken else { continue }
            try await batchWrite(sheetId: sheetId, updates: [(range, rows)])
            return first
        }
        throw SheetsError.badRange("\(tab): no free rows after several tries")
    }

    /// Each tab's id, size, frozen rows and existing colour rules, plus the
    /// header row of every tab SheetTidy knows — what it needs to decide
    /// what to change and what is already there.
    func tidyTabs(sheetId: String) async throws -> [SheetTidy.Tab] {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange("tidy") }
        comps.path = trimmedRoot(comps.path) + "/\(sheetId)"
        comps.queryItems = [.init(
            name: "fields",
            value: "sheets(properties(sheetId,title,gridProperties(frozenRowCount,columnCount)),conditionalFormats(booleanRule(condition(values(userEnteredValue)))))")]
        guard let url = comps.url else { throw SheetsError.badRange("tidy") }

        struct Spreadsheet: Decodable {
            struct Sheet: Decodable {
                struct Properties: Decodable {
                    struct Grid: Decodable { let frozenRowCount: Int?; let columnCount: Int? }
                    let sheetId: Int
                    let title: String
                    let gridProperties: Grid?
                }
                struct Format: Decodable {
                    struct Rule: Decodable {
                        struct Condition: Decodable {
                            struct Value: Decodable { let userEnteredValue: String? }
                            let values: [Value]?
                        }
                        let condition: Condition?
                    }
                    let booleanRule: Rule?
                }
                let properties: Properties
                let conditionalFormats: [Format]?
            }
            let sheets: [Sheet]?
        }
        let data = try await send(url: url, method: "GET", body: Optional<String>.none)
        let decoded = try JSONDecoder().decode(Spreadsheet.self, from: data)

        var tabs: [SheetTidy.Tab] = []
        for sheet in decoded.sheets ?? [] where SheetTidy.knownTabs.contains(sheet.properties.title) {
            let raw = (try? await read(sheetId: sheetId, range: sheet.properties.title)) ?? []
            let headerRow = TeamSheet.headerIndex(raw, tab: sheet.properties.title) ?? 0
            let header = raw.indices.contains(headerRow) ? raw[headerRow] : []
            let formulas = (sheet.conditionalFormats ?? []).flatMap {
                ($0.booleanRule?.condition?.values ?? []).compactMap(\.userEnteredValue)
            }
            tabs.append(SheetTidy.Tab(
                gid: sheet.properties.sheetId,
                title: sheet.properties.title,
                header: header,
                headerRow: headerRow,
                columnCount: sheet.properties.gridProperties?.columnCount ?? header.count,
                frozenRows: sheet.properties.gridProperties?.frozenRowCount ?? 0,
                existingFormulas: Set(formulas)))
        }
        return tabs
    }

    /// Formatting-only batchUpdate. The requests are built by SheetTidy as
    /// JSON objects, since they are a mix of shapes Codable would need a
    /// type apiece for.
    func formatUpdate(sheetId: String, requests: [[String: Any]]) async throws {
        guard !requests.isEmpty else { return }
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange("tidy") }
        comps.path = trimmedRoot(comps.path) + "/\(sheetId):batchUpdate"
        guard let url = comps.url else { throw SheetsError.badRange("tidy") }
        let body = try JSONSerialization.data(withJSONObject: ["requests": requests])
        _ = try await send(url: url, method: "POST", rawBody: body)
    }

    /// Several ranges in one request.
    ///
    /// Pushing a 콘티 rewrites one row per song, and doing that as separate
    /// PUTs would be a dozen round trips and a dozen chances to leave the
    /// sheet half-written.
    func batchWrite(sheetId: String, updates: [(range: String, rows: [[String]])]) async throws {
        guard !updates.isEmpty else { return }
        struct ValueRange: Encodable { let range: String; let values: [[String]] }
        struct Body: Encodable {
            let valueInputOption: String
            let data: [ValueRange]
        }
        // Built the same way as the others for consistency. This one was
        // never broken: it never ran its path through addingPercentEncoding
        // first, and that double pass — encode the colon to %3A, then encode
        // that percent sign to %25 — is what produced %253A on the writes.
        // The ranges here travel in the JSON body and need no encoding.
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { throw SheetsError.badRange("batchUpdate") }
        comps.path = trimmedRoot(comps.path) + "/\(sheetId)/values:batchUpdate"
        guard let url = comps.url else { throw SheetsError.badRange("batchUpdate") }
        _ = try await send(
            url: url,
            method: "POST",
            body: Body(
                valueInputOption: "USER_ENTERED",
                data: updates.map { ValueRange(range: $0.range, values: $0.rows) }
            )
        )
    }

    // MARK: - Transport

    private func send<B: Encodable>(url: URL, method: String, body: B?) async throws -> Data {
        try await send(url: url, method: method,
                       rawBody: body.flatMap { try? JSONEncoder().encode($0) })
    }

    private func send(url: URL, method: String, rawBody: Data?) async throws -> Data {
        var req: URLRequest
        if let apiKey {
            guard method == "GET" else { throw SheetsError.needsAccount }
            // The key is restricted to this bundle id; the restriction is
            // checked on a header the client sends itself (as YouTubeAPIClient).
            guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw SheetsError.badRange("key") }
            comps.queryItems = (comps.queryItems ?? []) + [URLQueryItem(name: "key", value: apiKey)]
            guard let keyed = comps.url else { throw SheetsError.badRange("key") }
            req = URLRequest(url: keyed)
            if let bundleId = Bundle.main.bundleIdentifier {
                req.setValue(bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
            }
        } else {
            let token: String
            do { token = try await tokenProvider() }
            catch { throw SheetsError.notSignedIn }
            req = URLRequest(url: url)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let rawBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = rawBody
        }

        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch { throw SheetsError.transport(error) }

        guard let http = response as? HTTPURLResponse else {
            throw SheetsError.transport(URLError(.badServerResponse))
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(SheetsFailure.self, from: data))?
                .error?.message
            throw SheetsError.http(http.statusCode, message)
        }
        return data
    }
}


/// Google's error envelope, hoisted out of the generic send so it can be a
/// type at all — Swift does not allow a nested type in a generic function.
private struct SheetsFailure: Decodable {
    struct Inner: Decodable { let message: String? }
    let error: Inner?
}



// MARK: - Playlist ids

/// A YouTube playlist id out of whatever a leader pasted into the cell.
enum YouTubePlaylistID {
    static func from(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // A bare id: PL…, UU…, LL…, FL…, OLAK5uy_…
        if !text.contains("/"), !text.contains(" ") { return text }
        guard let range = text.range(of: "[?&]list=([A-Za-z0-9_-]+)",
                                     options: .regularExpression) else { return nil }
        return String(text[range].drop(while: { $0 != "=" }).dropFirst())
    }

    static func url(_ id: String) -> URL? {
        URL(string: "https://www.youtube.com/playlist?list=\(id)")
    }
}
