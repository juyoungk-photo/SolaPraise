//
//  OfferingNote.swift
//  SolaPraise
//
//  헌금송: a song of the 순서 marked as the offering song, with who prays
//  the offering prayer — kept in the song's Notes cell on the team's sheet,
//  「헌금송 · 헌금기도: 이름」, beside whatever else the notes say.
//
//  WHY THE NOTES CELL: it is the team's, shared, and already read and
//  written per song. The team also marks it by writing 「헌금찬양」 in the
//  Order column, which is read too. The call said before the offering is
//  the church's own words and the same each week: a setting, not per song.
//
//  Pure, so what is read and written is checked without the app
//  (Tools/check-offering-note.swift).
//

import Foundation

enum OfferingNote {

    struct Parsed: Equatable {
        var isOffering: Bool
        /// Who prays the offering prayer: 「김선홍 형제님」.
        var prayer: String?
        /// The rest of the notes, as written.
        var rest: String?
    }

    /// The words a team marks it with. Not 「헌신찬양」: that is the response
    /// after the sermon, another song (DedicationNote).
    static let markers = ["헌금송", "헌금찬양", "헌금 찬양", "봉헌찬양", "봉헌송"]

    /// The call before the offering, until a team writes its own (설정).
    static let defaultCall = "헌금을 드림은 모든 것이 주님께로부터 왔음을 감사하는 믿음의 행위입니다. 자원함과 기쁨으로 드리는 성도님의 헌금은 주님께 영광이 될 뿐만 아니라, 우리 교회가 예수님의 대사명을 감당할 수 있도록 돕는 우리의 아름다운 동역입니다."

    static let callKey = "offering.call"

    /// The call as set on this device, or the default.
    static var call: String {
        let set = UserDefaults.standard.string(forKey: callKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return set?.isEmpty == false ? set! : defaultCall
    }

    /// Compiled once: read for every 순서 line drawn.
    private static let prayerPattern = try? NSRegularExpression(pattern: #"헌금\s*기도\s*(?:자)?\s*[:：]?\s*([^·\n,/|]+)"#)

    static func parse(notes: String?, orderLabel: String? = nil) -> Parsed {
        var text = (notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let labelled = orderLabel.map { label in markers.contains { label.contains($0) } || label.contains("헌금") } ?? false
        var isOffering = labelled

        var prayer: String?
        if let regex = Self.prayerPattern,
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text), let whole = Range(match.range, in: text) {
            let name = text[range].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { prayer = name }
            text.removeSubrange(whole)
            isOffering = true
        }
        for marker in markers where text.contains(marker) {
            isOffering = true
            text = text.replacingOccurrences(of: marker, with: " ")
        }
        let rest = text
            .components(separatedBy: CharacterSet(charactersIn: "·\n"))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,/|")) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return Parsed(isOffering: isOffering, prayer: prayer, rest: rest.isEmpty ? nil : rest)
    }

    /// The Notes cell for a song: 「헌금송 · 헌금기도: 이름 · the rest」, or
    /// just the rest when it is not the offering song. Nil when empty.
    /// - word: what the team calls it — 「헌신찬양」 for a song added as such.
    static func notes(isOffering: Bool, prayer: String?, rest: String?, word: String = "헌금송") -> String? {
        let name = prayer?.trimmingCharacters(in: .whitespaces)
        let parts = [isOffering ? word : nil,
                     isOffering && name?.isEmpty == false ? "헌금기도: \(name!)" : nil,
                     rest?.trimmingCharacters(in: .whitespaces)]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// 헌신찬양: the response sung after the sermon — often the 콘티's last song
/// — marked so in the song's notes or Order cell, as the church sheet
/// names it in its own column. Not the offering song.
enum DedicationNote {
    static let marker = "헌신찬양"

    static func isDedication(notes: String?, orderLabel: String? = nil) -> Bool {
        [notes, orderLabel].compactMap { $0 }.contains { text in
            text.replacingOccurrences(of: " ", with: "").contains(marker)
        }
    }
}

/// What a song of the 순서 is for — chosen in 곡 정보, written as the mark
/// in its Notes cell.
enum SongRole: Equatable {
    case plain
    case offering(prayer: String?)
    case dedication

    /// The role a song's notes (and Order cell) say it has.
    static func of(notes: String?, orderLabel: String? = nil) -> SongRole {
        let parsed = OfferingNote.parse(notes: notes, orderLabel: orderLabel)
        if parsed.isOffering { return .offering(prayer: parsed.prayer) }
        if DedicationNote.isDedication(notes: notes, orderLabel: orderLabel) { return .dedication }
        return .plain
    }

    /// The Notes cell with this role's mark and the rest of what the notes
    /// said — any earlier 헌금송 or 헌신찬양 mark taken out first, so a song
    /// moved from one to the other does not carry both.
    func notes(from current: String?) -> String? {
        let rest = DedicationNote.without(OfferingNote.parse(notes: current).rest)
        switch self {
        case .plain:
            return rest
        case .offering(let prayer):
            return OfferingNote.notes(isOffering: true, prayer: prayer, rest: rest)
        case .dedication:
            return [DedicationNote.marker, rest].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

extension DedicationNote {
    /// Notes less the 헌신찬양 mark; nil when that was all they held.
    static func without(_ notes: String?) -> String? {
        guard let notes else { return nil }
        let rest = notes.replacingOccurrences(of: #"헌신\s*찬양"#, with: "·", options: .regularExpression)
            .components(separatedBy: CharacterSet(charactersIn: "·\n"))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,/|")) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return rest.isEmpty ? nil : rest
    }
}
