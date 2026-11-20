//
//  AddToServiceMenu.swift
//  SolaPraise
//
//  "이 곡을 콘티에" — from wherever the song is playing.
//
//  The decision that a song belongs in Sunday's set is made while listening
//  to it, not later in a spreadsheet. Everything between those two moments is
//  friction, and this removes it.
//
//  Only for someone signed up — signed in, on the team's roster
//  (TeamStore.isSignedUpMember); for anyone else the button is not there
//  (user, 2026-11-19). It opens on the coming services at once: those this
//  person plays in to choose, the others shown and greyed.
//

import SwiftUI

struct AddToServiceMenu<Label: View>: View {
    let title: String
    let videoId: String?
    /// A key the app already knows — from a chart, or published by the team.
    var key: String?
    /// The video's channel: it tells the team from the song in the title.
    var channel: String? = nil
    @ViewBuilder var label: Label

    @EnvironmentObject private var team: TeamStore

    var body: some View {
        let upcoming = Array(team.services.filter { !$0.isPast && !$0.isRehearsal }.prefix(8))
        // The services this person plays in (TeamStore.mayEditConti) to
        // choose; the others shown greyed, so the list is the week's.
        if TeamSheetSource.current != nil, team.isSignedUpMember {
            Menu {
                if upcoming.contains(where: team.mayEditConti) {
                    ForEach(upcoming) { service in
                        let mine = team.mayEditConti(service)
                        Button {
                            Task { await add(to: service) }
                        } label: {
                            Text(service.date.formatted(.dateTime.month().day().weekday())
                                 + " " + service.title + (mine ? "" : " · 신청 안 함"))
                        }
                        .disabled(!mine)
                    }
                } else if team.isLoading {
                    Text("예배 일정을 읽는 중…")
                } else if !upcoming.isEmpty {
                    Text(team.contiClosedReason())
                } else if !team.services.isEmpty {
                    Text("다가오는 예배가 없습니다")
                } else {
                    Button("예배 일정 불러오기", systemImage: "arrow.clockwise") {
                        Task { await readServices() }
                    }
                }
            } label: {
                label
            }
        }
    }

    private func readServices() async {
        guard let sheetId = TeamSheetSource.current else { return }
        await team.load(sheetId: sheetId)
        if team.services.isEmpty {
            Toast.shared.show("예배 일정을 읽지 못했습니다 — 예배 탭에서 확인하세요",
                              symbol: "exclamationmark.triangle.fill", tint: .orange)
        }
    }

    private func add(to service: TeamService) async {
        guard let sheetId = TeamSheetSource.current else { return }
        let name = service.date.formatted(.dateTime.month(.defaultDigits).day())
            + " " + service.title
        let result = await team.appendSong(
            title: title, videoId: videoId, key: key, channel: channel,
            to: service, sheetId: sheetId
        )
        // Said where the person is looking. The 콘티 is on another tab, and
        // an add with no visible result was being made again and again.
        switch result {
        case .added:
            Toast.shared.show("\(name) 콘티에 추가했습니다")
        case .alreadyThere:
            Toast.shared.show("이미 \(name) 콘티에 있습니다",
                              symbol: "info.circle.fill", tint: .blue)
        case .misplaced:
            Toast.shared.show("시트의 다른 칸에 들어갔습니다 — 예배 준비에서 확인하세요",
                              symbol: "exclamationmark.triangle.fill", tint: .orange)
        case .failed(let message):
            Toast.shared.show("추가하지 못했습니다: \(message)",
                              symbol: "xmark.octagon.fill", tint: .red)
        }
    }
}
