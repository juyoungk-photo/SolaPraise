//
//  check-archive-order.swift
//  SolaPraise
//
//  Checks ArchiveOrder: where a finished service's songs go in the archive
//  playlist, and what happens to a song that is already there.
//
//  WHY THIS EXISTS: every step is a position, and a position one off still
//  succeeds. The playlist just ends up in the wrong order, or with the old
//  copy left behind — nothing raises an error. So the plan is replayed here
//  the way YouTube applies it (insert and move shift the rest) and the
//  result is compared with what the list should look like.
//
//  Run:
//      swiftc -O -o /tmp/aocheck \
//          Sources/Team/ArchiveOrder.swift Tools/check-archive-order.swift
//      /tmp/aocheck
//

import Foundation

@main
struct CheckArchiveOrder {
    typealias Entry = ArchiveOrder.Entry

    static var failures = 0

    static func expect(_ ok: Bool, _ what: String) {
        if !ok { failures += 1; print("FAIL: \(what)") }
    }

    /// Applies the steps as YouTube does.
    static func replay(_ list: [Entry], _ steps: [ArchiveOrder.Step]) -> [Entry] {
        var list = list
        var fresh = 0
        for step in steps {
            switch step {
            case .remove(let id):
                list.removeAll { $0.itemId == id }
            case .move(let id, let videoId, let slot):
                guard let i = list.firstIndex(where: { $0.itemId == id }) else {
                    expect(false, "move of missing item \(id)"); continue
                }
                expect(list[i].videoId == videoId, "move names the wrong video for \(id)")
                let e = list.remove(at: i)
                list.insert(e, at: min(slot, list.count))
            case .add(let videoId, let slot):
                fresh += 1
                list.insert(Entry(itemId: "new\(fresh)", videoId: videoId), at: min(slot, list.count))
            }
        }
        return list
    }

    static func entries(_ videos: [String]) -> [Entry] {
        videos.enumerated().map { Entry(itemId: "i\($0.offset)", videoId: $0.element) }
    }

    static func run(_ name: String, existing: [String], wanted: [String],
                    expected: [String], writes: Int? = nil) {
        let list = entries(existing)
        let steps = ArchiveOrder.plan(existing: list, wanted: wanted)
        let result = replay(list, steps).map { $0.videoId ?? "-" }
        expect(result == expected, "\(name): got \(result), wanted \(expected)")
        if let writes { expect(steps.count == writes, "\(name): \(steps.count) writes, wanted \(writes)") }
    }

    static func main() {
        run("empty list", existing: [], wanted: ["a", "b", "c"],
            expected: ["a", "b", "c"], writes: 3)

        run("new songs go on top, in sung order",
            existing: ["x", "y"], wanted: ["a", "b"],
            expected: ["a", "b", "x", "y"], writes: 2)

        run("a song sung before moves up instead of being added",
            existing: ["x", "b", "y"], wanted: ["a", "b", "c"],
            expected: ["a", "b", "c", "x", "y"], writes: 3)

        run("the same service again writes nothing",
            existing: ["a", "b", "c", "x"], wanted: ["a", "b", "c"],
            expected: ["a", "b", "c", "x"], writes: 0)

        run("a duplicate already in the list is removed",
            existing: ["b", "x", "b", "y", "b"], wanted: ["a", "b"],
            expected: ["a", "b", "x", "y"])

        run("all old songs, reversed",
            existing: ["c", "b", "a"], wanted: ["a", "b", "c"],
            expected: ["a", "b", "c"])

        run("deleted videos stay where they are",
            existing: ["x", "-", "a"], wanted: ["a"],
            expected: ["a", "x", "-"])

        // Every wanted song exactly once, on top, the rest in their order.
        var rng = SystemRandomNumberGenerator()
        let pool = (0..<12).map { "v\($0)" }
        for round in 0..<500 {
            let existing = (0..<Int.random(in: 0...15, using: &rng)).map { _ in pool.randomElement(using: &rng)! }
            var wanted: [String] = []
            for v in pool.shuffled(using: &rng).prefix(Int.random(in: 1...6, using: &rng)) { wanted.append(v) }
            let list = entries(existing)
            let result = replay(list, ArchiveOrder.plan(existing: list, wanted: wanted)).map { $0.videoId! }
            let rest = existing.enumerated().filter { e in
                !wanted.contains(e.element)
            }.map(\.element)
            let ok = Array(result.prefix(wanted.count)) == wanted && Array(result.dropFirst(wanted.count)) == rest
            expect(ok, "random \(round): \(existing) + \(wanted) → \(result)")
            if failures > 5 { break }
        }

        if failures == 0 { print("check-archive-order: all passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
