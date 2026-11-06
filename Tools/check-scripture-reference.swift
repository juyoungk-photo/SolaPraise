//
//  check-scripture-reference.swift
//  SolaPraise
//
//  Checks the passage read from a video title, read twice alike.
//
//  WHY THIS EXISTS: 매일성경 and the 말씀 bars are chosen by it, and a title
//  misread only shows as the wrong day's reading or no bar at all. Each title
//  is remembered once read, so a wrong first answer would stay.
//
//  Run:
//      swiftc -O -o /tmp/scripture-reference \
//          Sources/Bible/ScriptureReference.swift Tools/check-scripture-reference.swift
//      /tmp/scripture-reference
//

import Foundation

/// All this file needs of BibleModels, which brings the app's settings with it.
enum Psalms { static let chapterCount = 150 }

@main
struct CheckScriptureReference {
    static func main() {
        var failures = 0
        func check(_ title: String, _ want: String?) {
            let got = ScriptureReference.passage(in: title)?.display
            let again = ScriptureReference.passage(in: title)?.display
            let ok = got == want && again == want
            print("\(ok ? "ok  " : "FAIL") \(title) → \(got ?? "없음")")
            if !ok { failures += 1 }
        }

        check("[모닝워십] 화, 9.22.2026 욕심쟁이 세상 (사사기 9:46–57) @교회", "사사기 9:46-57")
        check("「2026년 11월 6일 | 매일성경」 고린도후서 5:1-10", "고린도후서 5:1-10")
        check("주일 설교 (삿 6:11-24)", "삿 6:11-24")
        check("시편 116편", "시편 116장")
        // Longest first: the full name, not the short form inside it.
        check("요한일서 4:7", "요한일서 4:7")
        check("사무엘상 17장", "사무엘상 17장")
        // No passage, twice: the costly case, and remembered too.
        check("2027 FIC Winter Camp | BREAKTHROUGH", nil)
        check("책 소개 영상", nil)

        func psalm(_ title: String, _ want: Int?) {
            let got = ScriptureReference.psalmChapter(in: title)
            let ok = got == want && ScriptureReference.psalmChapter(in: title) == want
            print("\(ok ? "ok  " : "FAIL") \(title) → \(got.map(String.init) ?? "없음")")
            if !ok { failures += 1 }
        }
        psalm("시편 72편 (개역개정)", 72)
        psalm("시편 72장", 72)
        psalm("시편 200편", nil)
        psalm("찬양 모음", nil)

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all scripture reference checks passed")
    }
}
