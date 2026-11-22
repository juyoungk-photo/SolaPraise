//
//  SheetAudit.swift
//  SolaPraise
//
//  워크플로 점검: is the team's setup in a state where things will work?
//
//  WHY THIS EXISTS: every serious bug in 예배 준비 so far was silent. Songs
//  written two columns right vanished from the 콘티. One video went in seven
//  times because nothing said the first add had worked. Membership was
//  judged by the YouTube account while answers were filed under the church
//  account. A failed church-sheet read looked like an empty week. None of
//  them threw; each looked like "no data yet" until the user noticed.
//
//  This turns those failure SHAPES into checks that run on every load, so
//  the next one is reported by the app rather than found on a Sunday. It
//  reads only what the app has already loaded and writes nothing.
//
//  Pure Foundation over raw rows, so it runs the same in the app and in
//  Tools/check-sheet-audit.swift, which holds a fixture for every case.
//  WHEN A NEW KIND OF BUG IS FOUND, ADD ITS SHAPE HERE AND A FIXTURE THERE.
//

import Foundation

enum SheetAudit {

    enum Severity: Int, Comparable {
        case ok, note, warning, problem
        static func < (l: Severity, r: Severity) -> Bool { l.rawValue < r.rawValue }
    }

    /// What can be done about a finding from inside the app.
    enum Fix: Equatable {
        case repairShiftedRows
        case repairDuplicates
        case tidySongTitles
        case connectChurchAccount
        case signInMain
    }

    struct Finding: Identifiable, Equatable {
        /// Stable, so a test can ask for a check by name.
        let id: String
        let severity: Severity
        let area: String
        let title: String
        var detail: String = ""
        var fix: Fix? = nil
    }

    /// Who is signed in as what. See the accounts memory: the YouTube
    /// sign-in and the church account are different people as far as the
    /// sheet is concerned, and checks must use the one that ACTS.
    struct Accounts: Equatable {
        var mainEmail: String?
        var mainHasYouTube = false
        var churchEmail: String?
        var churchSheetConfigured = false
        var churchSheetProblem: String?
        /// The Signup 계정 last chosen or found (ActingAccount.remembered).
        var remembered: ActingAccount?

        /// Whoever writes answers and attachments: the sign-in whose address
        /// is on the roster (ActingAccount). TeamStore.actingEmail.
        func acting(roster: Set<String>) -> String? {
            switch ActingAccount.choose(main: mainEmail, archive: churchEmail, roster: roster, remembered: remembered) {
            case .archive: return churchEmail
            case .main: return mainEmail
            case nil: return nil
            }
        }
    }

    struct Contis: Equatable {
        struct File: Equatable {
            let id: String
            let name: String
            /// The service day it is for, 「2026-11-01」.
            let day: String
        }
        var records = ContiManifest.Records()
        var manifests: [String: ContiManifest] = [:]
        /// The 콘티 folder's files and every Attachments row.
        var files: [File] = []
    }

    struct Input {
        var schedule: [[String]]?
        var songs: [[String]]?
        var signups: [[String]]?
        var members: [[String]]?
        var plan: [[String]]?
        /// The Attachments tab, when there is one.
        var attachments: [[String]]? = nil
        /// The 응답 tab, when there is one (AvailabilityGrid).
        var grid: [[String]]? = nil
        /// The sheet's tabs, when known.
        var titles: [String]? = nil
        var accounts = Accounts()
        /// What the app knows of 콘티s: the 교정 tab's records, the 콘티s
        /// put up that were read, and the files a 콘티 may be. Nil from
        /// outside the app.
        var contis: Contis? = nil
        /// False for a read from outside the app (Tools/audit-live-sheet),
        /// which has no sign-in to judge.
        var checksAccounts = true
        var today = Date()
    }

    static func run(_ input: Input) -> [Finding] {
        var out: [Finding] = []
        let roster = rosterEmails(input.members)
        if input.checksAccounts { out += accounts(input.accounts, roster: roster) }
        out += structure(input)
        if let songs = input.songs {
            out += songsTab(songs)
            out += songTitles(songs, attachments: input.attachments)
        }
        if let schedule = input.schedule { out += scheduleTab(schedule, today: input.today) }
        if let signups = input.signups { out += signupsTab(signups, roster: roster) }
        if let members = input.members { out += membersTab(members, grid: input.grid != nil) }
        if let grid = input.grid { out += gridTab(grid, schedule: input.schedule, members: input.members, today: input.today) }
        if let plan = input.plan, plan.count > 1 {
            out += undatedRows(plan, tab: "Plan", id: "plan.undated")
            out += planSameSongTwice(plan)
        }
        if let contis = input.contis {
            out += contiDrift(contis, songs: input.songs, plan: input.plan, today: input.today)
        }
        if let plan = input.plan, let songs = input.songs { out += songsHiddenByPlan(songs: songs, plan: plan, today: input.today) }
        if let songs = input.songs {
            out += unconfirmedPast(songs, tab: "Songs", titles: ["title", "곡", "곡명", "찬양"], today: input.today)
        }
        if let plan = input.plan {
            out += unconfirmedPast(plan, tab: "Plan", titles: ["title", "내용", "순서"], today: input.today)
        }
        if let contis = input.contis { out += contiChecks(contis, today: input.today) }
        return out.sorted { $0.severity != $1.severity ? $0.severity > $1.severity : $0.id < $1.id }
    }

    /// Problems and warnings — what the pinned line counts.
    static func needsAttention(_ findings: [Finding]) -> [Finding] {
        findings.filter { $0.severity >= .warning }
    }

    // MARK: - Accounts

