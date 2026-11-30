//
//  check-sheet-audit.swift
//  SolaPraise
//
//  One fixture per failure shape 워크플로 점검 must catch.
//
//  WHY THIS EXISTS: each case below is a bug that shipped, or the
//  precondition of one, and every one of them was silent in the app.
//  A clean sheet must come back clean too — an audit that cries wolf on
//  a healthy setup gets ignored, and then it catches nothing.
//  WHEN A NEW KIND OF BUG IS FOUND, ADD ITS SHAPE TO SheetAudit AND A CASE
//  HERE. Addresses are placeholders.
//
//  Run:
//      swiftc -O -o /tmp/auditcheck \
//          Sources/API/YouTubeID.swift Sources/Team/TeamSheet.swift Sources/Team/SheetTidy.swift \
//          Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
//          Sources/Team/SongTitleTidy.swift Sources/Team/AvailabilityGrid.swift \
//          Sources/Team/ContiManifest.swift Sources/Team/ActingAccount.swift \
//          Sources/Team/RecordTabs.swift Sources/Team/ContiImport.swift \
//          Sources/Team/SheetAudit.swift Tools/check-sheet-audit.swift
//      /tmp/auditcheck
//

import Foundation

@main
struct CheckSheetAudit {

    static var failures = 0
    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok { print("       \(detail())"); failures += 1 }
    }

    static let today = TeamSheet.day("2026-10-09")!

    static func url(_ id: String) -> String { "https://www.youtube.com/watch?v=\(id)" }

    static var healthy: SheetAudit.Input {
        SheetAudit.Input(
            schedule: [["Date", "Service", "인도", "반주"],
                       ["2026-10-11", "주일 2부", "주영", "은혜"],
                       ["2026-10-18", "주일 2부", "", ""]],
            songs: [["Date", "Service", "Order", "Title", "YouTubeURL", "Key"],
                    ["2026-10-11", "주일 2부", "1", "Song A", url("AAAAAAAAAAA"), "G"],
                    ["2026-10-11", "주일 2부", "2", "Song B", url("BBBBBBBBBBB"), "D"],
                    ["2026-10-11", "주일 2부", "헌신찬양", "Song C", url("CCCCCCCCCCC"), ""]],
            signups: [["Date", "Role", "MemberEmail", "MemberName", "Status", "UpdatedAt"],
                      ["2026-10-11", "인도", "leader@church.example", "주영", "가능", ""],
                      ["2026-10-11", "반주", "pianist@example.com", "은혜", "", ""]],
            members: [["Name", "Email", "Active"],
                      ["주영", "leader@church.example", "TRUE"],
                      ["은혜", "pianist@example.com", "TRUE"]],
            plan: nil,
            accounts: .init(mainEmail: "youtube@example.com", mainHasYouTube: true,
                            churchEmail: "leader@church.example",
                            churchSheetConfigured: true, churchSheetProblem: nil),
            today: today)
    }

    static func ids(_ input: SheetAudit.Input) -> Set<String> {
        Set(SheetAudit.needsAttention(SheetAudit.run(input)).map(\.id))
    }

    static func main() {
        // A healthy setup reports nothing that needs attention.
        let clean = SheetAudit.run(healthy)
        check("a healthy setup needs no attention",
              SheetAudit.needsAttention(clean).isEmpty,
              "got \(SheetAudit.needsAttention(clean).map(\.id))")
        check("and says the acting account is listed",
              clean.contains { $0.id == "account.actingListed" })

        // A conflict copy of a tab, and Signups left behind the 응답 tab.
        var tabs = healthy
        tabs.titles = ["Schedule", "Songs", "Members", "응답", "교정", "교정_conflict626470976", "Signups"]
        tabs.grid = [["예배", "날짜", "주영"], ["주일2부", "2026-11-15", "가능"]]
        let tabFindings = SheetAudit.run(tabs)
        check("a conflict copy of a tab is a warning",
              tabFindings.first { $0.id == "structure.conflictCopy" }?.severity == .warning)
        check("Signups behind the 응답 tab is a note, not a warning",
              tabFindings.first { $0.id == "structure.retiredSignups" }?.severity == .note)
        tabs.titles = ["Schedule", "Songs", "Members", "응답", "교정", "Signups_conflict", "My_conflict12a"]
        check("only a tab name ending in _conflict and digits is a copy",
              !SheetAudit.run(tabs).contains { $0.id == "structure.conflictCopy" })
        tabs.grid = nil
        tabs.titles = ["Schedule", "Songs", "Signups"]
        check("Signups with no 응답 tab is the place answers are, said nothing of",
              !SheetAudit.run(tabs).contains { $0.id == "structure.retiredSignups" })

        // Songs entered under a video's whole title: a note with the tidy.
        check("a healthy setup has no video titles to tidy",
              !clean.contains { $0.id == "songs.videoTitles" })
        var titled = healthy
        titled.songs?.append(["2026-10-11", "주일 2부", "4", "새 노래 | NEW SONG | 어느 워십 | 앨범", url("DDDDDDDDDDD"), ""])
        let videoTitles = SheetAudit.run(titled).first { $0.id == "songs.videoTitles" }
        check("a video's title as a song's title is reported, with the tidy",
              videoTitles?.fix == .tidySongTitles && videoTitles?.title.contains("1개") == true,
              "got \(String(describing: videoTitles))")
        check("as a note, not something needing attention",
              !ids(titled).contains("songs.videoTitles"))

        // ACCOUNTS — the mismatch that shipped: YouTube address not on the
        // roster, church account (which is) never connected.
        var a = healthy
        a.accounts.churchEmail = nil
        check("YouTube-only sign-in not on the roster → connect the church account",
              ids(a).contains("account.connectChurch"), "got \(ids(a))")
        check("…and it offers that fix",
              SheetAudit.run(a).first { $0.id == "account.connectChurch" }?.fix == .connectChurchAccount)

        a = healthy
        a.accounts.churchEmail = "someone-else@church.example"
        check("a connected account that is not on the roster is a problem",
              ids(a).contains("account.actingNotListed"), "got \(ids(a))")

        // Connecting Drive as an address not on the roster does not take
        // the answers over from the main sign-in that is on it.
        a = healthy
        a.accounts.mainEmail = "pianist@example.com"
        a.accounts.churchEmail = "uploads@church.example"
        check("the main sign-in on the roster still answers when Drive is another address",
              SheetAudit.run(a).contains { $0.id == "account.actingListed" }
                && !ids(a).contains("account.actingNotListed"), "got \(ids(a))")

        a = healthy
        a.accounts.mainEmail = nil
        check("no YouTube sign-in is reported", ids(a).contains("account.noMain"))
        a = healthy
        a.accounts.mainHasYouTube = false
        check("a sign-in without the YouTube scope is reported", ids(a).contains("account.noYouTubeScope"))

        a = healthy
        a.accounts.churchSheetProblem = "403"
        check("an unreadable church sheet is reported, not silent",
              ids(a).contains("account.churchSheet"))

        // SONGS — shifted rows (the column-drift bug).
        var s = healthy
        s.songs?.append(["", "", "2026-10-11", "", "3", "Song D", url("DDDDDDDDDDD")])
        check("rows written two columns right are a problem", ids(s).contains("songs.shifted"))
        check("…and not also reported as undated", !ids(s).contains("songs.undated"))

        // Duplicates (the seven-copies bug).
        s = healthy
        s.songs?.append(["2026-10-11", "", "3", "Song A", url("AAAAAAAAAAA"), ""])
        check("the same video twice on a service is reported", ids(s).contains("songs.duplicates"))

        // Two songs of one video (a medley), each its own part of it by
        // the span in its link: a clean setup, not copies — the tidy-up
        // for copies deletes rows.
        s = healthy
        s.songs?.append(["2026-10-11", "", "3", "Song M1", url("MMMMMMMMMMM") + "&end=297", ""])
        s.songs?.append(["2026-10-11", "", "4", "Song M2", url("MMMMMMMMMMM") + "&t=297s", ""])
        check("two parts of one video on a service are not copies", !ids(s).contains("songs.duplicates"), "got \(ids(s))")
        check("…nor the same song twice", !ids(s).contains("songs.sameSongTwice"), "got \(ids(s))")
        s.songs?.append(["2026-10-11", "", "5", "Song M2", "https://youtu.be/MMMMMMMMMMM?t=298", ""])
        check("the same part of it again still is a copy", ids(s).contains("songs.duplicates"), "got \(ids(s))")

        // Order clash.
        s = healthy
        s.songs?.append(["2026-10-11", "", "2", "Song E", url("EEEEEEEEEEE"), ""])
        check("two songs with the same order number are reported", ids(s).contains("songs.orderClash"))

        // A date nothing can read.
        s = healthy
        s.songs?.append(["다음 주일", "", "1", "Song F", url("FFFFFFFFFFF"), ""])
        check("an unreadable date is a problem", ids(s).contains("songs.undated"))

        // Blank rows in the middle — a note, not a warning.
        s = healthy
        s.songs?.insert([], at: 2)
        let blank = SheetAudit.run(s).first { $0.id == "songs.blankRows" }
        check("a blank row between songs is noted", blank?.severity == .note,
              "got \(String(describing: blank?.severity))")

        // A header renamed with a note: 「YouTubeURL (참고용)」 is still the
        // video column — it was none, and the 헌신 찬양 went in untitled.
        s = healthy
        if var header = s.songs?.first, let i = header.firstIndex(of: "YouTubeURL") {
            header[i] = "YouTubeURL (참고용)"
            s.songs?[0] = header
        }
        check("a header with a bracketed note is still read", !ids(s).contains("songs.missingColumn"))
        check("…by the column matcher too",
              TeamSheet.column(["Date", "Title", "YouTubeURL (참고용)"], ["youtubeurl"]) == 2)
        s = healthy
        if var header = s.songs?.first, let i = header.firstIndex(of: "YouTubeURL") {
            header[i] = "참고 영상주소"
            s.songs?[0] = header
        }
        check("a video column the app cannot name is a problem", ids(s).contains("songs.missingColumn"))
        check("the healthy sheet has no missing column", !ids(healthy).contains("songs.missingColumn"))

        // A line with a date and a mark and no song (what the fallback wrote).
        s = healthy
        s.songs?.append(["2026-10-11", "", "2", "", "", "", "", "헌신찬양"])
        check("a dated line with no title is reported", ids(s).contains("songs.untitled"))
        check("the healthy sheet has no untitled line", !ids(healthy).contains("songs.untitled"))

        // SCHEDULE.
        var c = healthy
        c.schedule?.append(["2026-10-11", "주일 2부", "", ""])
        check("the same service twice on one day is reported", ids(c).contains("schedule.repeats"))
        c = healthy
        c.schedule = [["Date", "Service"], ["2026-09-27", "주일 2부"]]
        check("no upcoming service is noted",
              SheetAudit.run(c).contains { $0.id == "schedule.noUpcoming" })

        // A time typed as 12:30 becomes half past midnight.
        c = healthy
        c.schedule = [["Date", "Service", "Time"], ["2026-10-25", "주일 2부", "12:30 AM"]]
        check("a service at night is reported", ids(c).contains("schedule.nightTime"))
        c.schedule = [["Date", "Service", "Time"], ["2026-10-25", "주일 2부", "11:30 AM"]]
        check("a morning service is not", !ids(c).contains("schedule.nightTime"))

        // 응답 TAB in place of Signups: Signups is not asked for.
        var answered = healthy
        answered.signups = nil
        answered.grid = [["예배", "날짜", "주영", "은혜"], ["주일 2부", "2026-10-11", "가능", ""]]
        check("with a 응답 tab, Signups is not required", !ids(answered).contains("structure.missing.Signups"))
        answered.grid = nil
        check("with neither, Signups is", ids(answered).contains("structure.missing.Signups"))

        // 응답 TAB: a clean grid stays clean; each silent failure is named.
        var g = healthy
        let names = (healthy.members ?? []).dropFirst().compactMap { $0.first }
        let coming = (healthy.schedule ?? []).dropFirst().compactMap { row -> [String]? in
            guard let day = TeamSheet.day(row.first ?? ""), day >= Calendar.current.startOfDay(for: healthy.today) else { return nil }
            return [row.count > 1 ? row[1] : "", row[0]]
        }
        g.grid = [["예배", "날짜"] + names] + coming.map { $0 + names.map { _ in "가능" } }
        check("a full grid is clean", !ids(g).contains { $0.hasPrefix("grid.") && $0 != "grid.ok" }, "\(ids(g))")
        var bad = g
        bad.grid![0].append("모르는이")
        check("a column not on Members is reported", ids(bad).contains("grid.unknownName"))
        bad = g
        bad.grid![0].removeLast()
        check("a member without a column is reported", ids(bad).contains("grid.missingMember"))
        bad = g
        if bad.grid!.count > 1 { bad.grid![1][2] = "몰라" }
        check("a word the app does not read is reported", ids(bad).contains("grid.unknownWord"))
        bad = g
        if bad.grid!.count > 1 { bad.grid!.removeLast() }
        check("a coming service without a row is reported", ids(bad).contains("grid.missingService"))

        // SIGNUPS.
        var u = healthy
        u.signups?.append(["2026-10-11", "드럼", "pianist@example.com", "은혜", "X", ""])
        check("an answer the app does not know is reported", ids(u).contains("signups.unknownStatus"))
        u = healthy
        u.signups?.append(["2026-10-11", "드럼", "other-address@example.com", "은혜", "가능", ""])
        check("an answer from an address not on the roster is reported",
              ids(u).contains("signups.notOnRoster"))
        u = healthy
        u.signups?.append(["2026-10-11", "인도", "leader@church.example", "주영", "미정", ""])
        check("two answers for one person and part are reported", ids(u).contains("signups.repeats"))

        // MEMBERS.
        var m = healthy
        m.members?.append(["민수", "minsu at example", "TRUE"])
        check("a roster entry that is not an address is reported", ids(m).contains("members.malformed"))

        // STRUCTURE.
        var t = healthy
        t.signups = nil
        check("a missing Signups tab is a problem", ids(t).contains("structure.missing.Signups"))
        t = healthy
        t.songs?[0] = ["날", "예배", "번호", "노래", "링크"]
        check("unrecognised Songs headers are reported", ids(t).contains("structure.header.Songs"))

        // PLAN OVER SONGS — 「콘티에 추가」 wrote a song to Songs on a day the
        // Plan tab orders, and said it had added it.
        var p = healthy
        p.plan = [["Date", "구분", "내용", "Key"],
                  ["2026-10-11", "찬양", "Song A", "G"],
                  ["2026-10-11", "찬양", "Song B", "D"],
                  ["2026-10-11", "찬양", "Song C", ""]]
        check("a Plan tab with every song of the day is clean", !ids(p).contains("plan.hidesSongs"), "got \(ids(p))")
        p.plan?.removeLast()
        check("a song only on Songs, on a day Plan orders, is reported", ids(p).contains("plan.hidesSongs"), "got \(ids(p))")
        p.plan = [["Date", "구분", "내용"], ["2026-10-18", "찬양", "Other"]]
        check("a Plan tab for another day hides nothing", !ids(p).contains("plan.hidesSongs"))

        // 콘티 PUT UP — and PDFs made of it.
        let scope = "2026-10-11|주일 2부"
        // Every song of the day, as a 콘티 put up from the 순서 would have.
        let v1 = ContiManifest(version: 1, scope: scope, by: "주영", at: today, songs: [
            .init(title: "Song A", videoId: nil, key: "G", fileId: "chartA", pages: nil, chart: nil, correctedAt: nil),
            .init(title: "Song B", videoId: nil, key: "D", fileId: nil, pages: nil, chart: nil, correctedAt: nil),
            .init(title: "Song C", videoId: nil, key: nil, fileId: nil, pages: nil, chart: nil, correctedAt: nil)])
        func contis(_ rows: [[String]], manifests: [String: ContiManifest], files: [SheetAudit.Contis.File]) -> SheetAudit.Contis {
            let columns = (0..<4).map { column in (["파일", "부분", "버전", "고친 때"].map { [$0] }[column]) + rows.map { $0[column] } }
            return .init(records: ContiManifest.records(files: columns[0], parts: columns[1], revisions: columns[2], stamps: columns[3]),
                         manifests: manifests, files: files)
        }
        let v1Key = ContiManifest.fileKey(scope: scope, version: 1)
        let cleanFiles: [SheetAudit.Contis.File] = [
            .init(id: "chartA", name: "Song A (G).pdf", day: "2026-10-11"),
            .init(id: "hand", name: "20261011 주일2부 찬양.pdf", day: "2026-10-11"),
            .init(id: "pdf1", name: "20261011 주일2부 찬양 v1.pdf", day: "2026-10-11")]
        var k = healthy
        k.contis = contis([[v1Key, "conti-manifest", "1", "s1"], ["pdf1", "built", "1", ""]],
                          manifests: [v1Key: v1], files: cleanFiles)
        check("a 콘티 put up, with its PDF and a hand-made file, is clean",
              ids(k).allSatisfy { !$0.hasPrefix("conti.") }, "got \(ids(k))")

        k.contis = contis([[v1Key, "conti-manifest 1/2", "1", "s1"]], manifests: [:], files: cleanFiles)
        check("a 콘티 with a cell missing is reported", ids(k).contains("conti.manifestBroken"), "got \(ids(k))")

        k.contis = contis([[v1Key, "conti-manifest", "1", "s1"], [v1Key, "conti-manifest", "1", "s2"]],
                          manifests: [v1Key: v1], files: cleanFiles)
        check("two devices putting up one version is reported", ids(k).contains("conti.versionClash"), "got \(ids(k))")

        k.contis = contis([[v1Key, "conti-manifest", "1", "s1"]], manifests: [v1Key: v1],
                          files: cleanFiles.filter { $0.id != "pdf1" } + [.init(id: "byHand", name: "20261011 주일 2부 찬양 v1.pdf", day: "2026-10-11")])
        check("a hand-made v1 beside the v1 put up is reported", ids(k).contains("conti.versionClash"), "got \(ids(k))")

        k.contis = contis([[v1Key, "conti-manifest", "1", "s1"], ["pdf1", "built", "1", ""]], manifests: [v1Key: v1],
                          files: cleanFiles + [.init(id: "copy", name: "20261011 주일2부 찬양 v1.pdf", day: "2026-10-11")])
        check("a copy of the app's PDF is reported", ids(k).contains("conti.builtCopy"), "got \(ids(k))")

        k.contis = contis([[v1Key, "conti-manifest", "1", "s1"]], manifests: [v1Key: v1],
                          files: cleanFiles.filter { $0.id != "chartA" })
        check("a chart the 콘티 names, taken off, is reported", ids(k).contains("conti.missingChart"), "got \(ids(k))")

        // The 순서 changed after the 콘티 was put up: members' stands show
        // the version put up, without the change (audit 2026-11-20).
        k = healthy
        k.contis = contis([[v1Key, "conti-manifest", "1", "s1"], ["pdf1", "built", "1", ""]],
                          manifests: [v1Key: v1], files: cleanFiles)
        k.songs?.append(["2026-10-11", "주일 2부", "4", "Song D", url("DDDDDDDDDDD"), "E"])
        check("a song added after the 콘티 was put up is reported, days before the service",
              ids(k).contains("conti.drift"), "got \(ids(k))")
        k.songs = k.songs.map { rows in rows.filter { !($0.count > 3 && ($0[3] == "Song D" || $0[3] == "Song B")) } }
        let dropped = SheetAudit.run(k).first { $0.id == "conti.drift" }
        check("…and a song taken off, by name", dropped?.detail.contains("빠진 곡 「Song B」") == true,
              "got \(String(describing: dropped))")
        var far = healthy
        far.today = TeamSheet.day("2026-10-01")!
        far.contis = k.contis
        far.songs = k.songs
        let early = SheetAudit.run(far)
        check("a week before the service it is a note, not a warning",
              early.contains { $0.id == "conti.driftLater" } && !early.contains { $0.id == "conti.drift" },
              "got \(early.map(\.id))")

        // The same song twice on a service, under two videos: said, never
        // offered to the duplicate tidy-up, which deletes rows.
        s = healthy
        s.songs?.append(["2026-10-11", "주일 2부", "4", "Song A", url("ZZZZZZZZZZZ"), "A"])
        check("the same song under another video is reported", ids(s).contains("songs.sameSongTwice"), "got \(ids(s))")
        check("…and not as a copy to delete", !ids(s).contains("songs.duplicates"))
        check("a healthy setup has no song twice", !SheetAudit.run(healthy).contains { $0.id.hasSuffix("sameSongTwice") })
        p = healthy
        p.plan = [["Date", "구분", "내용", "Key"],
                  ["2026-10-11", "찬양", "Song A", "G"],
                  ["2026-10-11", "찬양", "Song B", "D"],
                  ["2026-10-11", "찬양", "Song C", ""],
                  ["2026-10-11", "기도", "Song A", ""]]
        check("a prayer named like a song is not the song twice", !ids(p).contains("plan.sameSongTwice"), "got \(ids(p))")
        p.plan?.append(["2026-10-11", "찬양", "Song A", "A"])
        check("the same song twice on the Plan tab is reported", ids(p).contains("plan.sameSongTwice"), "got \(ids(p))")

        // From outside the app there is no sign-in to judge.
        var live = healthy
        live.checksAccounts = false
        live.accounts = .init()
        check("a sheet-only audit does not report accounts",
              !SheetAudit.run(live).contains { $0.area == "계정" })

        // Songs from a 콘티 received as a PDF, still 「확인 중」.
        var held = healthy
        held.songs = [["Date", "Order", "Title", "Key", "Notes"],
                   ["2026-10-04", "1", "Song A", "G", "확인 중"],
                   ["2026-10-04", "2", "Song B", "D", "헌신찬양"],
                   ["2026-10-11", "1", "Song C", "E", "확인 중"]]
        let unconfirmed = SheetAudit.run(held).filter { $0.id == "songs.unconfirmedPast" }
        check("a service held with songs still 확인 중 is noted",
              unconfirmed.count == 1 && unconfirmed[0].title.contains("1곡"), "got \(unconfirmed.map { $0.title })")
        check("확인 중 for a service to come is no finding, and a note asks no attention",
              !ids(held).contains("songs.unconfirmedPast") && unconfirmed.first?.detail.contains("Song C") == false,
              "got \(ids(held))")
        held.songs = [["Date", "Order", "Title", "Key", "Notes"], ["2026-10-04", "1", "Song A", "G", "헌신찬양"]]
        check("confirmed songs stay clean", !SheetAudit.run(held).contains { $0.id == "songs.unconfirmedPast" }, "")

        print(failures == 0 ? "\nall sheet audit checks passed" : "\n\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
