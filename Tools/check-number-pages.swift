//
//  check-number-pages.swift
//  SolaPraise
//
//  Checks the pages a numbered book is cut into (NumberPages): every
//  number is on exactly one page, a page says the numbers it is for, the
//  last page ends at the book's last number, a stretch with no song has
//  no page, and only a book of many pages is given sections.
//
//  WHY THIS EXISTS: a page that drops a number, or two pages that both
//  claim one, shows as a hymn that is simply not in the list — nothing
//  says a row is missing from a hundred.
//
//  Run:
//      swiftc -O -o /tmp/numberpages \
//          Sources/Feed/NumberPages.swift Tools/check-number-pages.swift
//      /tmp/numberpages
//

import Foundation

@main
enum CheckNumberPages {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if condition { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
    }

    static func main() {
        // The hymnal: 645, a hundred to a page.
        let hymnal = NumberPages(numbers: Array(1...645), size: 100)
        expect(hymnal.pages.map(\.title) == ["1–100", "101–200", "201–300", "301–400", "401–500", "501–600", "601–645"],
               "645 by hundreds: seven pages, the last to 645 — \(hymnal.pages.map(\.title))")
        expect(hymnal.pages.map(\.count) == [100, 100, 100, 100, 100, 100, 45], "each page counts its songs")
        expect(hymnal.sections.isEmpty, "seven pages need no sections")
        expect(hymnal.page(holding: 288) == 2 && hymnal.page(holding: 300) == 2 && hymnal.page(holding: 301) == 3,
               "288 and 300 are on 201–300, 301 on the next")
        expect(hymnal.page(holding: 0) == 0 && hymnal.page(holding: 9999) == 6, "a number off the book: the first page, the last")

        // Every number on one page and one only.
        for size in [50, 100] {
            let pages = NumberPages(numbers: Array(1...645), size: size)
            let once = (1...645).allSatisfy { n in
                pages.pages.indices.filter { pages.holds($0, n) } == [pages.page(holding: n)]
            }
            expect(once, "by \(size): every number on exactly one page")
            expect(pages.pages.map(\.count).reduce(0, +) == 645, "by \(size): the pages hold all 645")
        }
        expect(NumberPages(numbers: Array(1...645), size: 50).pages.count == 13, "645 by fifties: thirteen pages, no sections")
        expect(NumberPages(numbers: Array(1...645), size: 50).sections.isEmpty, "…thirteen is still few")

        // A book of thousands gets sections of ten pages.
        let big = NumberPages(numbers: Array(1...2062), size: 50)
        expect(big.pages.count == 42, "2,062 by fifties: 42 pages")
        expect(big.sections.map(\.title) == ["1–500", "501–1000", "1001–1500", "1501–2000", "2001–2062"],
               "…in five sections — \(big.sections.map(\.title))")
        expect(big.sections.map(\.pages.count) == [10, 10, 10, 10, 2], "ten pages to a section, two in the last")
        expect(big.section(of: big.page(holding: 1234)) == 2, "1234 is in 1001–1500")
        expect(big.sections.flatMap { Array($0.pages) } == Array(big.pages.indices), "every page in one section, in order")

        // Numbers that start again at each thousand, with gaps between.
        let blocks = NumberPages(numbers: Array(1001...1141) + Array(2001...2090) + [5169], size: 100)
        expect(blocks.pages.map(\.title) == ["1001–1100", "1101–1200", "2001–2100", "5101–5169"],
               "no page where no song is — \(blocks.pages.map(\.title))")
        expect(blocks.page(holding: 1500) == 1, "a number in a gap: the page before it")
        expect(!blocks.holds(1, 1500), "…which does not claim it")

        // Unnumbered songs and nothing at all.
        let odd = NumberPages(numbers: [0, -3, 7], size: 100)
        expect(odd.pages.map(\.title) == ["1–7"] && odd.pages[0].count == 1, "0 and negatives are no numbers")
        let none = NumberPages(numbers: [], size: 100)
        expect(none.pages.isEmpty && none.page(holding: 5) == 0 && !none.holds(0, 5), "an empty book has no pages and does not crash")
        expect(NumberPages(numbers: [3], size: 0).pages.map(\.title) == ["3"], "a size of nothing is one to a page")

        print(failures == 0 ? "\nall passed" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
