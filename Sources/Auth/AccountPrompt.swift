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
//  offered. The team's playlists — 보관 and the 콘티 재생목록 — ask for
//  the church account's YouTube first (ChurchYouTubeAuth), the YouTube
//  sign-in second; a person's own playlists ask for the main sign-in alone.
//

import SwiftUI

@MainActor
final class AccountPrompter: ObservableObject {
    static let shared = AccountPrompter()

    enum Kind { case team, teamPlaylist, youtube }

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
    @EnvironmentObject private var churchYouTube: ChurchYouTubeAuth
    @EnvironmentObject private var team: TeamStore
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var note: String?

    private var churchLabel: String {
        AppSecrets.churchAccountDomain.map { "교회 주소(@\($0))로 로그인" } ?? "교회 계정으로 로그인"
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
                    Section {
                        choice(churchLabel, symbol: AccountRole.church.symbol,
                               detail: "팀 시트와 악보 업로드에 씁니다. 내 YouTube는 그대로 둡니다.") {
                            await planning.signIn()
                            if let email = planning.email, let domain = AppSecrets.churchAccountDomain,
                               !email.lowercased().hasSuffix("@" + domain.lowercased()) {
                                note = "\(email)은 교회 주소가 아니지만, 팀 시트가 이 계정과 공유되어 있으면 그대로 씁니다."
                            }
                            return planning.isSignedIn
                        }
                        choice("개인 Google 계정으로 로그인", symbol: AccountRole.youtube.symbol,
                               detail: "팀 시트와 내 YouTube 재생목록을 이 계정 하나로 씁니다.") {
                            await auth.signIn()
                            return auth.isSignedIn
                        }
                    } footer: {
                        Text("교회 주소가 없으면 개인 계정으로 로그인하세요. 팀 시트에는 고른 계정의 이름으로 응답과 순서가 기록됩니다.")
                    }
                case .teamPlaylist:
                    Section {
                        choice("교회 계정으로 YouTube 연결", symbol: AccountRole.church.symbol,
                               detail: "보관 재생목록과 팀 콘티 재생목록을 교회 채널에 둡니다.") {
                            await churchYouTube.signIn(hint: planning.email)
                            return churchYouTube.isSignedIn
                        }
                        choice(AccountRole.youtube.signInLabel, symbol: AccountRole.youtube.symbol,
                               detail: "그 재생목록을 만든 개인 계정이면 이쪽입니다.") {
                            await auth.signIn()
                            return auth.isSignedIn
                        }
                    } footer: {
                        Text("듣는 팀원은 로그인하지 않아도 재생목록을 열 수 있습니다. 재생목록을 고치는 사람만 연결하면 됩니다.")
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
                if let error = planning.lastError ?? churchYouTube.lastError ?? auth.lastError {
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
