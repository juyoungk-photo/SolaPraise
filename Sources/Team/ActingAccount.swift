//
//  ActingAccount.swift
//  SolaPraise
//
//  The Signup 계정: which of the two sign-ins the team sheet is answered
//  as — the one on the Members tab.
//
//  WHY BY THE ROSTER: the app has two Google sign-ins, because Google will
//  not give YouTube and Drive in one — the main one (YouTube and the
//  sheet) and 「찬양팀 Archive 올리기 (Drive)」 (the sheet and Drive). The
//  second used to take the sheet over whenever it was connected, so
//  connecting it to upload a chart quietly changed who a person answered
//  as: a member signed up under their Gmail became, after connecting a
//  church address for Drive, an address not on the roster — and 미응답.
//  Now the address on the Members tab answers, whichever sign-in it is.
//  Both on the roster: the one chosen (remembered). Neither, or no roster
//  read yet: the one remembered, else the main sign-in.
//
//  Pure, so it is checked (Tools/check-acting-account.swift).
//

import Foundation

enum ActingAccount: String {
    case main
    case archive

    static let key = "team.actingAccount"

    /// The last one chosen or found on the roster — what is used before
    /// the roster is read, so the first read is not as the wrong account.
    static var remembered: ActingAccount? {
        get { UserDefaults.standard.string(forKey: key).flatMap(ActingAccount.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: key) }
    }

    /// `main` and `archive`: each sign-in's address, nil when that one is
    /// not signed in (or the main one cannot reach the sheet).
    static func choose(main: String?, archive: String?, roster: Set<String>,
                       remembered: ActingAccount?) -> ActingAccount? {
        var present: [(kind: ActingAccount, email: String)] = []
        if let main, !main.isEmpty { present.append((.main, main)) }
        if let archive, !archive.isEmpty { present.append((.archive, archive)) }
        guard !present.isEmpty else { return nil }
        if let remembered {
            present = present.filter { $0.kind == remembered } + present.filter { $0.kind != remembered }
        }
        if !roster.isEmpty, let listed = present.first(where: { roster.contains($0.email.lowercased()) }) {
            return listed.kind
        }
        return present[0].kind
    }
}
