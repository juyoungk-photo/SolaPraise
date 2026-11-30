//
//  MemoryVerses.swift
//  SolaPraise
//
//  암송: the verses a reader is learning by heart, and how one is hidden
//  a step at a time while it is learnt.
//
//  WHY: after the week's meditation, 「그 다음 중요하게 생각하는 게 말씀
//  암송」 (user, 2026-11-29). A verse met in Sunday's passage or a day's
//  reading is kept here, learnt in steps — read, half hidden, first
//  letters, all hidden — and, once learnt, brought back to be said again,
//  the one longest unsaid first.
//
//  The text shown is the bundled 개역한글, as every passage in the app is
//  (개역개정 and 새번역 are the Society's, read by link). A reader who
//  memorises in another translation types that wording in themselves; it
//  stays on the device.
//
//  Foundation only: checked in Tools/check-word-week.swift.
//

import Foundation

struct MemoryVerse: Codable, Equatable, Identifiable {
    /// The book's code: 「JHN」.
    var code: String
    var chapter: Int
    /// 「16」 or 「16-17」; nil for the whole chapter — a short psalm.
    var verses: String?
    var addedAt: Date
    /// When the reader said it was learnt. Nil while it is being learnt.
    var memorizedAt: Date?
    /// When it was last said again, once learnt.
    var recalledAt: Date?
    var recalls: Int = 0
    /// The wording the reader typed, in the translation they memorise in.
    var ownText: String?

    var id: String { "\(code).\(chapter).\(verses ?? "")" }
    var isMemorized: Bool { memorizedAt != nil }
}

enum MemoryVerses {

    /// The verse being learnt: the earliest added that is not yet learnt.
    static func learning(_ verses: [MemoryVerse]) -> MemoryVerse? {
        verses.filter { !$0.isMemorized }.min { $0.addedAt < $1.addedAt }
    }

    /// The learnt verse to say again today: the one longest unsaid — never
    /// said first, then by when. Nil when every one was said today, or
    /// none is learnt.
    static func toRecall(_ verses: [MemoryVerse], now: Date = Date(),
                         calendar: Calendar = .current) -> MemoryVerse? {
        let today = calendar.startOfDay(for: now)
        return verses
            .filter { verse in
                guard let learnt = verse.memorizedAt else { return false }
                // Not on the day it was learnt, and not twice a day.
                return (verse.recalledAt ?? learnt) < today
            }
            .min { ($0.recalledAt ?? $0.memorizedAt ?? .distantPast) < ($1.recalledAt ?? $1.memorizedAt ?? .distantPast) }
    }

    // MARK: - Hiding

    /// The steps a verse is learnt in.
    enum Stage: Int, CaseIterable, Identifiable {
        /// As it is written.
        case read
        /// Every other word hidden.
        case half
        /// The first letter of each word.
        case initials
        /// Nothing but where the words are.
        case hidden

        var id: Int { rawValue }
        var title: String {
            switch self {
            case .read: return "읽기"
            case .half: return "절반"
            case .initials: return "첫 글자"
            case .hidden: return "가리기"
            }
        }
    }

    /// What stands for a letter hidden.
    static let blank: Character = "○"

    /// `text` as a stage shows it: the words in their places, the letters
    /// of the hidden ones as blanks, every mark of punctuation left.
    ///
    /// 「하나님이 세상을 이처럼 사랑하사」
    ///     half      하나님이 ○○○ 이처럼 ○○○○
    ///     initials  하○○○ 세○○ 이○○ 사○○○
    ///     hidden    ○○○○ ○○○ ○○○ ○○○○
    ///
    /// `turn` moves which half is hidden, so that the second time through
    /// the other words are the ones to recall.
    static func mask(_ text: String, stage: Stage, turn: Int = 0) -> String {
        guard stage != .read else { return text }
        var out = ""
        var word = 0
        var inWord = false
        var letter = 0
        for character in text {
            guard character.isLetter || character.isNumber else {
                inWord = false
                out.append(character)
                continue
            }
            if !inWord {
                inWord = true
                word += 1
                letter = 0
            }
            letter += 1
            switch stage {
            case .read:
                out.append(character)
            case .half:
                out.append((word + turn) % 2 == 0 ? blank : character)
            case .initials:
                out.append(letter == 1 ? character : blank)
            case .hidden:
                out.append(blank)
            }
        }
        return out
    }
}