    private static func accounts(_ a: Accounts, roster: Set<String>) -> [Finding] {
        var out: [Finding] = []
        let area = "계정"

        if a.mainEmail == nil {
            out.append(.init(id: "account.noMain", severity: .warning, area: area,
                             title: "YouTube 계정으로 로그인되어 있지 않습니다",
                             detail: "재생목록 만들기와 내 재생목록은 로그인해야 쓸 수 있습니다.",
                             fix: .signInMain))
        } else if !a.mainHasYouTube {
            out.append(.init(id: "account.noYouTubeScope", severity: .warning, area: area,
                             title: "YouTube 권한이 없습니다",
                             detail: "로그인은 되어 있지만 YouTube 권한이 빠져 있어 재생목록을 만들 수 없습니다.",
                             fix: .signInMain))
        }

        guard let acting = a.acting(roster: roster)?.lowercased() else {
            out.append(.init(id: "account.noActing", severity: .problem, area: area,
                             title: "응답할 계정이 없습니다",
                             detail: "Members 탭에 적힌 계정으로 로그인해야 응답·첨부를 할 수 있습니다.",
                             fix: .signInMain))
            return out
        }

        if roster.isEmpty {
            out.append(.init(id: "account.noRoster", severity: .note, area: area,
                             title: "Members 탭이 없어 명단 확인을 건너뜁니다"))
        } else if roster.contains(acting) {
            out.append(.init(id: "account.actingListed", severity: .ok, area: area,
                             title: "응답 계정이 명단에 있습니다",
                             detail: "\(acting) 로 응답·첨부가 기록됩니다."))
        } else if a.churchEmail == nil,
                  let main = a.mainEmail?.lowercased(), !roster.contains(main) {
            // The exact mismatch this app has shipped before: the sign-in's
            // address is not the one on the roster, and the account that IS
            // on it was never connected.
            out.append(.init(id: "account.connectChurch", severity: .problem, area: area,
                             title: "명단에 없는 계정으로 응답하고 있습니다",
                             detail: "\(main) 은 Members 탭에 없습니다. 명단에 적힌 계정을 연결하거나, 설정 › 응답 계정에서 이 주소를 명단에 올리세요.",
                             fix: .connectChurchAccount))
        } else {
            out.append(.init(id: "account.actingNotListed", severity: .problem, area: area,
                             title: "응답 계정이 명단에 없습니다",
                             detail: "\(acting) 로 기록되는 응답은 명단의 누구와도 이어지지 않아, 그 사람은 계속 미응답으로 보입니다."))
        }

        if a.churchSheetConfigured, let problem = a.churchSheetProblem {
            out.append(.init(id: "account.churchSheet", severity: .warning, area: area,
                             title: "교회 정보 시트를 읽지 못했습니다", detail: problem,
                             fix: a.churchEmail == nil ? .connectChurchAccount : nil))
        }
        return out
    }

    // MARK: - Structure

    private static func structure(_ input: Input) -> [Finding] {
        var out: [Finding] = []
        var required: [(String, [[String]]?, [[String]])] = [
            ("Schedule", input.schedule, [["date", "날짜"]]),
            ("Songs", input.songs, [["date", "날짜"], ["title", "곡", "곡명", "찬양"]]),
        ]
        // Answers come from the 응답 tab when the sheet has one; Signups is
        // then history, and its absence is no fault. Without either, there
        // is nowhere to answer.
        if input.grid == nil {
            required.append(("Signups", input.signups, [["date", "날짜"], ["role", "파트", "역할"],
                                                        ["memberemail", "email", "이메일"], ["status", "상태", "응답"]]))
        }
        for (tab, rows, headers) in required {
            guard let rows, let header = rows.first else {
                out.append(.init(id: "structure.missing.\(tab)", severity: .problem, area: "시트 구조",
                                 title: "\(tab) 탭이 없거나 비어 있습니다"))
                continue
            }
            let missing = headers.filter { TeamSheet.column(header, $0) == nil }.map { $0[0] }
            if !missing.isEmpty {
                // The parsers fall back to fixed positions, which is right
                // only for a sheet laid out exactly as the template was.
                out.append(.init(id: "structure.header.\(tab)", severity: .warning, area: "시트 구조",
                                 title: "\(tab) 탭에서 열 이름을 찾지 못했습니다",
                                 detail: "\(missing.joined(separator: ", ")) — 기본 위치로 읽고 있어, 열 순서가 다르면 엉뚱한 칸을 읽습니다."))
            }
        }
        // Copies Sheets leaves when two devices add one tab at once, and a
        // Signups tab nobody reads: places a member with only the sheet may
        // write into, for nothing (RecordTabs, 「앱 기록 탭 정리」).
        if let titles = input.titles {
            let copies = titles.filter(RecordTabs.isConflictCopy)
            if !copies.isEmpty {
                out.append(.init(id: "structure.conflictCopy", severity: .warning, area: "시트 구조",
                                 title: "같은 탭의 사본이 있습니다: " + copies.joined(separator: ", "),
                                 detail: "두 기기가 한 탭을 동시에 만들 때 생깁니다. 앱은 읽지 않습니다 — 「앱 기록 탭 정리」에서 지울 수 있습니다."))
            }
            if input.grid != nil, titles.contains(TeamSheet.signupsTab) {
                out.append(.init(id: "structure.retiredSignups", severity: .note, area: "시트 구조",
                                 title: "Signups 탭은 더 읽지 않습니다",
                                 detail: "응답은 「응답」 탭에서 읽습니다. Signups에 적은 응답은 앱에 보이지 않습니다 — 「앱 기록 탭 정리」에서 지울 수 있습니다."))
            }
        }
        // Attachments is optional — created on the first upload — but a tab
        // of that name whose header cannot be found makes every upload fail.
        if let rows = input.attachments,
           rows.contains(where: { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }),
           TeamSheet.headerIndex(rows, tab: TeamSheet.attachmentsTab) == nil {
            out.append(.init(id: "structure.header.Attachments", severity: .problem, area: "시트 구조",
                             title: "Attachments 탭의 머리글을 찾을 수 없습니다",
                             detail: "Date · Song · Name · FileId · URL 머리글이 맨 위 15줄 안에 있어야 악보를 첨부할 수 있습니다."))
        }
        return out
    }

    // MARK: - Songs

