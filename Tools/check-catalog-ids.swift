//
//  check-catalog-ids.swift
//  SolaPraise
//
//  Song ids that stay across catalog builds: the registry in
//  Tools/build-song-catalog.py, run on invented songs (its `check-ids`).
//  The ids are written into the team's 곡정보 rows and charts' PDF
//  stamps; an id that moved to another song would pair a chart or a key
//  with the wrong song — silently. So it is run, not assumed.
//
//  Run:
//      swift Tools/check-catalog-ids.swift
//

import Foundation

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
process.arguments = ["python3", "-I", "Tools/build-song-catalog.py", "check-ids"]
let pipe = Pipe()
process.standardOutput = pipe
process.standardError = pipe
do { try process.run() } catch { print("FAIL: python3 did not run: \(error)"); exit(1) }
process.waitUntilExit()
let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
print(output.trimmingCharacters(in: .whitespacesAndNewlines))
exit(process.terminationStatus == 0 ? 0 : 1)
