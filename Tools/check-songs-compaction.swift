//
//  check-songs-compaction.swift
//  SolaPraise
//
//  「Songs 탭 정리」 on the shape the real tab came to: blank lines left by
//  cleared rows, a week written above the one before it, a service's songs
//  out of order, three untitled 헌신찬양 lines from an add that wrote into
//  the wrong column, and a line whose date nothing can read. Every song
//  must survive, cell for cell; only blank and empty lines may go.
//
//  Run:
//      swiftc -O -o /tmp/compactcheck \
//          Sources/API/YouTubeID.swift Sources/Team/TeamSheet.swift Sources/Team/SheetTidy.swift \
//          Sources/Team/SongsCompaction.swift Tools/check-songs-compaction.swift
//      /tmp/compactcheck
//

import Foundation

@main
struct CheckSongsCompaction {
    static let header = ["Date", "Service", "Order", "Title", "YouTubeURL (참고용)", "Key", "Transpose", "Notes"]

    static func main() {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            print("\(ok ? "ok  " : "FAIL") \(name)")
            if !ok { print("       \(detail())"); failures += 1 }
        }

        let rows: [[String]] = [
            header,
            ["2026-10-04", "", "1", "A", "https://youtu.be/a"],
            [],
            ["", "", "", "", "", "", "", ""],
            ["2026-10-18", "", "1", "D"],
            ["2026-10-11", "", "1", "B", "", "G"],
            ["2026-10-11", "", "2", "C"],
            ["2026-10-18", "", "3", "F"],
            ["2026-10-18", "", "2", "E", "", "", "", "헌신찬양"],
            ["2026-09-27", "주일 2부", "헌금찬양"],                       // a label and no song
            ["2026-11-15", "", "1", "G"],
            ["2026-11-15", "", "2", "", "", "", "", "헌신찬양"],           // the bad add, ×3
            ["2026-11-15", "", "2", "", "", "", "", "헌신찬양"],
            ["2026-11-15", "", "2", "", "", "", "", "헌신찬양"],
            ["2026-11-22", "", "1", "H"],
            ["2026-11-22", "", "1", "I"],                                // a clash
            ["2026-11-22", "", "헌금찬양", "J", "", "", "", "헌금찬양 · 헌금기도: 홍길동"],
            ["다음 주", "", "", "K"]                                       // undated
        ]
        let result = SongsCompaction.compact(rows)
        let titles = result.rows.dropFirst().map { $0.count > 3 ? $0[3] : "" }

        check("the header is kept as it was", result.rows.first == header)
        check("songs in date order, each day in its order, the undated last",
              titles == ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K"], "got \(titles)")
        check("blank lines counted", result.droppedBlank == 2, "got \(result.droppedBlank)")
        check("lines with no song counted", result.droppedUntitled == 4, "got \(result.droppedUntitled)")
        check("a song's cells untouched (key G stays on B)",
              result.rows.first { $0.count > 3 && $0[3] == "B" } == ["2026-10-11", "", "1", "B", "", "G"])
        check("the clash is renumbered, and only it",
              result.rows.filter { $0.count > 3 && ["H", "I"].contains($0[3]) }.map { $0[2] } == ["1", "2"]
                && result.renumbered == 1, "renumbered \(result.renumbered)")
        check("a label in Order stays a label",
              result.rows.first { $0.count > 3 && $0[3] == "J" }?[2] == "헌금찬양")
        check("a day without a clash keeps its numbers",
              result.rows.filter { $0.first == "2026-10-18" }.map { $0[2] } == ["1", "2", "3"])
        check("it says it moved rows", result.moved)

        let clean = SongsCompaction.compact([header, ["2026-10-04", "", "1", "A"], ["2026-10-04", "", "2", "B"]])
        check("a tidy tab has nothing to change", !clean.changes, clean.summary)

        print(failures == 0 ? "all songs compaction checks passed" : "\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
