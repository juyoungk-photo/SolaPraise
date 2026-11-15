//
//  AccountPrompt.swift
//  SolaPraise
//
//  The one place the app asks for an account — at the moment something
//  needs one, saying what for.
//
//  WHY: the app used to open on a Google sign-in, before anything was
//  shown, without saying what the account was for. It is two things at
//  once — the person's YouTube, and who they are on the team sheet — and
//  a teammate who only came to read the 순서 needed neither. Now the app
//  opens as it is; reading needs no account. An answer, a 순서 change, a
//  playlist written: that asks, here, for the account that fits.
//
//  A team sheet can be written as the church address (PlanningAuth — the
//  sheet and its Drive, YouTube kept as it is) or as the person's own
//  Google account (the main sign-in — the sheet and their YouTube). Some
//  teammates have a church address and some only a Gmail; both are
//  offered, and whichever has its address on the Members tab answers
//  (ActingAccount). Playlists — the person's and, as a collaborator, the
//  team's — ask for the main sign-in alone.
//

import SwiftUI

@MainActor
final class AccountPrompter: ObservableObject {
    static let shared = AccountPrompter()

    enum Kind { case team, youtube }

    struct Request: Identifiable {
        let id = UUID()
        /// What the person was doing: 「참석 응답을 남기려면」.
        let reason: String
        let kind: Kind
    }

    @Published var request: Request?

    func ask(_ reason: String, for kind: Kind = .team) {
        request = Request(reason: reason, kind: kind)
    }
}

struct AccountPrompt: View {
    let request: AccountPrompter.Request

    @EnvironmentObject private var auth: GoogleAuthManager
    @EnvironmentObject private var planning: PlanningAuth
    @EnvironmentObject private var team: TeamStore
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var note: String?

    private var churchLabel: String {
        AppSecrets.churchAccountDomain.map { "교회 주소(@\($0))로 로그인" } ?? "교회 주소로 로그인"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(request.reason + " 로그인하세요.")
                        .font(.headline)
                }
                switch request.kind {
                case .team:
                    // The Signup 계정 is whichever of these has its address
                    // on the Members tab (ActingAccount): most of a team
                    // signs up with the account they already use for
                    // YouTube, so that comes first.
                    Section {
                        choice("Google 계정으로 로그인", symbol: AccountRole.youtube.symbol,
                               detail: "Members 탭에 적힌 개인 계정이면 이쪽입니다. Google이 YouTube와 시트 권한을 함께 묻습니다 — 재생목록과 응답에 씁니다.") {
                            await auth.signIn()
                            return auth.isSignedIn
                        }
                        choice(churchLabel, symbol: AccountRole.church.symbol,
                               detail: "Members 탭에 교회 주소가 적혀 있으면 이쪽입니다. 악보 올리기(Drive)도 함께 됩니다.") {
                            await planning.signIn()
                            if let email = planning.email, let domain = AppSecrets.churchAccountDomain,
                               !email.lowercased().hasSuffix("@" + domain.lowercased()) {
                                note = "\(email)은 교회 주소가 아니지만, Members 탭에 적혀 있으면 그대로 응답합니다."
                            }
                            return planning.isSignedIn
                        }
                    } footer: {
                        Text("Members 탭에 적힌 주소가 응답 계정이 됩니다. 명단에 없으면 로그인한 뒤 「예배 준비」에서 바로 올릴 수 있습니다.")
                    }
                case .youtube:
                    Section {
                        choice(AccountRole.youtube.signInLabel, symbol: AccountRole.youtube.symbol,
                               detail: AccountRole.youtube.purpose) {
                            await auth.signIn()
                            return auth.isSignedIn
                        }
                    } footer: {
                        Text(AccountRole.youtube.pick)
                    }
                }
                if let note {
                    Section { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
                if let error = planning.lastError ?? auth.lastError {
                    Section { Text(error).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .disabled(working)
            .navigationTitle("로그인")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("나중에") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// A sign-in; when it went through, the team sheet is read again as
    /// that account, and the prompt closes — the person taps what they were
    /// doing once more, now as someone.
    private func choice(_ label: String, symbol: String, detail: String,
                        signIn: @escaping () async -> Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                working = true
                Task {
                    let ok = await signIn()
                    if ok {
                        team.configure(auth: auth, planning: planning)
                        if let id = TeamSheetSource.current { await team.load(sheetId: id) }
                    }
                    working = false
                    if ok, note == nil { dismiss() }
                }
            } label: {
                HStack(spacing: 6) {
                    if working { ProgressView().controlSize(.small) } else { Image(systemName: symbol) }
                    Text(label)
                }
            }
            .buttonStyle(.borderedProminent)
            Text(detail).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
