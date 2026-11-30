//
//  WordStores.swift
//  SolaPraise
//
//  What the 말씀 tab keeps of the reader's own: the 묵상 notes and the
//  verses being memorised. Each in a file of its own under Application
//  Support, on this device only — written whole at each change, which at
//  a few hundred short notes is nothing.
//
//  The rules of both — which note is which day's, which verse is said
//  next — are in MeditationNotes and MemoryVerses, where they are checked
//  without the app.
//

import Foundation

/// A small list kept as one JSON file.
private enum WordFile {
    static func url(_ name: String) -> URL? {
        guard let folder = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true) else { return nil }
        return folder.appendingPathComponent(name)
    }

    static func read<Value: Decodable>(_ name: String, as type: Value.Type) -> Value? {
        guard let url = url(name), let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func write<Value: Encodable>(_ value: Value, to name: String) {
        guard let url = url(name) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - 묵상

@MainActor
final class MeditationStore: ObservableObject {
    static let shared = MeditationStore()

    /// Every note, by its key (MeditationNotes.key).
    @Published private(set) var notes: [String: MeditationNote] = [:]

    private static let file = "word-meditations.json"

    private init() {
        notes = Dictionary((WordFile.read(Self.file, as: [MeditationNote].self) ?? []).map { ($0.id, $0) },
                           uniquingKeysWith: { first, _ in first })
        #if DEBUG
        if DebugHarness.wordSeed { seedSample(sunday: WordWeek.sunday(of: Date())) }
        #endif
    }

    func note(_ kind: MeditationNote.Kind, on day: Date) -> MeditationNote? {
        notes[MeditationNotes.key(kind, day: MeditationNotes.dayKey(day))]
    }

    /// Keeps what was written for a day; nothing written takes the note
    /// away. What it was written on is kept beside it, as it was called
    /// then — the video may be gone from the feed when it is read back.
    func keep(_ text: String, kind: MeditationNote.Kind, on day: Date, passage: String?, heading: String?) {
        let name = MeditationNotes.dayKey(day)
        let key = MeditationNotes.key(kind, day: name)
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if written.isEmpty {
            guard notes[key] != nil else { return }
            notes[key] = nil
        } else {
            guard notes[key]?.text != written else { return }
            notes[key] = MeditationNote(kind: kind, day: name,
                                        passage: passage ?? notes[key]?.passage,
                                        heading: heading ?? notes[key]?.heading,
                                        text: written, editedAt: Date())
        }
        WordFile.write(notes.values.sorted { $0.id < $1.id }, to: Self.file)
    }

    #if DEBUG
    /// -uiTestWordSeed: a week with something written on it, for looking
    /// at the tab populated. In memory only — nothing is written.
    func seedSample(sunday: Date) {
        let days = WordWeek.days(from: sunday)
        func put(_ kind: MeditationNote.Kind, _ offset: Int, _ passage: String, _ heading: String, _ text: String) {
            guard days.indices.contains(offset) else { return }
            let name = MeditationNotes.dayKey(days[offset])
            notes[MeditationNotes.key(kind, day: name)] = MeditationNote(
                kind: kind, day: name, passage: passage, heading: heading, text: text, editedAt: Date())
        }
        put(.sunday, 0, "룻 3:7-11", "빈손에서 풍성함으로", "빈손으로 돌아온 나오미의 품에 아이가 안긴다. 내가 비었다고 여긴 자리가 하나님이 채우실 자리.")
        put(.daily, 0, "이사야 41:21-29", "무능하고 허망한 우상들", "내가 기대는 것들이 정말 대답할 수 있는가.")
        put(.daily, 1, "이사야 42:1-25", "내가 붙드는 나의 종", "상한 갈대를 꺾지 않으시는 분 — 주일에 들은 헤세드와 같은 손길.")
    }
    #endif
}

// MARK: - 암송

@MainActor
final class MemoryVerseStore: ObservableObject {
    static let shared = MemoryVerseStore()

    /// In the order added.
    @Published private(set) var verses: [MemoryVerse] = []

    private static let file = "word-memory-verses.json"

    private init() {
        verses = WordFile.read(Self.file, as: [MemoryVerse].self) ?? []
        #if DEBUG
        if DebugHarness.wordSeed { seedSample() }
        #endif
    }

    var learning: MemoryVerse? { MemoryVerses.learning(verses) }
    var toRecall: MemoryVerse? { MemoryVerses.toRecall(verses) }

    func verse(_ id: String) -> MemoryVerse? { verses.first { $0.id == id } }

    /// Adds a passage to learn. False when it is here already.
    @discardableResult
    func add(_ passage: ScriptureReference.Passage) -> Bool {
        guard let code = passage.bookCode else { return false }
        let verse = MemoryVerse(code: code, chapter: passage.chapter, verses: passage.verses, addedAt: Date())
        guard !verses.contains(where: { $0.id == verse.id }) else { return false }
        verses.append(verse)
        save()
        return true
    }

    func remove(_ id: String) {
        verses.removeAll { $0.id == id }
        save()
    }

    /// 「외웠어요」, and back to learning it.
    func setMemorized(_ memorized: Bool, id: String) {
        change(id) { verse in
            verse.memorizedAt = memorized ? (verse.memorizedAt ?? Date()) : nil
            if !memorized {
                verse.recalledAt = nil
                verse.recalls = 0
            }
        }
    }

    /// Said again today.
    func recalled(_ id: String) {
        change(id) { verse in
            verse.recalledAt = Date()
            verse.recalls += 1
        }
    }

    func setOwnText(_ text: String, id: String) {
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        change(id) { $0.ownText = written.isEmpty ? nil : written }
    }

    private func change(_ id: String, _ edit: (inout MemoryVerse) -> Void) {
        guard let at = verses.firstIndex(where: { $0.id == id }) else { return }
        var verse = verses[at]
        edit(&verse)
        guard verse != verses[at] else { return }
        verses[at] = verse
        save()
    }

    private func save() { WordFile.write(verses, to: Self.file) }

    #if DEBUG
    /// -uiTestWordSeed: one verse being learnt and two learnt, in memory.
    func seedSample() {
        let day: TimeInterval = 86400
        verses = [
            MemoryVerse(code: "ISA", chapter: 41, verses: "10", addedAt: Date().addingTimeInterval(-2 * day)),
            MemoryVerse(code: "PSA", chapter: 23, verses: "1-3", addedAt: Date().addingTimeInterval(-20 * day),
                        memorizedAt: Date().addingTimeInterval(-12 * day), recalledAt: Date().addingTimeInterval(-5 * day), recalls: 2),
            MemoryVerse(code: "RUT", chapter: 1, verses: "16", addedAt: Date().addingTimeInterval(-12 * day),
                        memorizedAt: Date().addingTimeInterval(-6 * day)),
        ]
    }
    #endif
}

extension MemoryVerse {
    var passage: ScriptureReference.Passage? {
        ScriptureReference.passage(code: code, chapter: chapter, verses: verses)
    }

    /// 「이사야 41:10」
    var title: String { passage?.display ?? "\(code) \(chapter)" }
}
