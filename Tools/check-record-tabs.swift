//
//  check-record-tabs.swift
//  SolaPraise
//
//  「앱 기록 탭 정리」 on the shape the real sheet came to: Signups left
//  behind the 응답 tab with only past answers, an empty 「교정_conflict…」
//  copy, and three 교정 rows of chart corrections from before they went
//  from stand to stand, among the page maps and 콘티s that must stay.
//  An answer still to come must keep Signups; a copy with anything in it
//  is never deleted.
//
//  Run:
//      swiftc -O -o /tmp/recordtabscheck \
//          Sources/API/YouTubeID.swift Sources/Team/TeamSheet.swift Sources/Team/SheetTidy.swift \
//          Sources/Team/RecordTabs.swift Tools/check-record-tabs.swift
//      /tmp/recordtabscheck
//

import Foundation

@main
struct CheckRecordTabs {
    static func main() {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            print("\(ok ? "ok  " : "FAIL") \(name)")
            if !ok { print("       \(detail())"); failures += 1 }
        }

        let today = TeamSheet.day("2026-11-14")!
        let titles = ["Schedule", "Songs", "Signups", "Members", "응답", "교정", "교정_conflict626470976", "곡 메모"]
        let signups: [[String]] = [
            ["Date", "Role", "MemberEmail", "MemberName", "Status", "UpdatedAt"],
            ["2026-09-27", "인도", "a@example.com", "가", "available", ""],
            [],
            ["2026-10-25", "인도", "a@example.com", "가", "maybe", ""]
        ]
        let corrections: [[String]] = [
            ["파일", "곡", "부분", "버전", "교정", "고친 사람", "고친 때"],
            ["fileA", "곡 A", "all", "1", "<?xml …", "가", ""],
            ["fileB", "곡 B", "pages:1,2", "1", "<?xml …", "가", ""],
            ["conti:2026-11-01|주일2부#v1", "콘티 v1", "conti-manifest", "1", "{}", "가", ""],
            ["fileC", "콘티 v1.pdf", "built", "1", "", "가", ""],
            ["fileD", "콘티", "pages-map", "2", "{}", "가", ""],
            ["", "", "", "", "", "", ""]
        ]
        let plan = RecordTabs.plan(titles: titles, usesGrid: true, signups: signups,
                                   conflictContents: ["교정_conflict626470976": []],
                                   corrections: corrections, today: today)
        check("Signups with only past answers goes", plan.deletesSignups && plan.signupsStillAnswered == 0)
        check("the empty conflict copy goes", plan.conflictTabs == ["교정_conflict626470976"], "\(plan.conflictTabs)")
        check("only the old chart corrections are blanked", plan.legacyCorrectionRows == [2, 3],
              "\(plan.legacyCorrectionRows)")

        var upcoming = signups
        upcoming.append(["2026-11-22", "건반", "b@example.com", "나", "available", ""])
        let kept = RecordTabs.plan(titles: titles, usesGrid: true, signups: upcoming,
                                   conflictContents: ["교정_conflict626470976": [["memo"]]],
                                   corrections: nil, today: today)
        check("an answer still to come keeps Signups", !kept.deletesSignups && kept.signupsStillAnswered == 1)
        check("a copy with something in it stays", kept.conflictTabs.isEmpty)
        let unread = RecordTabs.plan(titles: titles, usesGrid: true, signups: signups,
                                     conflictContents: [:], corrections: nil, today: today)
        check("a copy that could not be read stays", unread.conflictTabs.isEmpty)

        let noGrid = RecordTabs.plan(titles: titles, usesGrid: false, signups: signups,
                                     conflictContents: [:], corrections: nil, today: today)
        check("without the 응답 tab, Signups is where answers are, and stays", !noGrid.deletesSignups)

        let tidy = RecordTabs.plan(titles: ["Schedule", "Songs", "응답", "교정"], usesGrid: true, signups: nil,
                                   conflictContents: [:], corrections: [corrections[0], corrections[3]], today: today)
        check("a tidy sheet has nothing to do", tidy.isEmpty && tidy.lines.isEmpty, "\(tidy.lines)")

        check("conflict names: digits after _conflict only",
              RecordTabs.isConflictCopy("교정_conflict626470976")
                && !RecordTabs.isConflictCopy("_conflict1") && !RecordTabs.isConflictCopy("교정_conflict")
                && !RecordTabs.isConflictCopy("교정_conflict12a"))

        print(failures == 0 ? "all record tabs checks passed" : "\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