    /// Songs entered under a video's title — 「[4k] 곡 (Solo. 이름) - 팀 |
    /// ep.3」 — and the charts filed under it. Not wrong, so only a note;
    /// but the 콘티 reads as a list of uploads. See SongTitleTidy.
    private static func songTitles(_ songs: [[String]], attachments: [[String]]?) -> [Finding] {
        let plan = SongTitleTidy.plan(songs: songs, attachments: attachments)
        let files = Set(plan.attachments.map(\.row)).count
        guard plan.titles > 0 || files > 0 else { return [] }
        var detail = "Title에는 곡 제목만 남기고, 팀·앨범·연도는 「참고버전」 열로 옮깁니다."
        if files > 0 { detail += " 첨부 \(files)개의 곡 이름과 파일 이름도 맞춥니다." }
        if let header = songs.first, let layout = SongTitleTidy.layout(header: header) {
            detail += layout.move != nil
                ? " Key·Transpose를 Title 바로 옆으로 옮기고 참고버전 열을 더합니다."
                : " 참고버전 열을 더합니다."
        }
        return [.init(id: "songs.videoTitles", severity: .note, area: "Songs 탭",
                      title: plan.titles > 0 ? "영상 제목이 그대로인 곡 \(plan.titles)개" : "영상 제목이 그대로인 첨부 \(files)개",
                      detail: detail, fix: .tidySongTitles)]
    }

    private static func songsTab(_ rows: [[String]]) -> [Finding] {
        var out: [Finding] = []
        let area = "Songs 탭"

        let shifted = TeamSheet.shiftedRows(in: rows)
        if !shifted.isEmpty {
            out.append(.init(id: "songs.shifted", severity: .problem, area: area,
                             title: "칸이 밀린 줄 \(shifted.count)개",
                             detail: "\(list(shifted.map(\.row)))번 줄은 콘티에 보이지 않습니다.",
                             fix: .repairShiftedRows))
        }

        let duplicates = TeamSheet.duplicateSongRows(in: rows)
        if !duplicates.isEmpty {
            out.append(.init(id: "songs.duplicates", severity: .warning, area: area,
                             title: "같은 곡이 두 번 이상 들어간 줄 \(duplicates.rows.count)개",
                             detail: "\(list(duplicates.rows))번 줄.",
                             fix: .repairDuplicates))
        }
        // The same song again under another video — not a copy the
        // tidy-up may delete, as a second version can be meant; said so
        // the leader looks (audit 2026-11-20).
        if let header = rows.first, let titleColumn = TeamSheet.column(header, ["title", "곡", "곡명", "찬양"]) {
            let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
            let copies = Set(duplicates.rows)
            let lines = rows.enumerated().compactMap { offset, cells -> (row: Int, day: Date, title: String)? in
                guard offset > 0, !copies.contains(offset + 1), let day = TeamSheet.day(cell(cells, dateColumn)) else { return nil }
                let title = cell(cells, titleColumn)
                return title.isEmpty ? nil : (offset + 1, day, title)
            }
            let twice = sameSongTwice(lines)
            if !twice.isEmpty {
                out.append(.init(id: "songs.sameSongTwice", severity: .warning, area: area,
                                 title: "한 예배에 같은 곡이 두 번 \(twice.count)곳",
                                 detail: twice.prefix(4).joined(separator: ", ") + " — 다른 영상으로 두 번 들어갔습니다. 하나를 지우거나, 일부러 두 번 부르면 그대로 두세요."))
            }
        }

        out += undatedRows(rows, tab: "Songs", id: "songs.undated", ignoringShifted: shifted.map(\.row))

        // A header the app cannot read by name: renamed to 「YouTubeURL
        // (참고용)」, the video column was no column — every song read
        // without its video, and the 헌신 찬양 written with no title.
        if let header = rows.first, !header.isEmpty {
            let missing = [("Title", ["title", "곡", "곡명", "찬양"]),
                           ("YouTubeURL", ["youtubeurl", "url", "link", "링크", "영상"])]
                .filter { TeamSheet.column(header, $0.1) == nil }.map(\.0)
            if !missing.isEmpty {
                out.append(.init(id: "songs.missingColumn", severity: .problem, area: area,
                                 title: "머리줄에서 찾지 못한 열: " + missing.joined(separator: ", "),
                                 detail: "1번 줄의 열 이름을 \(missing.joined(separator: "·"))(으)로 두세요. 그때까지 앱은 곡의 제목이나 영상을 읽고 쓰지 못합니다."))
            }
            // A line with its date and something on it, and no song.
            if let titleColumn = TeamSheet.column(header, ["title", "곡", "곡명", "찬양"]) {
                let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
                let untitled = rows.enumerated().compactMap { offset, cells -> Int? in
                    guard offset > 0, TeamSheet.day(cell(cells, dateColumn)) != nil,
                          cell(cells, titleColumn).isEmpty else { return nil }
                    let rest = cells.indices.filter { $0 != titleColumn && $0 != dateColumn }
                    return rest.contains { !cell(cells, $0).isEmpty } ? offset + 1 : nil
                }
                if !untitled.isEmpty {
                    out.append(.init(id: "songs.untitled", severity: .warning, area: area,
                                     title: "곡 이름이 빈 줄 \(untitled.count)개",
                                     detail: "\(list(untitled))번 줄은 콘티에 보이지 않습니다. 곡 이름을 적거나 줄을 지우세요."))
                }
            }
        }

        // Two songs claiming one place in the order: the 콘티 shows them,
        // but which plays first is a coin toss.
        if let header = rows.first {
            let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
            let orderColumn = TeamSheet.column(header, ["order", "순서", "#"]) ?? 1
            var seen: [String: Int] = [:]
            var clashes: [String] = []
            for (offset, cells) in rows.enumerated() where offset > 0 {
                guard let date = TeamSheet.day(cell(cells, dateColumn)),
                      let order = Int(cell(cells, orderColumn)) else { continue }
                let key = TeamSheet.dateFormatter.string(from: date) + "#\(order)"
                if let first = seen[key] { clashes.append("\(first)·\(offset + 1)") }
                else { seen[key] = offset + 1 }
            }
            if !clashes.isEmpty {
                out.append(.init(id: "songs.orderClash", severity: .warning, area: area,
                                 title: "순서 번호가 겹치는 곡 \(clashes.count)쌍",
                                 detail: "\(clashes.prefix(6).joined(separator: ", "))번 줄. 예배 준비의 「순서 바꾸기」로 다시 매기세요."))
            }
        }

        // Blank lines between songs are harmless to this version, and were
        // the precondition for the column drift in older ones: Google's
        // append guessed the table from them. Worth knowing while any older
        // build may still be installed somewhere.
        let blanks = blankRowsBetweenData(rows)
        if !blanks.isEmpty {
            out.append(.init(id: "songs.blankRows", severity: .note, area: area,
                             title: "중간에 빈 줄 \(blanks.count)개",
                             detail: "\(list(blanks))번 줄. 이 버전에는 문제가 없지만, 예전 버전 앱이 남아 있다면 그 앱의 추가가 칸이 밀릴 수 있습니다."))
        }

        if out.isEmpty {
            out.append(.init(id: "songs.ok", severity: .ok, area: area,
                             title: "칸 밀림·중복·날짜 문제 없음"))
        }
        return out
    }

