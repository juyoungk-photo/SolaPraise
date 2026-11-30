//
//  ScriptureReference.swift
//  SolaPraise
//
//  The passage a video title names.
//
//  Read on the main thread: the home screen asks it of every 매일성경 upload,
//  several times over, each time it is redrawn, whichever tab is showing.
//  Compiling a regular expression per book per call was most of what the main
//  thread did while the feed refreshed, and scrolling stuttered behind it. So
//  the expressions are built once and each title is read once.
//

import Foundation

// MARK: - Recognising a reading

enum ScriptureReference {
    /// The psalm a video is reading, from its title.
    ///
    /// Channels write it as "시편 72편 (개역개정)" or "시편 72장", so both
    /// counters are accepted. The digits are bounded on the right so 시편 7편
    /// cannot match inside 시편 72편, and the number is range-checked because
    /// a title mentioning 시편 200 is not a psalm reference.
    static func psalmChapter(in title: String) -> Int? {
        // Remembered as with a passage; 0 for a title with no psalm.
        if let known = psalmChapters.object(forKey: title as NSString) {
            return known.intValue == 0 ? nil : known.intValue
        }
        let chapter = readPsalmChapter(title)
        psalmChapters.setObject(NSNumber(value: chapter ?? 0), forKey: title as NSString)
        return chapter
    }

    nonisolated(unsafe) private static let psalmChapters: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 5000
        return cache
    }()

    private static func readPsalmChapter(_ title: String) -> Int? {
        guard let range = title.range(
            of: "시편\\s*\\d{1,3}\\s*[편장]",
            options: .regularExpression
        ) else { return nil }

        guard let number = Int(title[range].filter(\.isNumber)),
              (1...Psalms.chapterCount).contains(number) else { return nil }
        return number
    }
}

// MARK: - Any passage

extension ScriptureReference {

    /// A reference found in a video title.
    struct Passage: Equatable, Identifiable {
        /// So a passage can be presented as a sheet directly.
        var id: String { esvQuery }

        let koreanBook: String
        let englishBook: String
        let chapter: Int
        /// "46-57" when the title gives verses, nil for a whole chapter.
        let verses: String?

        var display: String {
            let base = "\(koreanBook) \(chapter)"
            guard let verses else { return base + "장" }
            return base + ":" + verses
        }

        /// ESV's own reference syntax.
        var esvQuery: String {
            let base = "\(englishBook) \(chapter)"
            guard let verses else { return base }
            return base + ":" + verses
        }

        var isPsalms: Bool { englishBook == "Psalm" }

        /// The book's code: its file in the bundle, its page on the Society's
        /// site.
        var bookCode: String? { ScriptureReference.bookCodes[englishBook] }

        /// The verses the reference names; nil for a whole chapter.
        var verseRange: ClosedRange<Int>? {
            guard let verses else { return nil }
            let ends = verses.split(separator: "-").compactMap { Int($0) }
            guard let first = ends.first, let last = ends.last, first <= last else { return nil }
            return first...last
        }

        /// This passage on 대한성서공회's own reading site, with its verses
        /// marked; nil for a book the table does not know.
        func page(in bible: OfficialBible) -> URL? {
            guard let code = bookCode else { return nil }
            let chapterCode = "\(code).\(chapter)"
            var reference = chapterCode
            if let verses {
                let ends = verses.split(separator: "-")
                if let first = ends.first, let last = ends.last {
                    reference = "\(chapterCode).\(first)-\(chapterCode).\(last)"
                }
            }
            return URL(string: "https://bible.bskorea.or.kr/bible/\(bible.rawValue)/\(reference)")
        }
    }

    /// 개역개정 and 새번역, read on 대한성서공회's site.
    ///
    /// Linked, not shown here. The Society owns both, publishes no API, and
    /// asks a licence for text served in an app (₩1,000,000 a year and up,
    /// by translation and downloads); its FAQ says a link to its reading site
    /// is free. So none of their text may ever be fetched, kept or drawn by
    /// this app, and a link stays a link until a licence says otherwise.
    /// See bskorea.or.kr's 저작권 FAQ and 허가조건 및 사용료.
    enum OfficialBible: String, CaseIterable, Identifiable {
        case revised = "NKRV"
        case newStandard = "RNKSV"

