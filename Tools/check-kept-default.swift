//
//  check-kept-default.swift
//  SolaPraise
//
//  Checks KeptValue, what `@Kept` draws from: one key of the defaults that
//  says it changed only when it did.
//
//  WHY THIS EXISTS: the fault it replaces could not be seen — a screen
//  drawn again at every write to the defaults looks exactly like a screen
//  drawn once. And the opposite fault would be as quiet: a value that
//  stops following its key shows yesterday's choice with nothing to say
//  so. Both are counted here, on a defaults of the check's own.
//
//  Run:
//      swiftc -O -o /tmp/keptdefault \
//          Sources/KeptDefault.swift Tools/check-kept-default.swift
//      /tmp/keptdefault
//

import Combine
import Foundation

enum Fruit: String { case apple, pear, plum }

@main
struct CheckKeptDefault {
    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok {
            failures += 1
            let text = detail()
            if !text.isEmpty { print("       \(text)") }
        }
    }

    static func main() {
        let suite = "check-kept-default-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // A key never written reads as the usual.
        let word = KeptValue("made.up.word", usual: "first", defaults: defaults)
        check("a key never written reads as the usual", word.value == "first")

        var published = 0
        let watching = word.objectWillChange.sink { published += 1 }
        defer { watching.cancel() }

        // What the ledger does through a refresh: other keys, many times.
        for n in 0..<80 { defaults.set(n, forKey: "made.up.count") }
        check("eighty writes to another key publish nothing", published == 0, "\(published) published")

        // Another screen writes this key.
        defaults.set("second", forKey: "made.up.word")
        check("a write to its own key is followed", word.value == "second")
        check("…and published once", published == 1, "\(published) published")

        defaults.set("second", forKey: "made.up.word")
        check("the same value written again publishes nothing", published == 1, "\(published) published")

        // The view sets it.
        word.set("third")
        check("set: the value, and the defaults", word.value == "third"
                && defaults.string(forKey: "made.up.word") == "third")
        check("…published once, not again for its own write", published == 2, "\(published) published")
        word.set("third")
        check("set to what it is publishes nothing", published == 2, "\(published) published")

        // Kept across launches: a new one reads what the last one left.
        check("a new one reads what was kept",
              KeptValue("made.up.word", usual: "first", defaults: defaults).value == "third")

        // A choice among cases, by its name.
        let fruit = KeptValue("made.up.fruit", usual: Fruit.apple, defaults: defaults)
        check("a choice never made is the usual", fruit.value == .apple)
        fruit.set(.plum)
        check("a choice is kept by its name", defaults.string(forKey: "made.up.fruit") == "plum")
        defaults.set("pear", forKey: "made.up.fruit")
        check("…and follows its key", fruit.value == .pear)
        defaults.set("quince", forKey: "made.up.fruit")
        check("a name that is no case reads as the usual", fruit.value == .apple)

        // Written from another thread: followed on the main one.
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defaults.set("fourth", forKey: "made.up.word")
            done.signal()
        }
        done.wait()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check("a write from another thread is followed", word.value == "fourth")

        print(failures == 0 ? "all kept default checks passed" : "\(failures) kept default check(s) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
