//
//  SongsCompaction.swift
//  SolaPraise
//
//  「Songs 탭 정리」: the Songs tab as one list again — in date order, each
//  service's songs in their order, no blank lines between them, and no
//  line that names no song.
//
//  WHY: the tab is typed into by hand as well as by the app, and over
//  weeks it came apart: blank lines left where rows were cleared, a week
//  written above the one before it, three untitled 「헌신찬양」 lines from
//  an add that wrote into the wrong column, two songs claiming one place.
//  None of it stops the app; all of it makes the sheet hard to read for a
//  member who has only the sheet (user, 2026-11-14).
//
//  What it keeps: every line that names a song, every cell of it, as it
//  was; a line whose date cannot be read, at the end, untouched. What it
//  drops: blank lines, and dated lines with no title and no video — they
//  are invisible in the 순서 and carry nothing to keep. Order numbers are
//  rewritten only where two songs of one service claim the same number;
//  a label in the Order column (「헌금찬양」) stays a label.
//
//  Values only, in one write, from a read made just before it. Pure
//  Foundation, so Tools/check-songs-compaction.swift runs it.
//

import Foundation

enum SongsCompaction {
    struct Result: Equatable {
        /// The tab from row 1, header included, as it is to be written.
        var rows: [[String]]
        var droppedBlank: Int
        var droppedUntitled: Int
        var renumbered: Int
        var moved: Bool

        var changes: Bool { droppedBlank + droppedUntitled + renumbered > 0 || moved }

        var summary: String {
            var parts: [String] = []
            if droppedBlank > 0 { parts.append("빈 줄 \(droppedBlank)개 지움") }
            if droppedUntitled > 0 { parts.append("곡 이름 없는 줄 \(droppedUntitled)개 지움") }
            if moved { parts.append("날짜·순서대로 정렬") }
            if renumbered > 0 { parts.append("겹친 순서 번호 \(renumbered)개 다시 매김") }
            return parts.isEmpty ? "정리할 것이 없습니다." : parts.joined(separator: " · ")
        }
    }

    static func compact(_ rows: [[String]]) -> Result {
        guard let header = rows.first else {
            return Result(rows: rows, droppedBlank: 0, droppedUntitled: 0, renumbered: 0, moved: false)
        }
        let dateColumn = TeamSheet.column(header, ["date", "날짜"]) ?? 0
        let orderColumn = TeamSheet.column(header, ["order", "순서", "#"])
        let titleColumn = TeamSheet.column(header, ["title", "곡", "곡명", "찬양"])
        let urlColumn = TeamSheet.column(header, ["youtubeurl", "url", "link", "링크", "영상"])

        func cell(_ row: [String], _ index: Int?) -> String {
            guard let index, row.indices.contains(index) else { return "" }
            return row[index].trimmingCharacters(in: .whitespaces)
        }

        var dated: [(date: Date, order: Int?, index: Int, row: [String])] = []
        var undated: [[String]] = []
        var blank = 0, untitled = 0
        for (offset, row) in rows.enumerated() where offset > 0 {
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { blank += 1; continue }
            guard let date = TeamSheet.day(cell(row, dateColumn)) else { undated.append(row); continue }
            if titleColumn != nil, cell(row, titleColumn).isEmpty, cell(row, urlColumn).isEmpty {
                untitled += 1
                continue
            }
            dated.append((Calendar.current.startOfDay(for: date), Int(cell(row, orderColumn)), offset, row))
        }

        // By date, then by number; a label (헌금찬양) or no number keeps its
        // place after the numbered songs of its day, in the order written.
        let sorted = dated.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            switch ($0.order, $1.order) {
            case let (a?, b?) where a != b: return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.index < $1.index
            }
        }
        let moved = sorted.map(\.index) != dated.map(\.index)

        // Numbers repeated within a day are made distinct, in the sorted
        // order; a day without a clash keeps its numbers as written.
        var out = sorted.map(\.row)
        var renumbered = 0
        if let orderColumn {
            var start = 0
            while start < sorted.count {
                var end = start
                while end < sorted.count, sorted[end].date == sorted[start].date { end += 1 }
                let numbers = sorted[start..<end].compactMap(\.order)
                if Set(numbers).count != numbers.count {
                    var next = 1
                    for i in start..<end where sorted[i].order != nil {
                        if sorted[i].order != next {
                            while out[i].count <= orderColumn { out[i].append("") }
                            out[i][orderColumn] = String(next)
                            renumbered += 1
                        }
                        next += 1
                    }
                }
                start = end
            }
        }
        return Result(rows: [header] + out + undated, droppedBlank: blank,
                      droppedUntitled: untitled, renumbered: renumbered, moved: moved)
    }
}

/// 「사용법」: a tab on the team sheet for whoever has only the sheet — an
/// Android phone, a laptop, no app. What to write where, in a few lines.
enum SheetGuide {
    static let tab = "사용법"

    static let rows: [[String]] = [
        ["찬양팀 시트 사용법 — 앱 없이 시트만으로도 됩니다"],
        [""],
        ["처음이면", "리더에게 내 Google 주소를 보내 이 시트를 편집자로 공유받고, 「Members」 탭에 이름을 올립니다. 앱을 쓰면 로그인한 뒤 「예배 준비」에서 직접 올릴 수 있습니다."],
        ["참석 응답", "「응답」 탭에서 내 이름 열, 그 예배의 줄에 가능 · 미정 · 어려움 · 자리비움 중 하나를 적습니다."],
        ["찬양 넣기", "「Songs」 탭 맨 아래 줄에 Date(예: 2026-11-22)와 Title(곡 제목)만 적어도 그 예배 순서에 들어갑니다."],
        ["", "Order(순서 번호)는 비워 두면 적은 차례대로 갑니다. 영상 링크, Key(원키), Transpose(연주 키)는 아는 만큼 적습니다."],
        ["", "Title에는 곡 제목만, 워십팀·라이브·버전 같은 정보는 「참고버전」 열에 적습니다."],
        ["헌금 · 헌신 찬양", "Notes 칸에 헌금찬양 또는 헌신찬양 이라고 적습니다."],
        ["파트 배정", "「Schedule」 탭 — 리더가 예배 줄의 파트 칸에 이름을 적습니다."],
        ["명단", "「Members」 탭 — 이름과 로그인할 주소(앱을 쓰는 사람만). 이름은 응답 탭의 열 이름과 같게 둡니다."],
        [""],
        ["나머지 탭(Attachments, 교정 등)은 앱이 쓰는 기록입니다. 고치지 않아도 됩니다."]
    ]
}
