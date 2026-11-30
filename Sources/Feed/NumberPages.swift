//
//  NumberPages.swift
//  SolaPraise
//
//  A numbered book cut into pages — 1–100, 101–200 … — and, for a book of
//  thousands, the pages gathered into sections: what the 찬송가 and every
//  songbook by number are leafed through by (NumberIndexBar).
//
//  WHY: 645 hymns were one list to scroll; a songbook of 2,062, the same.
//  The user (2026-11-29): 「스크롤을 통해서 645장을 skim하는 것은 아주
//  불편」. A printed book is found by its thumb index — a hundred at a
//  time, then the page — and that is what this is: any number in two
//  presses, and a page short enough to read through.
//
//  Pages go by the numbers themselves, not by how many songs there are: a
//  page says 「301–400」 whether the catalog has all hundred or sixty of
//  them, so a known number is where one expects it. A page no song is on
//  is left out — 많은물소리's numbers start again at every thousand.
//  Foundation only: Tools/check-number-pages.swift.
//

import Foundation

struct NumberPages: Equatable {

    struct Page: Equatable, Identifiable {
        /// The first number the page is for, and the last — the book's
        /// own last number on its final page, not the round one.
        let first: Int
        let last: Int
        /// The songs on it.
        let count: Int
        var id: Int { first }
        var title: String { first == last ? "\(first)" : "\(first)–\(last)" }
    }

    /// A run of pages: 「1–500」.
    struct Section: Equatable, Identifiable {
        let first: Int
        let last: Int
        let pages: Range<Int>
        var id: Int { first }
        var title: String { "\(first)–\(last)" }
    }

    /// Numbers to a page.
    let size: Int
    let pages: [Page]
    /// Empty for a book of few pages: its pages are index enough.
    let sections: [Section]

    /// A book of more pages than this is given sections.
    static let mostPagesWithoutSections = 14
    /// Pages to a section.
    static let pagesToASection = 10

    init(numbers: [Int], size: Int) {
        let size = max(size, 1)
        self.size = size
        var count: [Int: Int] = [:]
        var top = 0
        for number in numbers where number > 0 {
            count[(number - 1) / size, default: 0] += 1
            top = max(top, number)
        }
        let pages = count.keys.sorted().map { k in
            Page(first: k * size + 1, last: min((k + 1) * size, top), count: count[k] ?? 0)
        }
        self.pages = pages
        guard pages.count > Self.mostPagesWithoutSections else { sections = []; return }
        let span = size * Self.pagesToASection
        var sections: [Section] = []
        var start = 0
        while start < pages.count {
            let group = (pages[start].first - 1) / span
            var end = start + 1
            while end < pages.count, (pages[end].first - 1) / span == group { end += 1 }
            sections.append(Section(first: group * span + 1, last: min((group + 1) * span, top), pages: start..<end))
            start = end
        }
        self.sections = sections
    }

    /// The page a number is on; for a number on none — in a gap, past the
    /// end — the page before it, else the first.
    func page(holding number: Int) -> Int {
        guard !pages.isEmpty else { return 0 }
        return pages.lastIndex { $0.first <= number } ?? 0
    }

    /// Whether a number belongs on a page: within its hundred, whatever
    /// the page's title was cut to.
    func holds(_ page: Int, _ number: Int) -> Bool {
        guard pages.indices.contains(page) else { return false }
        return number >= pages[page].first && number < pages[page].first + size
    }

    /// The section a page is in, when there are sections.
    func section(of page: Int) -> Int? {
        sections.firstIndex { $0.pages.contains(page) }
    }
}