        var id: String { rawValue }

        var name: String {
            switch self {
            case .revised: return "개역개정"
            case .newStandard: return "새번역"
            }
        }
    }

    /// The book codes, by the English name `books` maps to.
    private static let bookCodes: [String: String] = [
        "Genesis":"GEN","Exodus":"EXO","Leviticus":"LEV","Numbers":"NUM","Deuteronomy":"DEU",
        "Joshua":"JOS","Judges":"JDG","Ruth":"RUT","1 Samuel":"1SA","2 Samuel":"2SA",
        "1 Kings":"1KI","2 Kings":"2KI","1 Chronicles":"1CH","2 Chronicles":"2CH","Ezra":"EZR",
        "Nehemiah":"NEH","Esther":"EST","Job":"JOB","Psalm":"PSA","Proverbs":"PRO",
        "Ecclesiastes":"ECC","Song of Solomon":"SNG","Isaiah":"ISA","Jeremiah":"JER",
        "Lamentations":"LAM","Ezekiel":"EZK","Daniel":"DAN","Hosea":"HOS","Joel":"JOL",
        "Amos":"AMO","Obadiah":"OBA","Jonah":"JON","Micah":"MIC","Nahum":"NAM",
        "Habakkuk":"HAB","Zephaniah":"ZEP","Haggai":"HAG","Zechariah":"ZEC","Malachi":"MAL",
        "Matthew":"MAT","Mark":"MRK","Luke":"LUK","John":"JHN","Acts":"ACT","Romans":"ROM",
        "1 Corinthians":"1CO","2 Corinthians":"2CO","Galatians":"GAL","Ephesians":"EPH",
        "Philippians":"PHP","Colossians":"COL","1 Thessalonians":"1TH","2 Thessalonians":"2TH",
        "1 Timothy":"1TI","2 Timothy":"2TI","Titus":"TIT","Philemon":"PHM","Hebrews":"HEB",
        "James":"JAS","1 Peter":"1PE","2 Peter":"2PE","1 John":"1JN","2 John":"2JN",
        "3 John":"3JN","Jude":"JUD","Revelation":"REV"
    ]

    /// Korean book names as the church actually writes them, mapped to what
    /// Crossway's API expects.
    ///
    /// Longest-first matching matters: 사사기 must be tried before 사기 would
    /// ever be, and 요한일서 before 요한.
    private static let books: [(korean: String, english: String)] = [
        ("창세기","Genesis"),("출애굽기","Exodus"),("레위기","Leviticus"),("민수기","Numbers"),
        ("신명기","Deuteronomy"),("여호수아","Joshua"),("사사기","Judges"),("룻기","Ruth"),
        ("사무엘상","1 Samuel"),("사무엘하","2 Samuel"),("열왕기상","1 Kings"),("열왕기하","2 Kings"),
        ("역대상","1 Chronicles"),("역대하","2 Chronicles"),("에스라","Ezra"),("느헤미야","Nehemiah"),
        ("에스더","Esther"),("욥기","Job"),("시편","Psalm"),("잠언","Proverbs"),
        ("전도서","Ecclesiastes"),("아가","Song of Solomon"),("이사야","Isaiah"),("예레미야애가","Lamentations"),
        ("예레미야","Jeremiah"),("에스겔","Ezekiel"),("다니엘","Daniel"),("호세아","Hosea"),
        ("요엘","Joel"),("아모스","Amos"),("오바댜","Obadiah"),("요나","Jonah"),
        ("미가","Micah"),("나훔","Nahum"),("하박국","Habakkuk"),("스바냐","Zephaniah"),
        ("학개","Haggai"),("스가랴","Zechariah"),("말라기","Malachi"),
        ("마태복음","Matthew"),("마가복음","Mark"),("누가복음","Luke"),("요한계시록","Revelation"),
        ("요한복음","John"),("사도행전","Acts"),("로마서","Romans"),
        ("고린도전서","1 Corinthians"),("고린도후서","2 Corinthians"),("갈라디아서","Galatians"),
        ("에베소서","Ephesians"),("빌립보서","Philippians"),("골로새서","Colossians"),
        ("데살로니가전서","1 Thessalonians"),("데살로니가후서","2 Thessalonians"),
        ("디모데전서","1 Timothy"),("디모데후서","2 Timothy"),("디도서","Titus"),
        ("빌레몬서","Philemon"),("히브리서","Hebrews"),("야고보서","James"),
        ("베드로전서","1 Peter"),("베드로후서","2 Peter"),
        ("요한일서","1 John"),("요한이서","2 John"),("요한삼서","3 John"),("유다서","Jude"),
        // Short forms the church uses in its own titles: "(수 7:1-26)".
        ("수","Joshua"),("삿","Judges"),("창","Genesis"),("출","Exodus"),("레","Leviticus"),
        ("민","Numbers"),("신","Deuteronomy"),("삼상","1 Samuel"),("삼하","2 Samuel"),
        ("왕상","1 Kings"),("왕하","2 Kings"),("대상","1 Chronicles"),("대하","2 Chronicles"),
        ("느","Nehemiah"),("욥","Job"),("시","Psalm"),("잠","Proverbs"),("전","Ecclesiastes"),
        ("사","Isaiah"),("렘","Jeremiah"),("겔","Ezekiel"),("단","Daniel"),
        ("마","Matthew"),("막","Mark"),("눅","Luke"),("요","John"),("행","Acts"),
        ("롬","Romans"),("고전","1 Corinthians"),("고후","2 Corinthians"),("갈","Galatians"),
        ("엡","Ephesians"),("빌","Philippians"),("골","Colossians"),("히","Hebrews"),
        ("약","James"),("벧전","1 Peter"),("벧후","2 Peter"),("계","Revelation")
    ]