    // MARK: - Schedule

    private static func scheduleTab(_ rows: [[String]], today: Date) -> [Finding] {
        var out = undatedRows(rows, tab: "Schedule", id: "schedule.undated")
        guard let header = rows.first else { return out }
        let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
        let titleColumn = TeamSheet.column(header, ["title", "service", "구분", "type", "예배", "행사", "예배명"])

        var seen: [String: Int] = [:]
        var repeats: [Int] = []
        var upcoming = 0
        let start = Calendar.current.startOfDay(for: today)
        for (offset, cells) in rows.enumerated() where offset > 0 {
            guard let date = TeamSheet.day(cell(cells, dateColumn)) else { continue }
            if date >= start { upcoming += 1 }
            let key = TeamSheet.dateFormatter.string(from: date) + "|" + cell(cells, titleColumn).lowercased()
            if seen[key] != nil { repeats.append(offset + 1) } else { seen[key] = offset + 1 }
        }
        // A service at 12:30 AM: a time typed as 12:30, which Sheets reads
        // as half past midnight. Every service on the live sheet said so,
        // and the 순서's clock started from it.
        if let timeColumn = TeamSheet.column(header, ["time", "시간"]) {
            let night = rows.enumerated().filter { offset, cells in
                guard offset > 0, TeamSheet.day(cell(cells, dateColumn)) != nil,
                      let time = TeamSheet.timeFormatter.date(from: cell(cells, timeColumn)) else { return false }
                return Calendar.current.component(.hour, from: time) < 5
            }.map { $0.offset + 1 }
            if !night.isEmpty {
                out.append(.init(id: "schedule.nightTime", severity: .warning, area: "Schedule 탭",
                                 title: "예배 시간이 한밤중으로 적혀 있습니다",
                                 detail: "\(list(night))번 줄. 「12:30 AM」은 자정 30분입니다 — 낮 12시 30분이면 12:30 PM, 오전 11시 30분이면 11:30 AM으로 고쳐 주세요. 예배 순서의 시각이 이 시간에서 시작합니다."))
            }
        }
        if !repeats.isEmpty {
            out.append(.init(id: "schedule.repeats", severity: .warning, area: "Schedule 탭",
                             title: "같은 날 같은 예배가 두 줄",
                             detail: "\(list(repeats))번 줄. 앱은 한 줄만 보여 주고 다른 줄의 배정은 보이지 않습니다."))
        }
        if upcoming == 0 {
            out.append(.init(id: "schedule.noUpcoming", severity: .note, area: "Schedule 탭",
                             title: "앞으로 예정된 예배가 없습니다",
                             detail: "Schedule 탭에 다음 날짜들을 추가하세요."))
        } else if out.isEmpty {
            out.append(.init(id: "schedule.ok", severity: .ok, area: "Schedule 탭",
                             title: "예정된 예배 \(upcoming)개"))
        }
        return out
    }

    // MARK: - Signups

    private static func signupsTab(_ rows: [[String]], roster: Set<String>) -> [Finding] {
        var out: [Finding] = []
        guard let header = rows.first else { return out }
        let area = "Signups 탭"
        let date = TeamSheet.column(header, ["date", "날짜"]) ?? 0
        let role = TeamSheet.column(header, ["role", "파트", "역할"]) ?? 1
        let email = TeamSheet.column(header, ["memberemail", "email", "이메일"]) ?? 2
        let status = TeamSheet.column(header, ["status", "상태", "응답"]) ?? 4

        var unknownWords: [String: [Int]] = [:]
        var strangers: [String: Int] = [:]
        var seen: Set<String> = []
        var repeats: [Int] = []
        for (offset, cells) in rows.enumerated() where offset > 0 {
            guard let day = TeamSheet.day(cell(cells, date)) else { continue }
            let word = cell(cells, status)
            if TeamSheet.signupStatus(word) == nil { unknownWords[word, default: []].append(offset + 1) }
            let address = cell(cells, email).lowercased()
            if !roster.isEmpty, !address.isEmpty, !roster.contains(address) {
                strangers[address, default: 0] += 1
            }
            let key = TeamSheet.dateFormatter.string(from: day) + "|" + cell(cells, role).lowercased() + "|" + address
            if !seen.insert(key).inserted { repeats.append(offset + 1) }
        }

        if !unknownWords.isEmpty {
            let words = unknownWords.keys.sorted().map { "「\($0)」" }.joined(separator: ", ")
            out.append(.init(id: "signups.unknownStatus", severity: .warning, area: area,
                             title: "앱이 모르는 응답 \(unknownWords.values.map(\.count).reduce(0, +))개",
                             detail: "\(words) 은 가능으로 읽힙니다. 가능·미정·어려움·자리비움 중 하나로 고치세요."))
        }
        if !strangers.isEmpty {
            out.append(.init(id: "signups.notOnRoster", severity: .warning, area: area,
                             title: "명단에 없는 주소의 응답 \(strangers.values.reduce(0, +))개",
                             detail: "\(strangers.keys.sorted().joined(separator: ", ")) — 명단의 다른 주소로 로그인한 사람의 응답일 가능성이 큽니다. 그 사람은 미응답으로 보입니다."))
        }
        if !repeats.isEmpty {
            out.append(.init(id: "signups.repeats", severity: .warning, area: area,
                             title: "같은 사람·같은 파트 응답이 여러 줄",
                             detail: "\(list(repeats))번 줄. 앱은 그중 하나만 읽습니다."))
        }
        if out.isEmpty {
            out.append(.init(id: "signups.ok", severity: .ok, area: area, title: "응답 기록 이상 없음"))
        }
        return out
    }

