//
//  check-catalog-joins.swift
//  SolaPraise
//
//  What the catalog build joins and what it calls a song, in
//  Tools/build-song-catalog.py, run on invented songs (its `check-joins`):
//  close titles across songbooks, a hymn and a track of it, and a
//  publisher's translated songs — the title read from the publisher's own
//  (a filing note, a bracket left out), the name a translation takes when
//  another song has its title, a title called as often in Korean as in
//  English, and whose recording a translation is known by.
//
//  A wrong name is silent: the catalog builds, and a flow of songs reads
//  「…_편곡관리」 (2026-11-29). So it is run, not assumed.
//
//  Run:
//      swift Tools/check-catalog-joins.swift
//

import Foundation

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
process.arguments = ["python3", "-I", "Tools/build-song-catalog.py", "check-joins"]
let pipe = Pipe()
process.standardOutput = pipe
process.standardError = pipe
do { try process.run() } catch { print("FAIL: python3 did not run: \(error)"); exit(1) }
process.waitUntilExit()
let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
print(output.trimmingCharacters(in: .whitespacesAndNewlines))
exit(process.terminationStatus == 0 ? 0 : 1)
