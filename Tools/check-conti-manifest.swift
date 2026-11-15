//
//  check-conti-manifest.swift
//  SolaPraise
//
//  Checks ContiManifest: a 콘티 put up for the team, kept as rows of the
//  sheet's hidden 교정 tab.
//
//  WHY THIS EXISTS: every way this goes wrong is quiet. A manifest cut at
//  the wrong place joins back to text that does not decode, and the member
//  simply sees no 콘티. Two numberings and 「v2」 means two things. A
//  reading that wins when it should not undoes a member's correction, or
//  the leader's never arrives. None of it raises an error.
//
//  Run:
//      swiftc -O -o /tmp/cmcheck \
//          Sources/Team/ContiManifest.swift Tools/check-conti-manifest.swift
//      /tmp/cmcheck
//

import Foundation

@main
struct CheckContiManifest {
    static var failures = 0

    static func expect(_ ok: Bool, _ what: String) {
        if !ok { failures += 1; print("FAIL: \(what)") }
    }

    static func main() {
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        var manifest = ContiManifest(version: 2, scope: "2026-11-01|주일2부", by: "리더", at: at, songs: [
            .init(title: "주님 뜻대로", videoId: "abc", key: "G", fileId: "f1", pages: nil,
                  chart: String(repeating: "가a♯", count: 30_000), correctedAt: at),
            .init(title: "은혜", videoId: nil, key: "A", fileId: "c9", pages: [2, 3], chart: nil, correctedAt: nil)
        ])

        // File keys and parts.
        let key = ContiManifest.fileKey(scope: manifest.scope, version: 2)
        expect(ContiManifest.parseFileKey(key)?.scope == "2026-11-01|주일2부", "scope back from \(key)")
        expect(ContiManifest.parseFileKey(key)?.version == 2, "version back from \(key)")
        expect(ContiManifest.parseFileKey("1AbCdriveId") == nil, "a Drive id is no manifest")
        expect(ContiManifest.parseFileKey("conti:#v2") == nil, "no scope")
        expect(ContiManifest.parsePart("conti-manifest")! == (1, 1), "single part")
        expect(ContiManifest.parsePart("conti-manifest 2/3")! == (2, 3), "part 2/3")
        expect(ContiManifest.parsePart("conti-manifest 4/3") == nil, "part past its total")
        expect(ContiManifest.parsePart("pages-map") == nil, "page map is not a manifest")

        // Round trip through cells, with characters that are not one byte.
        let text = manifest.encoded()!
        let cells = ContiManifest.chunks(text, limit: 49_000)
        expect(cells.count > 1, "a large manifest takes several cells (\(text.count) chars)")
        expect(cells.allSatisfy { $0.count <= 49_000 }, "every cell under the limit")
        let joined = ContiManifest.join(cells.enumerated().map { ($0.offset + 1, cells.count, $0.element) })
        expect(joined.flatMap(ContiManifest.decode) == manifest, "round trip through cells")
        // Out of order is fine; one missing is not.
        let shuffled = cells.enumerated().map { ($0.offset + 1, cells.count, $0.element) }.reversed()
        expect(ContiManifest.join(Array(shuffled)) == text, "cells read in any order")
        expect(ContiManifest.join(cells.enumerated().dropFirst().map { ($0.offset + 1, cells.count, $0.element) }) == nil,
               "a missing cell is no manifest")
        manifest.songs[0].chart = "작다"
        let small = manifest.encoded()!
        expect(ContiManifest.chunks(small, limit: 49_000).count == 1, "a small manifest is one cell")

        // Reading the tab's columns.
        let files = ["파일", "conti:2026-11-01|주일2부#v1", "fileX", "conti:2026-11-01|주일2부#v2",
                     "conti:2026-11-01|주일2부#v2", "pdf1", "conti:2026-11-08|주일2부#v1", ""]
        let parts = ["부분", "conti-manifest", "pages-map", "conti-manifest 1/2",
                     "conti-manifest 2/2", "built", "conti-manifest 1/2", "built"]
        let revisions = ["버전", "1", "3", "2", "2", "2", "1", "1"]
        let stamps = ["고친 때", "s1", "", "s2", "s2", "", "s3", ""]
        let records = ContiManifest.records(files: files, parts: parts, revisions: revisions, stamps: stamps)
        expect(records.versions(scope: "2026-11-01|주일2부") == [2, 1], "versions of a service")
        expect(records.isComplete("conti:2026-11-01|주일2부#v2"), "two cells of two")
        expect(!records.isComplete("conti:2026-11-08|주일2부#v1"), "one cell of two is broken")
        expect(records.built == ["pdf1": 2], "built files, empty row skipped: \(records.built)")
        expect(records.manifests["conti:2026-11-01|주일2부#v2"]?.map(\.row) == [4, 5], "rows of v2")
        expect(records.clashes.isEmpty, "no clash in a clean tab")

        // Two devices put up v3 at once: the first write is kept, whole.
        let clash = ContiManifest.records(
            files: ["파일", "conti:s#v3", "conti:s#v3", "conti:s#v3", "conti:s#v3"],
            parts: ["부분", "conti-manifest 1/2", "conti-manifest 1/2", "conti-manifest 2/2", "conti-manifest 2/2"],
            revisions: ["버전", "3", "3", "3", "3"],
            stamps: ["고친 때", "A", "B", "A", "B"])
        expect(clash.clashes == ["conti:s#v3"], "a clash is seen")
        expect(clash.manifests["conti:s#v3"]?.map(\.row) == [2, 4], "the first write's cells, not a mix")
        expect(clash.isComplete("conti:s#v3"), "the kept write is whole")

        // One numbering.
        expect(ContiManifest.nextVersion(fileVersions: [1, 2], manifestVersions: [1]) == 3, "a hand-made v2 counts")
        expect(ContiManifest.nextVersion(fileVersions: [1], manifestVersions: [3]) == 4, "a manifest v3 counts")
        expect(ContiManifest.nextVersion(fileVersions: [], manifestVersions: []) == 1, "first is v1")

        // Whose reading.
        let later = at.addingTimeInterval(60)
        expect(ContiManifest.takesPublished(localEdited: false, localCorrectedAt: nil, publishedCorrectedAt: nil),
               "a plain reading gives way")
        expect(!ContiManifest.takesPublished(localEdited: true, localCorrectedAt: later, publishedCorrectedAt: at),
               "a later correction here stands")
        expect(ContiManifest.takesPublished(localEdited: true, localCorrectedAt: at, publishedCorrectedAt: later),
               "the leader's later correction comes")
        expect(!ContiManifest.takesPublished(localEdited: true, localCorrectedAt: at, publishedCorrectedAt: at),
               "the same correction is not taken again")
        expect(ContiManifest.takesPublished(localEdited: true, localCorrectedAt: nil, publishedCorrectedAt: nil),
               "edited without a time gives way")
        // A lyric corrected here (edited, by the stand's rule) against a
        // chart put up with no correction time: it stays. Taken, the
        // correction was gone each time the stand opened.
        expect(!ContiManifest.takesPublished(localEdited: true, localCorrectedAt: at, publishedCorrectedAt: nil),
               "a correction here stands against a chart put up uncorrected")

        // What changed.
        typealias W = ContiManifest.Working
        let v1 = [W(title: "A", key: "G", fileId: "a"), W(title: "B", key: "D", fileId: "b"), W(title: "C", key: "E", fileId: "c")]
        expect(ContiManifest.changes(from: v1, to: v1).isEmpty, "nothing changed")
        let v2 = [W(title: "B", key: "D", fileId: "b"), W(title: "A", key: "A", fileId: "a2"), W(title: "D", key: nil, fileId: nil)]
        let changes = ContiManifest.changes(from: v1, to: v2)
        expect(changes.contains(.added("D")), "D added")
        expect(changes.contains(.removed("C")), "C removed")
        expect(changes.contains(.key("A", from: "G", to: "A")), "A G→A")
        expect(changes.contains(.chart("A")), "A's chart")
        expect(changes.contains(.order), "A and B swapped")
        expect(ContiManifest.summary([.added("D"), .key("A", from: "G", to: "A")]) == "+D · A G→A", "summary line")
        // Key spelled two ways is one key; a tidied title is one song.
        expect(ContiManifest.changes(from: [W(title: "A", key: "F♯", fileId: "a")],
                                     to: [W(title: "A ", key: "F#", fileId: "a")],
                                     same: { $0.trimmingCharacters(in: .whitespaces) == $1.trimmingCharacters(in: .whitespaces) }).isEmpty,
               "F♯ is F#, and the title is the same song")

        // 원본 chosen is a change of its own, even in the same key; not
        // compared (nil, a member's) it is none.
        expect(ContiManifest.changes(from: [W(title: "A", key: "G", fileId: "a", original: false)],
                                     to: [W(title: "A", key: "G", fileId: "a", original: true)]) == [.original("A", on: true)],
               "A on 원본")
        expect(ContiManifest.changes(from: [W(title: "A", key: "G", fileId: "a", original: false)],
                                     to: [W(title: "A", key: "G", fileId: "a", original: nil)]).isEmpty,
               "원본 not compared")
        // A 콘티 put up before 원본 was kept reads as not on it.
        let older = #"{"format":1,"version":1,"scope":"s","by":"","at":0,"songs":[{"title":"A","fileId":"a"}]}"#
        let decoded = try? JSONDecoder().decode(ContiManifest.self, from: Data(older.utf8))
        expect(decoded?.songs.first?.original == nil && decoded?.working.first?.original == false,
               "an older 콘티 decodes, not on 원본")

        if failures == 0 { print("check-conti-manifest: all passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
