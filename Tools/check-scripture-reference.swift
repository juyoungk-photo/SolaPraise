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
        // A short form kept out of titles is read in brackets with its
        // chapter and verse — how a church writes Ruth — and nowhere else.
        check("11/22/2026 빈손에서 풍성함으로 (룻 3:7-11, 4:13-22) 교회-목사", "룻기 3:7-11")
        check("[모닝워십] 월, 11.9.2026 돌아오는 길 (룻 1:1–14) @목사", "룻기 1:1-14")
        check("[토요예배] 10.3.2026 남은 자 (학 2:1-9)", "학개 2:1-9")
        check("주일에 11.15 모임", nil)
        check("나 3:16 처럼 살기", nil)
        check("(말 1부) 12:30 시작", nil)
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

        // 개역개정 and 새번역 by link: a wrong address opens the wrong page, or
        // none, with nothing in the app to say so.
        func page(_ title: String, _ bible: ScriptureReference.OfficialBible, _ want: String?) {
            let got = ScriptureReference.passage(in: title)?.page(in: bible)?.absoluteString
            let full = want.map { "https://bible.bskorea.or.kr/bible/\(bible.rawValue)/\($0)" }
            let ok = got == full
            print("\(ok ? "ok  " : "FAIL") \(title) \(bible.name) → \(got ?? "없음")")
            if !ok { failures += 1 }
        }
        page("사사기 9:46–57", .revised, "JDG.9.46-JDG.9.57")
        page("주일 설교 (삿 6:11-24)", .newStandard, "JDG.6.11-JDG.6.24")
        page("요한일서 4:7", .revised, "1JN.4.7-1JN.4.7")
        page("시편 116편", .newStandard, "PSA.116")
        page("아가 2장", .revised, "SNG.2")
        page("찬양 모음", .revised, nil)

        // The verses of a reference: what is cut from the bundled chapter.
        func range(_ title: String, _ want: ClosedRange<Int>?) {
            let got = ScriptureReference.passage(in: title)?.verseRange
            let ok = got == want
            print("\(ok ? "ok  " : "FAIL") \(title) 절 → \(got.map { "\($0)" } ?? "장 전체")")
            if !ok { failures += 1 }
        }
        range("사사기 9:46–57", 46...57)
        range("요한일서 4:7", 7...7)
        range("사무엘상 17장", nil)
        range("시편 116편", nil)

        // Every book has its code. The codes themselves were opened once on
        // the site, 66 of 66 the right book (2026-11-06).
        let everyBook = [
            "창세기","출애굽기","레위기","민수기","신명기","여호수아","사사기","룻기","사무엘상","사무엘하",
            "열왕기상","열왕기하","역대상","역대하","에스라","느헤미야","에스더","욥기","시편","잠언",
            "전도서","아가","이사야","예레미야","예레미야애가","에스겔","다니엘","호세아","요엘","아모스",
            "오바댜","요나","미가","나훔","하박국","스바냐","학개","스가랴","말라기",
            "마태복음","마가복음","누가복음","요한복음","사도행전","로마서","고린도전서","고린도후서",
            "갈라디아서","에베소서","빌립보서","골로새서","데살로니가전서","데살로니가후서","디모데전서",
            "디모데후서","디도서","빌레몬서","히브리서","야고보서","베드로전서","베드로후서",
            "요한일서","요한이서","요한삼서","유다서","요한계시록"
        ]
        var codes = Set<String>()
        for book in everyBook {
            guard let url = ScriptureReference.passage(in: "\(book) 1장")?.page(in: .revised) else {
                print("FAIL \(book): 주소 없음"); failures += 1; continue
            }
            codes.insert(url.lastPathComponent)
        }
        let allDifferent = codes.count == 66
        print("\(allDifferent ? "ok  " : "FAIL") 66권이 서로 다른 주소: \(codes.count)")
        if !allDifferent { failures += 1 }

        // Opening the Bible by chapter and verse, as typed in the 말씀 search.
        func open(_ typed: String, _ want: String?) {
            let got = ScriptureReference.lookUp(typed)?.display
            let ok = got == want
            print("\(ok ? "ok  " : "FAIL") open 「\(typed)」 → \(got ?? "없음")")
            if !ok { failures += 1 }
        }
        open("요 3:16", "요한복음 3:16")
        open("요3:16", "요한복음 3:16")
        open("요한복음 3장 16절", "요한복음 3:16")
        open("요한복음 3장 16-18절", "요한복음 3:16-18")
        open("요한복음 3장", "요한복음 3장")
        open("롬8", "로마서 8장")
        open("시편 23편", "시편 23장")
        open("시 23", "시편 23장")
        open("요일 4:8", "요한일서 4:8")
        open("요한일서 4:8", "요한일서 4:8")
        open("살전 5:16~18", "데살로니가전서 5:16-18")
        open("1 John 4:8", "요한일서 4:8")
        open("john 3:16", "요한복음 3:16")
        open("Psalms 23", "시편 23장")
        open("창세기", "창세기 1장")
        open("말 3:10", "말라기 3:10")
        // Not a reference: nothing, rather than a wrong page.
        open("요", nil)
        open("사랑", nil)
        open("주일에 11", nil)
        open("요한 3:16", nil)
        open("요 3:16 말씀", nil)

        let starting = ScriptureReference.books(startingWith: "요한")
        let okBooks = starting == ["요한복음", "요한일서", "요한이서", "요한삼서", "요한계시록"]
        print("\(okBooks ? "ok  " : "FAIL") books starting 요한 → \(starting)")
        if !okBooks { failures += 1 }

        // The chapter counts the book and chapter picker draws, against the
        // bundled 개역한글 itself — when run from the repository's root.
        struct Book: Decodable { struct Chapter: Decodable { let chapter: Int }; let chapters: [Chapter] }
        let folder = URL(fileURLWithPath: "Resources/bible-krv")
        if FileManager.default.fileExists(atPath: folder.path) {
            var wrong: [String] = []
            for code in ScriptureReference.canonicalCodes {
                let data = try? Data(contentsOf: folder.appendingPathComponent(code + ".json"))
                let book = data.flatMap { try? JSONDecoder().decode(Book.self, from: $0) }
                if book?.chapters.count != ScriptureReference.chapterCounts[code]
                    || ScriptureReference.koreanName(code) == nil { wrong.append(code) }
            }
            let ok = wrong.isEmpty && ScriptureReference.canonicalCodes.count == 66
            print("\(ok ? "ok  " : "FAIL") 66 books, chapters as bundled \(wrong)")
            if !ok { failures += 1 }
        }

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all scripture reference checks passed")
    }
}
