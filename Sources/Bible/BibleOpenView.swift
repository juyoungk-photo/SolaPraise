//
//  BibleOpenView.swift
//  SolaPraise
//
//  성경 펴기: the Bible opened the way a printed one is — a book, then a
//  chapter, then the verse — or straight to 「요 3:16」 typed in the 말씀
//  search. The chapter reads in 개역한글 from the bundle, verse numbered,
//  the verse asked for marked and scrolled to; the next and the chapter
//  before are a tap away, across books too. 개역개정·새번역 are links to
//  대한성서공회's own site, as everywhere (OfficialBibleLinks).
//
//  WHY: the 말씀 tab had a daily psalm and channels, and no way to open a
//  chapter of the Bible (user, 2026-11-20: 「장 절을 찾아가는거야 — 성경을
//  펴는 것처럼」). Not a word search: finding a place.
//
//  One layout on both devices: the book grid takes more columns on an
//  iPad, and the text keeps a reading width.
//

import SwiftUI

/// A place in the Bible: a book, a chapter, the verses asked for.
struct BibleSpot: Hashable {
    let code: String
    let chapter: Int
    var verses: ClosedRange<Int>? = nil

    init(code: String, chapter: Int, verses: ClosedRange<Int>? = nil) {
        self.code = code
        self.chapter = chapter
        self.verses = verses
    }

    init?(_ passage: ScriptureReference.Passage) {
        guard let code = passage.bookCode else { return nil }
        self.init(code: code, chapter: passage.chapter, verses: passage.verseRange)
    }

