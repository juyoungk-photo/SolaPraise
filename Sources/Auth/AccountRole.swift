//
//  AccountRole.swift
//  SolaPraise
//
//  The three Google sign-ins, each named once, with what it is for and
//  which account to pick — said on every button that asks for one.
//
//  WHY: the same second account was 「플래닝 계정」 in one place, 「다른
//  계정으로 시트 연결」 in another, 「다른 계정·드라이브 권한 연결」 and
//  「추가 연결」 in two more, and every button said only 「Google 로그인」.
//  Google's own screen then lists every account on the phone and asks
//  which — with nothing to say which one this step wants, or what it will
//  be used for. A person signed the YouTube account into the sheet, or
//  the church account into YouTube, and found out later.
//

import SwiftUI

enum AccountRole {
    /// The main sign-in: the person's own YouTube.
    case youtube
    /// 「찬양팀 Archive 올리기 (Drive)」: the second sign-in, for Drive
    /// (PlanningAuth) — and the Signup 계정 when its address is the one on
    /// the roster (ActingAccount). Named for what it does, not whose it is:
    /// most of a team has no church address.
    case church
    /// The church account again, for its YouTube: the team's playlists
    /// (ChurchYouTubeAuth).
    case churchYouTube
    /// The church's 교제 channel, read-only (ChannelManagerAuth).
    case channelManager

    var name: String {
        switch self {
        case .youtube:        return "YouTube 계정"
        case .church:         return "찬양팀 Archive (Drive)"
        case .churchYouTube:  return "교회 계정 YouTube"
        case .channelManager: return "채널 관리 계정"
        }
    }

    /// What it is used for, in one line.
    var purpose: String {
        switch self {
        case .youtube:
            return "Signup(응답), 내 재생목록, 공동 작업자로 팀 재생목록"
        case .church:
            return "악보 · 콘티 PDF를 찬양팀 Archive(드라이브)에 올리기"
        case .churchYouTube:
            return "보관 재생목록과 팀 콘티 재생목록을 교회 채널에 두기"
        case .channelManager:
            return "관리하는 교제 채널의 일부 공개 예배를 멤버에게 공유 (읽기만)"
        }
    }

    /// Which account to choose on Google's screen.
    var pick: String {
        switch self {
        case .youtube:
            return "재생목록이 있는 내 개인 계정을 고르세요."
        case .church:
            return "올릴 계정을 고르세요 — 교회 주소가 있으면 그것, 없으면 개인 Gmail. YouTube 계정은 그대로 둡니다."
        case .churchYouTube:
            return "교회 계정을 한 번 더 고르세요 — Google이 드라이브와 YouTube 권한을 따로 묻습니다."
        case .channelManager:
            return "그 채널을 관리하는 계정(브랜드 채널이면 그 채널)을 고르세요."
        }
    }

    var signInLabel: String {
        switch self {
        case .youtube:        return "YouTube 계정으로 로그인"
        case .church:         return "찬양팀 Archive 올리기 (Drive) 연결"
        case .churchYouTube:  return "교회 계정으로 YouTube 연결"
        case .channelManager: return "채널 관리 계정 연결"
        }
    }

    var symbol: String {
        switch self {
        case .youtube:        return "play.rectangle"
        case .church:         return "icloud.and.arrow.up"
        case .churchYouTube:  return "music.note.list"
        case .channelManager: return "person.badge.key"
        }
    }
}

/// A sign-in button that says, before it is pressed, which account and
/// what for.
struct AccountSignInButton: View {
    let role: AccountRole
    var prominent = false
    /// Says what the account is for under the button — off where the uses
    /// are listed beside it (설정), leaving only which account to pick.
    var explains = true
    let action: () async -> Void

    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if prominent {
                    button.buttonStyle(.borderedProminent)
                } else {
                    button.buttonStyle(.bordered)
                }
            }
            .disabled(working)
            if explains {
                Text(role.purpose)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(role.pick)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private var button: some View {
        Button {
            working = true
            Task {
                await action()
                working = false
            }
        } label: {
            HStack(spacing: 6) {
                if working { ProgressView().controlSize(.small) } else { Image(systemName: role.symbol) }
                Text(role.signInLabel)
            }
        }
    }
}

extension ActingAccount {
    /// Which sign-in, in the words the screens use.
    var role: AccountRole { self == .archive ? .church : .youtube }
}