    /// The books with their expressions, built once. Longest names first
    /// so a short form never shadows a full one.
    private static let matchers: [(book: (korean: String, english: String), regex: NSRegularExpression)] =
        books.sorted { $0.korean.count > $1.korean.count }.compactMap { book in
            let pattern = NSRegularExpression.escapedPattern(for: book.korean)
                // The en-dash is what these titles actually use for ranges.
                + "\\s*(\\d{1,3})(?:\\s*[:장]\\s*(\\d{1,3}(?:\\s*[-–—]\\s*\\d{1,3})?))?"
            return (try? NSRegularExpression(pattern: pattern)).map { (book, $0) }
        }

    /// What a title was read as, the titles with no passage included: those
    /// are the costly ones, every book tried and none found.
    private final class Reading {
        let passage: Passage?
        init(_ passage: Passage?) { self.passage = passage }
    }

    nonisolated(unsafe) private static let readings: NSCache<NSString, Reading> = {
        let cache = NSCache<NSString, Reading>()
        cache.countLimit = 5000
        return cache
    }()

    // MARK: - A reference typed into a search

    /// The books in their order, by code: for search results read in the
    /// Bible's own order.
    static let canonicalCodes: [String] = [
        "GEN","EXO","LEV","NUM","DEU","JOS","JDG","RUT","1SA","2SA","1KI","2KI","1CH","2CH",
        "EZR","NEH","EST","JOB","PSA","PRO","ECC","SNG","ISA","JER","LAM","EZK","DAN","HOS",
        "JOL","AMO","OBA","JON","MIC","NAM","HAB","ZEP","HAG","ZEC","MAL",
        "MAT","MRK","LUK","JHN","ACT","ROM","1CO","2CO","GAL","EPH","PHP","COL","1TH","2TH",
        "1TI","2TI","TIT","PHM","HEB","JAS","1PE","2PE","1JN","2JN","3JN","JUD","REV"
    ]

    /// Short forms for a search box only — 「룻 1」「요일 4:8」. Not for
    /// titles: 「에」「나」「말」 come before a number in ordinary titles
    /// (「주일에 11.15」 would be Esther).
    private static let typedShortForms: [(korean: String, english: String)] = [
        ("룻","Ruth"),("스","Ezra"),("에","Esther"),("아","Song of Solomon"),("애","Lamentations"),
        ("호","Hosea"),("욜","Joel"),("암","Amos"),("옵","Obadiah"),("욘","Jonah"),("미","Micah"),
        ("나","Nahum"),("합","Habakkuk"),("습","Zephaniah"),("학","Haggai"),("슥","Zechariah"),
        ("말","Malachi"),("살전","1 Thessalonians"),("살후","2 Thessalonians"),("딤전","1 Timothy"),
        ("딤후","2 Timothy"),("딛","Titus"),("몬","Philemon"),("요일","1 John"),("요이","2 John"),
        ("요삼","3 John"),("유","Jude"),("시편","Psalm")
    ]

