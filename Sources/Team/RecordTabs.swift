//
//  RecordTabs.swift
//  SolaPraise
//
//  「앱 기록 탭 정리」: what the team sheet keeps only for the app, cut to
//  what the app still reads.
//
//  WHY: a member with only the sheet sees every tab, and a tab nobody reads
//  is a place to write an answer that goes nowhere (user, 2026-11-14):
//  - Signups, once answers moved to the 응답 tab, is history — and an
//    answer written there now is never read.
//  - 「교정_conflict…」 is what Sheets leaves when two devices add the same
//    tab at once: an empty copy, in plain view.
//  - 교정 rows of a chart's corrections (part 「all」 or 「pages:…」, in
//    XFDF) from before corrections went from stand to stand in the room;
//    nothing reads them now. Its page maps and 콘티s put up stay.
//
//  Signups goes only when the 응답 tab is in use and no answer on it is
//  for today or later — an answer still to come is never thrown away.
//  Rows of 교정 are blanked, not deleted, so the rows below keep their
//  numbers for a device that read them a moment ago.
//
//  Pure Foundation, so Tools/check-record-tabs.swift runs it.
//

import Foundation

enum RecordTabs {
    struct Plan: Equatable {
        /// Signups is to be deleted.
        var deletesSignups = false
        /// Answers on Signups for today or later, which keep it.
        var signupsStillAnswered = 0
        /// Empty conflict copies to delete, by title.
        var conflictTabs: [String] = []
        /// 1-based rows of 교정 to blank.
        var legacyCorrectionRows: [Int] = []

        var isEmpty: Bool { !deletesSignups && conflictTabs.isEmpty && legacyCorrectionRows.isEmpty }

        var lines: [String] {
            var out: [String] = []
            if deletesSignups { out.append("· Signups 탭 지움 — 응답은 「응답」 탭에 있습니다") }
            if signupsStillAnswered > 0 {
                out.append("· Signups 탭은 남김 — 오늘 이후 응답 \(signupsStillAnswered)개가 아직 거기에만 있습니다")
            }
            for title in conflictTabs { out.append("· 빈 「\(title)」 탭 지움") }
            if !legacyCorrectionRows.isEmpty {
                out.append("· 교정 탭의 예전 악보 교정 기록 \(legacyCorrectionRows.count)줄 비움 — 콘티와 페이지 정보는 그대로")
            }
            return out
        }
    }

    /// A copy Sheets made of one of the app's tabs: 「교정_conflict626470976」.
    static func isConflictCopy(_ title: String) -> Bool {
        guard let range = title.range(of: "_conflict") else { return false }
        let digits = title[range.upperBound...]
        return range.lowerBound > title.startIndex && !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }

    /// The parts of 교정 rows still read: page maps, 콘티s put up, their PDFs.
    static let currentCorrectionParts: Set<String> = ["pages-map", "conti-manifest", "built"]

    /// - titles: the sheet's tabs.
    /// - usesGrid: answers are read from the 응답 tab.
    /// - signups: the Signups tab as read, header first; nil when absent.
    /// - conflictContents: each conflict copy's cells, by title.
    /// - corrections: the 교정 tab, header first; nil when absent.
    static func plan(titles: [String], usesGrid: Bool, signups: [[String]]?,
                     conflictContents: [String: [[String]]], corrections: [[String]]?,
                     today: Date = Date()) -> Plan {
        var plan = Plan()

        if usesGrid, titles.contains(TeamSheet.signupsTab) {
            let rows = signups ?? []
            let header = rows.first ?? []
            let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
            let statusColumn = TeamSheet.column(header, ["status", "상태", "응답"]) ?? 4
            let start = Calendar.current.startOfDay(for: today)
            plan.signupsStillAnswered = rows.dropFirst().filter { row in
                guard row.indices.contains(dateColumn), let day = TeamSheet.day(row[dateColumn]), day >= start
                else { return false }
                return row.indices.contains(statusColumn)
                    && !row[statusColumn].trimmingCharacters(in: .whitespaces).isEmpty
            }.count
            plan.deletesSignups = plan.signupsStillAnswered == 0
        }

        plan.conflictTabs = titles.filter { title in
            isConflictCopy(title) && (conflictContents[title] ?? [["?"]]).allSatisfy {
                $0.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            }
        }

        if let corrections, let header = corrections.first {
            let file = header.firstIndex(of: "파일") ?? 0
            let part = header.firstIndex(of: "부분") ?? 2
            for (offset, row) in corrections.enumerated() where offset > 0 {
                let id = row.indices.contains(file) ? row[file].trimmingCharacters(in: .whitespaces) : ""
                let kind = row.indices.contains(part) ? row[part].trimmingCharacters(in: .whitespaces) : ""
                if !id.isEmpty, !kind.isEmpty, !currentCorrectionParts.contains(kind) {
                    plan.legacyCorrectionRows.append(offset + 1)
                }
            }
        }
        return plan
    }
}