    // MARK: - Members

    // MARK: - 응답

    /// The 응답 tab as a member with only the sheet meets it: a column to
    /// answer in, a row for every service coming, and words the app reads.
    /// Each failure is silent — an answer under a misspelt name is nobody's,
    /// a service without a row cannot be answered at all.
    private static func gridTab(_ rows: [[String]], schedule: [[String]]?, members: [[String]]?,
                                today: Date) -> [Finding] {
        var out: [Finding] = []
        let area = "응답 탭"
        guard let header = rows.first, let layout = AvailabilityGrid.Layout(header: header) else {
            return [.init(id: "grid.noDate", severity: .problem, area: area,
                          title: "첫 줄에 「날짜」 열이 없습니다",
                          detail: "앱이 응답을 읽지 못합니다. 첫 줄을 「예배 · 날짜 · 이름들」로 두세요.")]
        }
        // The roster's names: active ones need a column; any name is a
        // known one.
        var active: [String] = [], known = Set<String>()
        if let members, let top = members.first {
            let name = TeamSheet.column(top, ["name", "이름"]) ?? 1
            let flag = TeamSheet.column(top, ["active", "사용", "활성"])
            for cells in members.dropFirst() {
                let who = cell(cells, name)
                guard !who.isEmpty else { continue }
                known.insert(who)
                if !["false", "no", "n", "0"].contains(cell(cells, flag).lowercased()) { active.append(who) }
            }
        }
        let columns = layout.members.map(\.name)
        let strangers = members == nil ? [] : columns.filter { !known.contains($0) }
        if !strangers.isEmpty {
            out.append(.init(id: "grid.unknownName", severity: .warning, area: area,
                             title: "Members 탭에 없는 이름의 열",
                             detail: "\(strangers.joined(separator: ", ")) — 이름이 Members 탭과 다르면 그 사람은 응답해도 미응답으로 보입니다. 두 탭의 이름을 똑같이 맞춰 주세요."))
        }
        let missing = active.filter { !columns.contains($0) }
        if !missing.isEmpty {
            out.append(.init(id: "grid.missingMember", severity: .warning, area: area,
                             title: "응답할 열이 없는 멤버 \(missing.count)명",
                             detail: "\(missing.joined(separator: ", ")) — 시트에서 응답할 곳이 없습니다. 위의 「응답 탭 정리」로 열을 더하세요."))
        }
        var unknown: [String] = []
        for (offset, cells) in rows.enumerated() where offset > 0 {
            for member in layout.members {
                let word = cell(cells, member.column)
                if !word.isEmpty, TeamSheet.statusWords[word.lowercased()] == nil {
                    unknown.append("\(TeamSheet.columnLetter(member.column))\(offset + 1) 「\(word)」")
                }
            }
        }
        if !unknown.isEmpty {
            out.append(.init(id: "grid.unknownWord", severity: .warning, area: area,
                             title: "앱이 모르는 응답 \(unknown.count)개",
                             detail: unknown.prefix(6).joined(separator: ", ") + " — 가능 · 미정 · 어려움 · 자리비움 중 하나로 고쳐 주세요. 이 칸은 응답으로 세지 않습니다."))
        }
        // Services coming that have no row.
        var noRow: [String] = []
        if let schedule, let top = schedule.first {
            let date = TeamSheet.column(top, ["date", "날짜"]) ?? 0
            let title = TeamSheet.column(top, ["title", "service", "구분", "type", "예배", "행사", "예배명"])
            let start = Calendar.current.startOfDay(for: today)
            let coming = schedule.dropFirst().compactMap { cells -> (day: Date, title: String)? in
                guard let day = TeamSheet.day(cell(cells, date)), day >= start else { return nil }
                return (day, cell(cells, title))
            }
            noRow = AvailabilityGrid.missingServices(coming, in: rows, from: start)
                .map { TeamSheet.dateFormatter.string(from: $0.day) }
            if !noRow.isEmpty {
                out.append(.init(id: "grid.missingService", severity: .warning, area: area,
                                 title: "응답할 줄이 없는 예정 예배 \(noRow.count)개",
                                 detail: noRow.prefix(6).joined(separator: ", ") + " — 시트에서는 이 날짜에 응답할 수 없습니다. 위의 「응답 탭 정리」로 줄을 더하세요."))
            }
        }
        if out.isEmpty {
            out.append(.init(id: "grid.ok", severity: .ok, area: area,
                             title: "멤버 \(columns.count)명이 시트에서 바로 응답할 수 있습니다"))
        }
        return out
    }