    /// Every full Korean name, one per book.
    private static var fullNames: [(korean: String, english: String)] {
        books.filter { $0.korean.count >= 2 && bookCodes[$0.english] != nil }
            .reduce(into: [(korean: String, english: String)]()) { out, book in
                if !out.contains(where: { $0.english == book.english }) { out.append(book) }
            }
    }

    /// The names a search box takes, longest first: full and short Korean
    /// names, and English ones — 「John」「1 John」「Psalms」.
    private static let typedNames: [(name: String, english: String)] = {
        var names = books.map { (name: $0.korean, english: $0.english) }
            + typedShortForms.map { (name: $0.korean, english: $0.english) }
        names += bookCodes.keys.map { (name: $0.lowercased(), english: $0) }
        names.append((name: "psalms", english: "Psalm"))
        return names.sorted { $0.name.count > $1.name.count }
    }()

    nonisolated(unsafe) private static let typedRest = try! NSRegularExpression(
        pattern: #"^\s*(\d{1,3})\s*(?:장|편)?\s*(?::?\s*(\d{1,3}(?:\s*[-–—~]\s*\d{1,3})?)\s*절?)?\s*$"#)

    /// The passage a search names — the whole query, not a reference found
    /// inside it: 「요 3:16」「요한복음 3장 16-18절」「시편 23편」「롬8」
    /// 「1 John 4:8」. A full book name alone is its first chapter; a short
    /// form alone, or any other word, is nothing.
    static func lookUp(_ query: String) -> Passage? {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return nil }
        let lowered = typed.lowercased()
        for entry in typedNames where lowered.hasPrefix(entry.name) {
            let rest = String(lowered.dropFirst(entry.name.count))
            guard let korean = fullNames.first(where: { $0.english == entry.english })?.korean else { continue }
            if rest.trimmingCharacters(in: .whitespaces).isEmpty {
                // 「요한복음」 alone: its first chapter. 「요」 alone: nothing.
                guard entry.name == korean || entry.name == entry.english.lowercased() else { continue }
                return Passage(koreanBook: korean, englishBook: entry.english, chapter: 1, verses: nil)
            }
            let ns = rest as NSString
            guard let match = typedRest.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)),
                  let chapter = Int(ns.substring(with: match.range(at: 1))), chapter > 0 else { continue }
            var verses: String?
            if match.range(at: 2).location != NSNotFound {
                verses = ns.substring(with: match.range(at: 2))
                    .replacingOccurrences(of: "[–—~]", with: "-", options: .regularExpression)
                    .replacingOccurrences(of: " ", with: "")
            }
            return Passage(koreanBook: korean, englishBook: entry.english, chapter: chapter, verses: verses)
        }
        return nil
    }

    /// Books whose Korean name starts with what is typed — 「요한」 →
    /// 요한복음, 요한일서… — for the search box's suggestions, in order.
    static func books(startingWith typed: String) -> [String] {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, typed.rangeOfCharacter(from: .decimalDigits) == nil else { return [] }
        return canonicalCodes.compactMap(koreanName).filter { $0.hasPrefix(typed) && $0 != typed }
    }

    /// A book's full Korean name by its code: 「JHN」 → 요한복음.
    static func koreanName(_ code: String) -> String? {
        guard let english = bookCodes.first(where: { $0.value == code })?.key else { return nil }
        return fullNames.first { $0.english == english }?.korean
    }

    /// Chapters in each book, as the Korean Bible numbers them — checked
    /// against the bundled 개역한글 (Tools/check-scripture-reference.swift).
    static let chapterCounts: [String: Int] = [
        "GEN":50,"EXO":40,"LEV":27,"NUM":36,"DEU":34,"JOS":24,"JDG":21,"RUT":4,"1SA":31,"2SA":24,
        "1KI":22,"2KI":25,"1CH":29,"2CH":36,"EZR":10,"NEH":13,"EST":10,"JOB":42,"PSA":150,"PRO":31,
        "ECC":12,"SNG":8,"ISA":66,"JER":52,"LAM":5,"EZK":48,"DAN":12,"HOS":14,"JOL":3,"AMO":9,
        "OBA":1,"JON":4,"MIC":7,"NAM":3,"HAB":3,"ZEP":3,"HAG":2,"ZEC":14,"MAL":4,
        "MAT":28,"MRK":16,"LUK":24,"JHN":21,"ACT":28,"ROM":16,"1CO":16,"2CO":13,"GAL":6,"EPH":6,
        "PHP":4,"COL":4,"1TH":5,"2TH":3,"1TI":6,"2TI":4,"TIT":3,"PHM":1,"HEB":13,"JAS":5,
        "1PE":5,"2PE":3,"1JN":5,"2JN":1,"3JN":1,"JUD":1,"REV":22
    ]

    /// A passage by its book's code.
    static func passage(code: String, chapter: Int, verses: String?) -> Passage? {
        guard let english = bookCodes.first(where: { $0.value == code })?.key,
              let korean = fullNames.first(where: { $0.english == english })?.korean else { return nil }
        return Passage(koreanBook: korean, englishBook: english, chapter: chapter, verses: verses)
    }

    /// Pulls a reference out of a title like
    /// "[모닝워십] 화, 9.22.2026 욕심쟁이 세상 (사사기 9:46–57) @…".
    static func passage(in title: String) -> Passage? {
        if let known = readings.object(forKey: title as NSString) { return known.passage }
        let passage = read(title)
        readings.setObject(Reading(passage), forKey: title as NSString)
        return passage
    }

    private static func read(_ title: String) -> Passage? {
        let ns = title as NSString
        for (book, regex) in matchers {
            guard let match = regex.firstMatch(
                in: title, range: NSRange(location: 0, length: ns.length)
            ) else { continue }

            guard let chapter = Int(ns.substring(with: match.range(at: 1))) else { continue }
            var verses: String?
            if match.range(at: 2).location != NSNotFound {
                verses = ns.substring(with: match.range(at: 2))
                    .replacingOccurrences(of: "–", with: "-")
                    .replacingOccurrences(of: "—", with: "-")
                    .replacingOccurrences(of: " ", with: "")
            }
            return Passage(
                koreanBook: book.korean,
                englishBook: book.english,
                chapter: chapter,
                verses: verses
            )
        }
        return readBracketedShort(title)
    }

    /// The short forms kept out of titles (typedShortForms), read where a
    /// title sets one in brackets with chapter and verse — 「(룻 3:7-11)」.
    /// That is how a church writes Ruth, and no ordinary word before a
    /// number stands like that: 「주일에 11.15」 has no bracket before 에
    /// and no colon after 11.
    ///
    /// Without it a Sunday on Ruth had no passage at all, and a morning
    /// service on Ruth could not be told to follow the day's reading.
    nonisolated(unsafe) private static let bracketedShort: NSRegularExpression? = {
        let names = typedShortForms.map(\.korean).filter { $0 != "시편" }
            .sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        return try? NSRegularExpression(
            pattern: "[(\\[（]\\s*(\(names))\\s*(\\d{1,3})\\s*:\\s*(\\d{1,3}(?:\\s*[-–—]\\s*\\d{1,3})?)")
    }()

    private static func readBracketedShort(_ title: String) -> Passage? {
        let ns = title as NSString
        guard let regex = bracketedShort,
              let match = regex.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)),
              let chapter = Int(ns.substring(with: match.range(at: 2))) else { return nil }
        let short = ns.substring(with: match.range(at: 1))
        guard let english = typedShortForms.first(where: { $0.korean == short })?.english,
              let korean = fullNames.first(where: { $0.english == english })?.korean else { return nil }
        let verses = ns.substring(with: match.range(at: 3))
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: " ", with: "")
        return Passage(koreanBook: korean, englishBook: english, chapter: chapter, verses: verses)
    }
}
