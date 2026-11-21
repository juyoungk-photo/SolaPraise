//
//  check-cloud-read.swift
//  SolaPraise
//
//  CloudFileRead on a file another coordinator holds — the shape of an
//  iCloud file that is not on the device yet, offline. Many reads of it
//  wait at once and none takes a thread: the shared task pool still runs
//  other work at once, each awaited read gives up at its deadline, and
//  each read still finishes once the file is let go. A read that blocked
//  its thread fails here: a pool's worth of them stopped everything else
//  until the file came.
//
//  Run:
//      swiftc -O -o /tmp/check-cloud-read \
//          Sources/Sheet/CloudFileRead.swift Tools/check-cloud-read.swift
//      /tmp/check-cloud-read
//

import Foundation

@main
enum CheckCloudRead {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.lock(); value += 1; lock.unlock() }
        var now: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    static func main() async {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("check-cloud-read-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("archive-index.json")
        try? Data("{\"songs\": {}}".utf8).write(to: file)

        // A file that is here reads at once; one that is not is missing.
        let here = await CloudFileRead.read(file, scope: nil, waitingAtMost: 5)
        expect(here == .data(Data("{\"songs\": {}}".utf8)), "a file on the device is read: \(String(describing: here))")
        let gone = await CloudFileRead.read(folder.appendingPathComponent("gone.pdf"), scope: nil, waitingAtMost: 5)
        expect(gone == .missing, "a file not in the folder is missing: \(String(describing: gone))")

        // Held by a writer for 3 s, as a download would hold it.
        let held = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &error) { _ in
                held.signal()
                _ = release.wait(timeout: .now() + 10)
            }
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { held.wait(); done.resume() }
        }

        let readers = 64
        let finished = Count()
        let started = Date()
        let outcomes = await withTaskGroup(of: CloudFileRead.Outcome?.self) { group in
            for _ in 0..<readers {
                group.addTask { await CloudFileRead.read(file, scope: nil, waitingAtMost: 1, finished: { finished.add() }) }
            }
            // Other work on the same pool once every read is waiting, at
            // the priority of a task started from the screen (the pool
            // keeps threads by priority).
            let other = Date()
            try? await Task.sleep(nanoseconds: 300_000_000)
            let ran = await Task.detached(priority: .userInitiated) { 6 * 7 }.value
            let took = Date().timeIntervalSince(other)
            expect(ran == 42 && took < 0.8, "other tasks run while \(readers) reads wait: \(String(format: "%.2f", took)) s")
            var all: [CloudFileRead.Outcome?] = []
            for await outcome in group { all.append(outcome) }
            return all
        }
        let waited = Date().timeIntervalSince(started)
        expect(outcomes.count == readers && outcomes.allSatisfy { $0 == nil },
               "every awaited read gives up while the file is held: \(outcomes.compactMap { $0 }.count) answered")
        expect(waited < 2.5, "and at its deadline, not when the file comes: \(String(format: "%.2f", waited)) s")
        expect(finished.now == 0, "no read has finished yet: \(finished.now)")

        // Let go: every read still out finishes, each once.
        release.signal()
        let deadline = Date().addingTimeInterval(10)
        while finished.now < readers && Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
        expect(finished.now == readers, "each read finishes once the file is let go: \(finished.now) of \(readers)")
        try? await Task.sleep(nanoseconds: 300_000_000)
        expect(finished.now == readers, "and only once: \(finished.now)")

        // After the wait, the file reads at once again.
        let after = await CloudFileRead.read(file, scope: nil, waitingAtMost: 5)
        expect(after == .data(Data("{\"songs\": {}}".utf8)), "read again after: \(String(describing: after))")

        if failures == 0 {
            print("all cloud read checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