    private static func membersTab(_ rows: [[String]], grid: Bool = false) -> [Finding] {
        var out: [Finding] = []
        guard let header = rows.first else { return out }
        let email = TeamSheet.column(header, ["email", "이메일", "메일"]) ?? 0
        var seen: Set<String> = []
        var repeats: [String] = []
        var malformed: [Int] = []
        var missing: [Int] = []
        for (offset, cells) in rows.enumerated() where offset > 0 {
            guard cells.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { continue }
            let address = cell(cells, email).lowercased()
            if address.isEmpty { missing.append(offset + 1); continue }
            if !address.contains("@") || address.contains(" ") { malformed.append(offset + 1) }
            if !seen.insert(address).inserted { repeats.append(address) }
        }
        if !malformed.isEmpty {
            out.append(.init(id: "members.malformed", severity: .warning, area: "Members 탭",
                             title: "주소 형식이 아닌 칸 \(malformed.count)개",
                             detail: "\(list(malformed))번 줄. 이 사람은 로그인해도 명단에 없는 것으로 나옵니다."))
        }
        if !repeats.isEmpty {
            out.append(.init(id: "members.repeats", severity: .note, area: "Members 탭",
                             title: "같은 주소가 두 번", detail: repeats.joined(separator: ", ")))
        }
        if !missing.isEmpty {
            out.append(.init(id: "members.noEmail", severity: .note, area: "Members 탭",
                             title: "주소가 없는 사람 \(missing.count)명",
                             detail: grid
                                ? "\(list(missing))번 줄. 시트의 응답 탭에서는 응답할 수 있고, 앱으로 응답하려면 로그인하는 주소가 필요합니다."
                                : "\(list(missing))번 줄. 이 사람은 앱에서 응답할 수 없습니다."))
        }
        return out
    }

    // MARK: - Shared pieces

    /// Rows with content but a date no parser can read — invisible rows.
    // MARK: - Plan over Songs

    /// A day the Plan tab has rows for shows the Plan tab's order, so a song
    /// written to Songs for that day is on the sheet and nowhere in the app.
    /// 「콘티에 추가」 wrote there and said it had added the song.
    private static func songsHiddenByPlan(songs: [[String]], plan: [[String]], today: Date) -> [Finding] {
        guard let planHeader = plan.first, let songHeader = songs.first,
              TeamSheet.column(planHeader, ["type", "구분", "순서종류"]) != nil,
              let planTitle = TeamSheet.column(planHeader, ["title", "내용", "순서"]) else { return [] }
        let planDate = TeamSheet.column(planHeader, ["date", "날짜"]) ?? 0
        let songDate = TeamSheet.column(songHeader, ["date", "날짜"]) ?? 0
        let songTitle = TeamSheet.column(songHeader, ["title", "곡", "곡명", "찬양"]) ?? 2
        let from = today.addingTimeInterval(-7 * 86_400)
        var planned: [Date: [String]] = [:]
        for cells in plan.dropFirst() {
            guard let day = TeamSheet.day(cell(cells, planDate)) else { continue }
            planned[day, default: []].append(cell(cells, planTitle))
        }
        var hidden: [String] = []
        for (offset, cells) in songs.enumerated() where offset > 0 {
            let title = cell(cells, songTitle)
            guard !title.isEmpty, let day = TeamSheet.day(cell(cells, songDate)), day >= from,
                  let titles = planned[day], !titles.contains(where: { PlanSongTitle.sameSong($0, title) }) else { continue }
            hidden.append("\(offset + 1)번 줄 「\(PlanSongTitle.split(title).title)」")
        }
        guard !hidden.isEmpty else { return [] }
        return [.init(id: "plan.hidesSongs", severity: .warning, area: "Plan 탭",
                      title: "순서에 보이지 않는 곡 \(hidden.count)개",
                      detail: "Plan 탭에 순서가 있는 날이라 Songs 탭의 \(hidden.prefix(4).joined(separator: ", "))이 앱의 순서에 나오지 않습니다. Plan 탭에 옮겨 적어 주세요.")]
    }

    // MARK: - The same song twice

    /// 「11/23 「주의 이름」 (12·15번 줄)」 for each day a song is on twice.
    private static func sameSongTwice(_ lines: [(row: Int, day: Date, title: String)]) -> [String] {
        var out: [String] = []
        for (day, group) in Dictionary(grouping: lines, by: \.day).sorted(by: { $0.key < $1.key }) {
            var used = Set<Int>()
            for (i, line) in group.enumerated() where !used.contains(i) {
                let same = group.indices.filter { $0 > i && !used.contains($0) && PlanSongTitle.sameSong(group[$0].title, line.title) }
                guard !same.isEmpty else { continue }
                same.forEach { used.insert($0) }
                let rows = ([line.row] + same.map { group[$0].row }).map(String.init).joined(separator: "·")
                out.append("\(day.formatted(.dateTime.month(.defaultDigits).day())) 「\(PlanSongTitle.split(line.title).title)」 (\(rows)번 줄)")
            }
        }
        return out
    }

    private static func planSongLines(_ plan: [[String]]) -> [(row: Int, day: Date, title: String)] {
        guard let header = plan.first,
              let typeColumn = TeamSheet.column(header, ["type", "구분", "순서종류"]),
              let titleColumn = TeamSheet.column(header, ["title", "내용", "순서"]) else { return [] }
        let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
        let song: Set<String> = ["song", "찬양", "곡"]
        return plan.enumerated().compactMap { offset, cells in
            guard offset > 0, song.contains(cell(cells, typeColumn).lowercased()),
                  let day = TeamSheet.day(cell(cells, dateColumn)) else { return nil }
            let title = cell(cells, titleColumn)
            return title.isEmpty ? nil : (offset + 1, day, title)
        }
    }

    /// Songs still 「확인 중」 (ToConfirm) on a service already held: a
    /// 콘티 received as a PDF whose songs were never confirmed — the 순서
    /// the team sang still says it was not settled. A note, not a warning:
    /// nothing goes wrong, the record only reads unsure.
    private static func unconfirmedPast(_ rows: [[String]], tab: String, titles: [String],
                                        today: Date) -> [Finding] {
        guard let header = rows.first,
              let notesColumn = TeamSheet.column(header, ["notes", "note", "비고", "메모"]),
              let titleColumn = TeamSheet.column(header, titles) else { return [] }
        let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
        var days: Set<Date> = []
        var names: [String] = []
        for cells in rows.dropFirst() where ToConfirm.isMarked(cell(cells, notesColumn)) {
            guard let day = TeamSheet.day(cell(cells, dateColumn)), day < today else { continue }
            days.insert(day)
            names.append(cell(cells, titleColumn))
        }
        guard !names.isEmpty else { return [] }
        return [.init(id: "\(tab.lowercased()).unconfirmedPast", severity: .note, area: "\(tab) 탭",
                      title: "지난 예배에 아직 「확인 중」인 곡 \(names.count)곡 (\(days.count)번의 예배)",
                      detail: names.prefix(4).joined(separator: ", ")
                        + " — 받은 콘티로 만든 순서를 확인하지 않은 채 예배가 지났습니다. 실제로 부른 곡이면 비고의 「확인 중」을 지워 주세요.")]
    }

