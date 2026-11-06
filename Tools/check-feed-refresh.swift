//
//  check-feed-refresh.swift
//  SolaPraise
//
//  Checks when arriving at a feed fetches it again.
//
//  WHY THIS EXISTS: the rule fails silently both ways — a feed fetched on
//  every arrival only stutters, and one held back too long only looks as if
//  nothing new was uploaded.
//
//  Run:
//      swiftc -O -o /tmp/feed-refresh \
//          Sources/Feed/FeedRefreshPolicy.swift Tools/check-feed-refresh.swift
//      /tmp/feed-refresh
//

import Foundation

@main
struct CheckFeedRefresh {
    static func main() {
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "ok  " : "FAIL") \(name)")
            if !ok { failures += 1 }
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func due(_ last: Date?, _ added: Date? = nil) -> Bool {
            FeedRefreshPolicy.isDue(last: last, newestAddition: added, now: now)
        }

        check("never fetched is due", due(nil))
        check("a minute ago is not due", !due(ago(1)))
        check("just under 15 minutes is not due", !due(ago(14.9)))
        check("15 minutes is due", due(ago(15)))
        check("hours ago is due", due(ago(300)))
        check("a channel added since is due", due(ago(1), ago(0.5)))
        check("one added before the fetch is not", !due(ago(1), ago(60)))
        check("a clock set back is due", due(now.addingTimeInterval(3600)))

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all feed refresh checks passed")
    }
}
