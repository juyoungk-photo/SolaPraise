//
//  check-acting-account.swift
//  SolaPraise
//
//  Checks which sign-in is the Signup 계정: the one on the roster, the
//  one remembered when both or neither are, the main one by default.
//
//  WHY THIS EXISTS: connecting the second sign-in (for Drive) used to
//  change who a person answered as, and an answer under an address not on
//  the roster shows the person as 미응답 — silently. Addresses here are
//  made up.
//
//  Run:
//      swiftc -O -o /tmp/actingaccount \
//          Sources/Team/ActingAccount.swift Tools/check-acting-account.swift
//      /tmp/actingaccount
//

import Foundation

@main
struct CheckActingAccount {
    static func main() {
        var failures = 0
        func expect(_ got: ActingAccount?, _ want: ActingAccount?, _ message: String) {
            if got != want {
                failures += 1
                print("FAIL: \(message): \(got.map(\.rawValue) ?? "nil"), wanted \(want.map(\.rawValue) ?? "nil")")
            }
        }
        let gmail = "member@example.com", church = "member@church.example"
        let choose = ActingAccount.choose

        expect(choose(nil, nil, [], nil), nil, "nobody signed in")
        expect(choose(gmail, nil, [], nil), .main, "main only")
        expect(choose(nil, church, [], nil), .archive, "archive only")

        // Connecting Drive does not take the answers over.
        expect(choose(gmail, church, [gmail], nil), .main, "main on the roster, archive connected")
        expect(choose(gmail, church, [gmail], .archive), .main, "the roster over what was remembered")
        expect(choose(gmail, church, [church], nil), .archive, "archive on the roster")
        expect(choose(gmail, church, ["Member@Church.Example".lowercased()], .main), .archive, "case aside")

        // Both on the roster: the one chosen.
        expect(choose(gmail, church, [gmail, church], .archive), .archive, "both, archive chosen")
        expect(choose(gmail, church, [gmail, church], nil), .main, "both, none chosen")

        // Neither, or not read yet: remembered, else main.
        expect(choose(gmail, church, ["other@example.com"], nil), .main, "neither listed")
        expect(choose(gmail, church, ["other@example.com"], .archive), .archive, "neither listed, remembered")
        expect(choose(gmail, church, [], .archive), .archive, "roster not read, remembered")
        expect(choose(gmail, church, [], nil), .main, "roster not read")
        expect(choose(gmail, nil, [], .archive), .main, "remembered one signed out")

        if failures == 0 { print("PASS: acting account") } else { print("\(failures) failure(s)"); exit(1) }
    }
}