    var name: String { ScriptureReference.koreanName(code) ?? code }
    var title: String { "\(name) \(chapter)\(code == "PSA" ? "편" : "장")" }
    var passage: ScriptureReference.Passage? {
        ScriptureReference.passage(code: code, chapter: chapter,
                                   verses: verses.map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" })
    }

    /// The chapter after, or before — into the next book, or the one before.
    func moved(by step: Int) -> BibleSpot? {
        let codes = ScriptureReference.canonicalCodes
        guard let at = codes.firstIndex(of: code) else { return nil }
        let count = ScriptureReference.chapterCounts[code] ?? 1
        let next = chapter + step
        if (1...count).contains(next) { return BibleSpot(code: code, chapter: next) }
        let book = at + step
        guard codes.indices.contains(book) else { return nil }
        let other = codes[book]
        return BibleSpot(code: other, chapter: step > 0 ? 1 : (ScriptureReference.chapterCounts[other] ?? 1))
    }

    /// Kept as 「JHN|3」, for 「이어 읽기」.
    var stored: String { "\(code)|\(chapter)" }
    init?(stored: String) {
        let parts = stored.split(separator: "|")
        guard parts.count == 2, let chapter = Int(parts[1]),
              ScriptureReference.chapterCounts[String(parts[0])] != nil else { return nil }
        self.init(code: String(parts[0]), chapter: chapter)
    }
}

/// A book picked, its chapters to choose from.
private struct BiblePickedBook: Hashable { let code: String }

struct BibleOpenView: View {
    /// Opened straight onto a passage — 「요 3:16」 typed in the 말씀 search.
    var start: BibleSpot? = nil
    /// Or onto a book's chapters — 「요한복음」 picked there.
    var startBook: String? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("bible.lastOpened") private var lastOpened = ""
    @AppStorage("bible.testament") private var testament = 0
    @State private var path = NavigationPath()
    @State private var typed = ""

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let last = BibleSpot(stored: lastOpened) {
                        Button { path.append(last) } label: {
                            Label("이어 읽기 · \(last.title)", systemImage: "bookmark")
                                .font(.dense(.subheadline).weight(.medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
                        }
                        .buttonStyle(.plain)
                    }
                    Picker("성경", selection: $testament) {
                        Text("구약").tag(0)
                        Text("신약").tag(1)
                    }
                    .pickerStyle(.segmented)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeClass == .regular ? 120 : 96), spacing: 8)], spacing: 8) {
                        ForEach(books, id: \.self) { code in
                            Button { path.append(BiblePickedBook(code: code)) } label: {
                                Text(ScriptureReference.koreanName(code) ?? code)
                                    .font(.dense(.subheadline))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("성경 펴기")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("요 3:16 · 롬 8 · 시편 23편"))
            .searchSuggestions { BibleJumpSuggestions(typed: typed) { open($0) } }
            .onSubmit(of: .search) {
                if let spot = ScriptureReference.lookUp(typed).flatMap(BibleSpot.init) { open(spot) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
            .navigationDestination(for: BiblePickedBook.self) { book in
                BibleChapterGrid(code: book.code) { path.append($0) }
            }
            .navigationDestination(for: BibleSpot.self) { spot in
                BibleChapterView(spot: spot) { lastOpened = $0.stored }
            }
        }
        .onAppear {
            guard path.isEmpty else { return }
            if let startBook { path.append(BiblePickedBook(code: startBook)) }
            if let start { path.append(start) }
        }
    }

    private var books: [String] {
        let codes = ScriptureReference.canonicalCodes
        return testament == 0 ? Array(codes.prefix(39)) : Array(codes.dropFirst(39))
    }

    private func open(_ spot: BibleSpot) {
        typed = ""
        path.append(spot)
    }
}

/// What a typed reference opens, or the books its letters start: 「요한」
/// → 요한복음, 요한일서….
struct BibleJumpSuggestions: View {
    let typed: String
    let open: (BibleSpot) -> Void

    var body: some View {
        if let passage = ScriptureReference.lookUp(typed), let spot = BibleSpot(passage) {
            Button { open(spot) } label: {
                Label("\(passage.display) 열기", systemImage: "book")
            }
        } else {
            ForEach(ScriptureReference.books(startingWith: typed), id: \.self) { name in
                Label(name, systemImage: "book.closed").searchCompletion(name + " ")
            }
        }
    }
}

/// A book's chapters, as numbers to tap.
struct BibleChapterGrid: View {
    let code: String
    let open: (BibleSpot) -> Void

    var body: some View {
        let count = ScriptureReference.chapterCounts[code] ?? 1
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                ForEach(1...count, id: \.self) { chapter in
                    Button { open(BibleSpot(code: code, chapter: chapter)) } label: {
                        Text("\(chapter)")
                            .font(.dense(.body).monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .navigationTitle(ScriptureReference.koreanName(code) ?? code)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One chapter in 개역한글: the verses asked for marked and scrolled to,
/// the chapter before and after a tap away.
struct BibleChapterView: View {
    @State var spot: BibleSpot
    /// Told of each chapter opened, for 「이어 읽기」.
    var onOpen: (BibleSpot) -> Void = { _ in }

    @StateObject private var store = BibleStore()
    @State private var verses: [BibleVerse] = []
    @State private var failure: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let failure {
                        Text(failure).font(.dense(.footnote)).foregroundStyle(.secondary)
                    }
                    ForEach(verses) { verse in
                        let marked = spot.verses?.contains(verse.number) == true
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(verse.number)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(marked ? Color.accentColor : .secondary)
                                .frame(minWidth: 24, alignment: .trailing)
                            Text(verse.text)
                                .font(.body)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(marked ? Color.accentColor.opacity(0.12) : .clear))
                        .id(verse.number)
                    }
                    if !verses.isEmpty {
                        if let passage = spot.passage { OfficialBibleLinks(passage: passage).padding(.top, 8) }
                        ScriptureAttribution(translation: .krv)
                        HStack {
                            if let before = spot.moved(by: -1) {
                                Button { spot = before } label: { Label(before.title, systemImage: "chevron.left") }
                            }
                            Spacer()
                            if let after = spot.moved(by: 1) {
                                Button { spot = after } label: {
                                    Label(after.title, systemImage: "chevron.right").labelStyle(TrailingIconLabelStyle())
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.dense(.subheadline))
                        .padding(.top, 8)
                    }
                }
                .padding(16)
                // A reading width on an iPad, the text not a line across
                // the whole screen.
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .task(id: spot) {
                load()
                onOpen(spot)
                // To the verse asked for; a new chapter from its top.
                try? await Task.sleep(for: .milliseconds(50))
                if let first = spot.verses?.lowerBound ?? verses.first?.number {
                    proxy.scrollTo(first, anchor: .top)
                }
            }
        }
        .navigationTitle(spot.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { if let before = spot.moved(by: -1) { spot = before } } label: { Image(systemName: "chevron.left") }
                    .disabled(spot.moved(by: -1) == nil)
                    .accessibilityLabel("앞 장")
                Button { if let after = spot.moved(by: 1) { spot = after } } label: { Image(systemName: "chevron.right") }
                    .disabled(spot.moved(by: 1) == nil)
                    .accessibilityLabel("다음 장")
            }
        }
    }

    private func load() {
        guard let chapter = ScriptureReference.passage(code: spot.code, chapter: spot.chapter, verses: nil) else {
            failure = "이 책을 찾을 수 없습니다."
            return
        }
        do {
            verses = try store.krvPassage(chapter)
            failure = nil
        } catch {
            verses = []
            failure = error.localizedDescription
        }
    }
}

/// The icon after the words: 「요한복음 4장 ›」.
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}
