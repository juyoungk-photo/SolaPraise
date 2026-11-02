//
//  MemberRename.swift
//  SolaPraise
//
//  A member changing the name the team sees them by — 설정 › 교회 계정.
//
//  WHY IT IS MORE THAN ONE CELL: the sheet knows a person by their name in
//  three places — the Members tab (address → name), the 응답 tab's column
//  header (their answers), and the Schedule cells a leader typed (their
//  parts). Changing only the Members cell left the answers in a column
//  under the old name and the parts on Schedule under it too: the app,
//  matching by the roster's name, then saw nobody answered and nobody
//  assigned. So the header moves with it, and so do the Schedule cells of
//  services still to come — past ones are left as the record they are.
//
//  Only a name that is theirs exactly (spaces aside) is changed: renaming
//  「주영」 leaves 「김주영」 alone, and the other names in a cell, and the
//  marks between them, stay as typed.
//
//  Pure, so it is checked (Tools/check-member-rename.swift).
//

import Foundation

enum MemberRename {

    /// The marks a Schedule cell separates names by — TeamSheet.names(inCell:).
    static let separators = CharacterSet(charactersIn: ",/·、&\n")

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
    }

    /// The cell with `old` changed to `new`, or nil when it does not hold
    /// `old` — then nothing is written.
    static func cell(_ cell: String, renaming old: String, to new: String) -> String? {
        let target = key(old)
        let replacement = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !replacement.isEmpty else { return nil }
        var out = ""
        var piece = ""
        var changed = false
        func flush() {
            if key(piece) == target {
                // The spaces around it kept, so 「A, 주영」 stays 「A, 새이름」.
                let lead = piece.prefix { $0.isWhitespace }
                let trail = String(piece.reversed().prefix { $0.isWhitespace }.reversed())
                out += lead + replacement + trail
                changed = true
            } else {
                out += piece
            }
            piece = ""
        }
        for character in cell {
            if character.unicodeScalars.allSatisfy(separators.contains) {
                flush()
                out.append(character)
            } else {
                piece.append(character)
            }
        }
        flush()
        return changed ? out : nil
    }

    /// Why a new name cannot be used, or nil when it can. `others` are the
    /// roster's other names: two people under one name would share every
    /// answer and part.
    static func problem(with new: String, old: String, others: [String]) -> String? {
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "이름을 적어 주세요." }
        if name == old.trimmingCharacters(in: .whitespacesAndNewlines) { return "지금 이름과 같습니다." }
        if name.unicodeScalars.contains(where: separators.contains) {
            return "이름에 , / · & 는 쓸 수 없습니다 — 시트의 배정 칸에서 이름을 나누는 표시입니다."
        }
        if others.contains(where: { key($0) == key(name) }) { return "명단에 같은 이름이 이미 있습니다." }
        return nil
    }
}
