//
//  check-member-rename.swift
//  SolaPraise
//
//  Checks a member's rename on Schedule cells: only their name changes,
//  exactly theirs, the other names and the marks between them as typed;
//  and which new names are refused.
//
//  WHY THIS EXISTS: the rename writes cells a leader typed. Renaming
//  「주영」 into the middle of 「김주영」, or turning 「A / B」 into
//  「A, B」, is a change to somebody else's sheet nobody asked for. Names
//  here are made up.
//
//  Run:
//      swiftc -O -o /tmp/memberrename \
//          Sources/Team/MemberRename.swift Tools/check-member-rename.swift
//      /tmp/memberrename
//

import Foundation

@main
struct CheckMemberRename {
    static func main() {
        var failures = 0
        func expect(_ got: String?, _ want: String?, _ message: String) {
            if got != want {
                failures += 1
                print("FAIL: \(message): \(got.map { "「\($0)」" } ?? "nil"), wanted \(want.map { "「\($0)」" } ?? "nil")")
            }
        }

        expect(MemberRename.cell("주영", renaming: "주영", to: "김주영"), "김주영", "the whole cell")
        expect(MemberRename.cell("민수, 주영", renaming: "주영", to: "새이름"), "민수, 새이름", "second of two")
        expect(MemberRename.cell("주영 / 민수", renaming: "주영", to: "새이름"), "새이름 / 민수", "marks kept")
        expect(MemberRename.cell("민수·주영&하늘", renaming: "주영", to: "새이름"), "민수·새이름&하늘", "no spaces")
        expect(MemberRename.cell("김주영", renaming: "주영", to: "새이름"), nil, "not inside another name")
        expect(MemberRename.cell("김주영, 민수", renaming: "주영", to: "새이름"), nil, "not inside another name in a list")
        expect(MemberRename.cell("김 주영", renaming: "김주영", to: "주영"), "주영", "spaces aside")
        expect(MemberRename.cell("", renaming: "주영", to: "새이름"), nil, "empty cell")
        expect(MemberRename.cell("민수", renaming: "", to: "새이름"), nil, "no old name")
        expect(MemberRename.cell("주영", renaming: "주영", to: "  "), nil, "no new name")
        expect(MemberRename.cell("주영\n민수", renaming: "주영", to: "새이름"), "새이름\n민수", "line break")

        let others = ["민수", "하늘"]
        expect(MemberRename.problem(with: "새이름", old: "주영", others: others), nil, "a fresh name")
        if MemberRename.problem(with: " ", old: "주영", others: others) == nil {
            failures += 1; print("FAIL: an empty name accepted")
        }
        if MemberRename.problem(with: "주영", old: "주영", others: others) == nil {
            failures += 1; print("FAIL: the same name accepted")
        }
        if MemberRename.problem(with: "민 수", old: "주영", others: others) == nil {
            failures += 1; print("FAIL: another member's name accepted")
        }
        if MemberRename.problem(with: "주영/민수", old: "주영", others: others) == nil {
            failures += 1; print("FAIL: a name with a separator accepted")
        }

        if failures == 0 { print("PASS: member rename") } else { print("\(failures) failure(s)"); exit(1) }
    }
}