    private static func planSameSongTwice(_ plan: [[String]]) -> [Finding] {
        let twice = sameSongTwice(planSongLines(plan))
        guard !twice.isEmpty else { return [] }
        return [.init(id: "plan.sameSongTwice", severity: .warning, area: "Plan 탭",
                      title: "한 예배에 같은 곡이 두 번 \(twice.count)곳",
                      detail: twice.prefix(4).joined(separator: ", ") + " — 하나를 지우거나, 일부러 두 번 부르면 그대로 두세요.")]
    }

    // MARK: - 콘티 put up against the 순서 now

    /// A 콘티 put up for a coming service whose 순서 has since gained or
    /// lost songs: members' stands show the version put up, without them,
    /// and nothing told them (audit 2026-11-20). Songs only — a key on the
    /// 순서 can differ from the key the leader's stand put up on purpose.
    /// A warning within three days of the service, a note before that,
    /// while the 순서 is still being made.
    private static func contiDrift(_ c: Contis, songs: [[String]]?, plan: [[String]]?, today: Date) -> [Finding] {
        let start = Calendar.current.startOfDay(for: today)
        var planned: [Date: [String]] = [:]
        if let plan { for line in planSongLines(plan) { planned[line.day, default: []].append(line.title) } }
        var listed: [Date: [String]] = [:]
        if let songs, let header = songs.first, let titleColumn = TeamSheet.column(header, ["title", "곡", "곡명", "찬양"]) {
            let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
            for cells in songs.dropFirst() {
                guard let day = TeamSheet.day(cell(cells, dateColumn)) else { continue }
                let title = cell(cells, titleColumn)
                if !title.isEmpty { listed[day, default: []].append(title) }
            }
        }
        let scopes = Set(c.records.manifests.keys.compactMap { ContiManifest.parseFileKey($0)?.scope })
        let byDay = Dictionary(grouping: scopes, by: { String($0.prefix { $0 != "|" }) })
        var soon: [String] = [], later: [String] = []
        for (dayText, dayScopes) in byDay {
            // One service that day: the Songs and Plan tabs are by day.
            guard dayScopes.count == 1, let scope = dayScopes.first,
                  let day = TeamSheet.day(dayText), day >= start,
                  let version = c.records.versions(scope: scope).first,
                  let manifest = c.manifests[ContiManifest.fileKey(scope: scope, version: version)] else { continue }
            let now = planned[day].flatMap { $0.isEmpty ? nil : $0 } ?? listed[day] ?? []
            let put = manifest.songs.map(\.title)
            let added = now.filter { title in !put.contains { PlanSongTitle.sameSong($0, title) } }
            let dropped = put.filter { title in !now.contains { PlanSongTitle.sameSong($0, title) } }
            guard !added.isEmpty || !dropped.isEmpty else { continue }
            var what: [String] = []
            if !added.isEmpty { what.append("더해진 곡 " + added.map { "「\(PlanSongTitle.split($0).title)」" }.joined(separator: " ")) }
            if !dropped.isEmpty { what.append("빠진 곡 " + dropped.map { "「\(PlanSongTitle.split($0).title)」" }.joined(separator: " ")) }
            let line = "\(day.formatted(.dateTime.month(.defaultDigits).day())) v\(version) 뒤 " + what.joined(separator: ", ")
            let days = Calendar.current.dateComponents([.day], from: start, to: day).day ?? 0
            if days <= 3 { soon.append(line) } else { later.append(line) }
        }
        var out: [Finding] = []
        let detail = " — 멤버 앱은 올린 콘티를 보므로 바뀐 곡이 보이지 않습니다. 순서를 다 정했으면 콘티를 새 버전으로 다시 올려 주세요."
        if !soon.isEmpty {
            out.append(.init(id: "conti.drift", severity: .warning, area: "콘티",
                             title: "올린 콘티와 지금 순서가 다릅니다", detail: soon.sorted().joined(separator: "; ") + detail))
        }
        if !later.isEmpty {
            out.append(.init(id: "conti.driftLater", severity: .note, area: "콘티",
                             title: "올린 콘티 뒤에 순서가 바뀐 예배 \(later.count)개", detail: later.sorted().joined(separator: "; ") + detail))
        }
        return out
    }

    // MARK: - 콘티 put up

