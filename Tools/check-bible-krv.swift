//
//  check-bible-krv.swift
//  SolaPraise
//
//  Checks the bundled 개역한글: every book a reference can name has its file,
//  and each file is whole.
//
//  WHY THIS EXISTS: a missing file or a dropped verse shows only when someone
//  opens that one passage, as 「찾을 수 없습니다」 or a gap in the numbering.
//  Tools/build-bible-krv.py makes the files.
//
//  Run:
//      swiftc -O -o /tmp/bible-krv \
//          Sources/Bible/ScriptureReference.swift Tools/check-bible-krv.swift
//      /tmp/bible-krv
//

import Foundation

/// All ScriptureReference needs of BibleModels.
enum Psalms { static let chapterCount = 150 }

private struct Book: Decodable {
    struct Verse: Decodable { let v: Int; let t: String }
    struct Chapter: Decodable { let chapter: Int; let verses: [Verse] }
    let book: String
    let attribution: String
    let chapters: [Chapter]
}

@main
struct CheckBibleKRV {
    static func main() {
        var failures = 0
        func fail(_ message: String) { print("FAIL \(message)"); failures += 1 }

        // Book, chapters.
        let expected: [(String, Int)] = [
            ("창세기",50),("출애굽기",40),("레위기",27),("민수기",36),("신명기",34),("여호수아",24),("사사기",21),
            ("룻기",4),("사무엘상",31),("사무엘하",24),("열왕기상",22),("열왕기하",25),("역대상",29),("역대하",36),
            ("에스라",10),("느헤미야",13),("에스더",10),("욥기",42),("시편",150),("잠언",31),("전도서",12),("아가",8),
            ("이사야",66),("예레미야",52),("예레미야애가",5),("에스겔",48),("다니엘",12),("호세아",14),("요엘",3),
            ("아모스",9),("오바댜",1),("요나",4),("미가",7),("나훔",3),("하박국",3),("스바냐",3),("학개",2),("스가랴",14),
            ("말라기",4),("마태복음",28),("마가복음",16),("누가복음",24),("요한복음",21),("사도행전",28),("로마서",16),
            ("고린도전서",16),("고린도후서",13),("갈라디아서",6),("에베소서",6),("빌립보서",4),("골로새서",4),
            ("데살로니가전서",5),("데살로니가후서",3),("디모데전서",6),("디모데후서",4),("디도서",3),("빌레몬서",1),
            ("히브리서",13),("야고보서",5),("베드로전서",5),("베드로후서",3),("요한일서",5),("요한이서",1),("요한삼서",1),
            ("유다서",1),("요한계시록",22)
        ]

        var chapters = 0, verses = 0, joined = 0
        var loaded: [String: Book] = [:]
        for (name, count) in expected {
            // By way of the reference, as the app finds it.
            guard let code = ScriptureReference.passage(in: "\(name) 1장")?.bookCode else {
                fail("\(name): 코드 없음"); continue
            }
            let url = URL(fileURLWithPath: "Resources/bible-krv/\(code).json")
            guard let data = try? Data(contentsOf: url),
                  let book = try? JSONDecoder().decode(Book.self, from: data) else {
                fail("\(name): \(code).json 을 읽지 못함"); continue
            }
            loaded[name] = book
            if book.book != name { fail("\(code).json 은 \(book.book)") }
            if book.chapters.count != count { fail("\(name): \(book.chapters.count)장") }
            if !book.attribution.contains("대한성서공회") { fail("\(name): 저작권 표기 없음") }
            for (i, chapter) in book.chapters.enumerated() {
                if chapter.chapter != i + 1 { fail("\(name) \(i + 1)장 번호") }
                chapters += 1
                verses += chapter.verses.count
                for (j, verse) in chapter.verses.enumerated() {
                    if verse.v != j + 1 { fail("\(name) \(i + 1):\(j + 1) 번호") }
                    if verse.t.trimmingCharacters(in: .whitespaces).isEmpty { fail("\(name) \(i + 1):\(j + 1) 빈 절") }
                    if verse.t.contains("<") || verse.t.contains("&") { fail("\(name) \(i + 1):\(j + 1) 태그") }
                    if verse.t.hasSuffix("절에 포함되어 있음)") { joined += 1 }
                }
            }
        }
        print("\(chapters == 1189 ? "ok  " : "FAIL") \(chapters)장")
        if chapters != 1189 { failures += 1 }
        print("\(verses == 31103 ? "ok  " : "FAIL") \(verses)절, 앞 절에 합쳐진 절 \(joined)")
        if verses != 31103 { failures += 1 }

        // Set as the Society prints them (build-bible-krv.py); the source had
        // these two run together, and these two names wrong.
        func verse(_ name: String, _ c: Int, _ v: Int) -> String? {
            loaded[name]?.chapters[c - 1].verses[v - 1].t
        }
        func contains(_ name: String, _ c: Int, _ v: Int, _ text: String) {
            let ok = verse(name, c, v)?.contains(text) == true
            print("\(ok ? "ok  " : "FAIL") \(name) \(c):\(v) 「\(text)」")
            if !ok { failures += 1 }
        }
        contains("시편", 72, 20, "이새의 아들 다윗의 기도가 필하다")
        contains("열왕기상", 19, 16, "아벨므흘라")
        contains("역대상", 15, 17, "베레갸")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all bible krv checks passed")
    }
}