    /// What can go wrong once a 콘티 is put up and PDFs are made of it.
    private static func contiChecks(_ c: Contis, today: Date) -> [Finding] {
        var out: [Finding] = []
        let area = "콘티"
        func label(_ key: String) -> String {
            guard let parsed = ContiManifest.parseFileKey(key) else { return key }
            let parts = parsed.scope.split(separator: "|", maxSplits: 1).map(String.init)
            let day = TeamSheet.day(parts[0]).map { $0.formatted(.dateTime.month(.defaultDigits).day()) } ?? parts[0]
            return "\(day) \(parts.count > 1 ? parts[1] : "") v\(parsed.version)"
        }
        let recent = today.addingTimeInterval(-7 * 86_400)
        func isRecent(_ key: String) -> Bool {
            guard let scope = ContiManifest.parseFileKey(key)?.scope,
                  let day = TeamSheet.day(String(scope.prefix { $0 != "|" })) else { return false }
            return day >= recent
        }

        // Cells missing: a write that stopped, or a row cleared by hand.
        let broken = c.records.manifests.keys.filter { !c.records.isComplete($0) && isRecent($0) }.sorted()
        if !broken.isEmpty {
            out.append(.init(id: "conti.manifestBroken", severity: .problem, area: area,
                             title: "올린 콘티 기록 \(broken.count)개가 일부만 남아 있습니다",
                             detail: "\(broken.map(label).joined(separator: ", ")) — 멤버 앱에서 보이지 않습니다. 콘티를 다시 올리면 다음 버전으로 기록됩니다. 숨은 교정 탭의 행은 손으로 지우지 마세요."))
        }

        // One version, two things: two devices put it up at once, or a file
        // in the 콘티 folder carries the number of one put up in the app.
        var clashes = c.records.clashes.filter(isRecent).map(label)
        let scopesByDay = Dictionary(grouping: c.records.manifests.keys.compactMap { ContiManifest.parseFileKey($0)?.scope },
                                     by: { String($0.prefix { $0 != "|" }) })
        for key in c.records.manifests.keys where isRecent(key) {
            guard let parsed = ContiManifest.parseFileKey(key) else { continue }
            let day = String(parsed.scope.prefix { $0 != "|" })
            let title = String(parsed.scope.drop { $0 != "|" }.dropFirst()).replacingOccurrences(of: " ", with: "")
            let alone = Set(scopesByDay[day] ?? []).count == 1
            let same = c.files.filter { file in
                file.day == day && c.records.built[file.id] == nil
                    && ContiManifest.fileVersion(file.name) == parsed.version
                    && (alone || file.name.replacingOccurrences(of: " ", with: "").contains(title))
                    && file.name.range(of: #"(?i)(?:^|[\s_\-(])v(?:er)?\.?\s*\d"#, options: .regularExpression) != nil
            }
            if let file = same.first { clashes.append("\(label(key)) · 파일 「\(file.name)」") }
        }
        if !clashes.isEmpty {
            out.append(.init(id: "conti.versionClash", severity: .warning, area: area,
                             title: "같은 버전 번호가 둘 있습니다",
                             detail: "\(clashes.sorted().joined(separator: ", ")). 멤버 앱은 앱에서 올린 콘티를 씁니다. 파일 이름의 버전을 고치거나 콘티를 다시 올려 다음 번호로 맞추세요."))
        }

        // A PDF the app made, saved again under its name: no longer marked
        // as the app's, so it would be read as charts — transposed twice.
        let builtNames = Set(c.files.filter { c.records.built[$0.id] != nil }.map(\.name))
        let copies = c.files.filter { builtNames.contains($0.name) && c.records.built[$0.id] == nil }
        if !copies.isEmpty {
            out.append(.init(id: "conti.builtCopy", severity: .warning, area: area,
                             title: "앱이 만든 콘티 PDF의 사본 \(copies.count)개",
                             detail: "「\(copies.map(\.name).prefix(3).joined(separator: "」, 「"))」 — 키를 옮기고 교정한 페이지가 원본 악보로 읽힐 수 있습니다. 사본을 지워 주세요."))
        }

        // A chart the newest 콘티 put up names that is no longer there.
        let ids = Set(c.files.map(\.id))
        var missing: [String] = []
        for key in c.records.manifests.keys {
            guard let parsed = ContiManifest.parseFileKey(key), let manifest = c.manifests[key],
                  let day = TeamSheet.day(String(parsed.scope.prefix { $0 != "|" })), day >= today,
                  c.records.versions(scope: parsed.scope).first == parsed.version else { continue }
            for song in manifest.songs where song.fileId.map({ !ids.contains($0) }) ?? false {
                missing.append("\(label(key)) 「\(PlanSongTitle.split(song.title).title)」")
            }
        }
        if !missing.isEmpty {
            out.append(.init(id: "conti.missingChart", severity: .warning, area: area,
                             title: "올린 콘티의 악보 \(missing.count)개가 지워졌습니다",
                             detail: "\(missing.sorted().prefix(4).joined(separator: ", ")) — 멤버 앱에서 그 곡이 빠집니다. 악보를 다시 올리고 콘티를 다시 올려 주세요."))
        }
        return out
    }

    private static func undatedRows(_ rows: [[String]], tab: String, id: String,
                                    ignoringShifted shifted: [Int] = []) -> [Finding] {
        guard let header = rows.first else { return [] }
        let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
        var bad: [Int] = []
        for (offset, cells) in rows.enumerated() where offset > 0 {
            let row = offset + 1
            guard !shifted.contains(row),
                  cells.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { continue }
            let raw = cell(cells, dateColumn)
            // An empty date is a continuation line some planners use; a
            // date that is THERE and unreadable is the silent failure.
            if !raw.isEmpty, TeamSheet.day(raw) == nil { bad.append(row) }
        }
        guard !bad.isEmpty else { return [] }
        return [.init(id: id, severity: .problem, area: "\(tab) 탭",
                      title: "날짜를 읽을 수 없는 줄 \(bad.count)개",
                      detail: "\(list(bad))번 줄은 앱에 보이지 않습니다. 날짜를 2026-10-18 이나 10/18/2026 처럼 적어 주세요.")]
    }

    private static func rosterEmails(_ members: [[String]]?) -> Set<String> {
        guard let members, let header = members.first else { return [] }
        let email = TeamSheet.column(header, ["email", "이메일", "메일"]) ?? 0
        return Set(members.dropFirst().map { cell($0, email).lowercased() }.filter { !$0.isEmpty })
    }

    private static func blankRowsBetweenData(_ rows: [[String]]) -> [Int] {
        let filled = rows.indices.filter { index in
            rows[index].contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        guard let last = filled.last else { return [] }
        return (1..<last).filter { !filled.contains($0) }.map { $0 + 1 }
    }

    private static func cell(_ cells: [String], _ index: Int?) -> String {
        guard let index, cells.indices.contains(index) else { return "" }
        return cells[index].trimmingCharacters(in: .whitespaces)
    }

    private static func list(_ rows: [Int]) -> String {
        let shown = rows.prefix(8).map(String.init).joined(separator: ", ")
        return rows.count > 8 ? shown + " 외 \(rows.count - 8)개" : shown
    }
}
