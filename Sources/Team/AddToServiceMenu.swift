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
    /// Where the song begins in the video, when it was come to by a link
    /// that named a place (PlayableVideo.start): kept in the 순서's link.
    var start: Int? = nil
    /// Where it stops, when that is marked too.
    var end: Int? = nil
    @ViewBuilder var label: Label

    @EnvironmentObject private var team: TeamStore

    var body: some View {
        let upcoming = team.upcomingForConti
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
            title: title, videoId: videoId, key: key, channel: channel, start: start, end: end,
            to: service, sheetId: sheetId
        )
        // Said where the person is looking. The 콘티 is on another tab, and
        // an add with no visible result was being made again and again.
        switch result {
        case .added:
            Toast.shared.show("\(name) 콘티에 추가했습니다"
                              + (YouTubeID.spanText(start: start, end: end).map { " · \($0)" } ?? ""))
        case .alreadyThere:
            Toast.shared.show("이미 \(name) 콘티에 있습니다",
                              symbol: "info.circle.fill", tint: .blue)
        case .misplaced:
            Toast.shared.show(TeamStore.misplacedMessage,
                              symbol: "exclamationmark.triangle.fill", tint: .orange)
        case .failed(let message):
            Toast.shared.show("추가하지 못했습니다: \(message)",
                              symbol: "xmark.octagon.fill", tint: .red)
        }
    }
}

extension TeamStore {
    /// The services a song can be put into from anywhere in the app: the
    /// coming ones, rehearsals aside. Those this person may change
    /// (mayEditConti) are chosen from; the rest are shown greyed.
    var upcomingForConti: [TeamService] {
        Array(services.filter { !$0.isPast && !$0.isRehearsal }.prefix(8))
    }

    static let misplacedMessage = "시트의 다른 칸에 들어갔습니다 — 예배 준비에서 확인하세요"
}

/// 담아 둔 곡 → a service's 콘티: the songs ticked, in the draft's order,
/// each added as 콘티에 추가 adds one (TeamStore.appendSong) — the same
/// guards, the same versions and keys, after the songs already there.
///
/// Only for someone signed up, like 콘티에 추가: the caller shows the way
/// in only when TeamStore.isSignedUpMember.
struct AddSongsToServiceSheet: View {
    let entries: [SongIndex.Entry]

    @EnvironmentObject private var team: TeamStore
    @ObservedObject private var draft = SongDraft.shared
    @Environment(\.dismiss) private var dismiss

    @State private var serviceID: TeamService.ID?
    /// Songs left out, by id — all are in until unticked: the draft is
    /// already the person's choice, in the order they set.
    @State private var leftOut: Set<String> = []
    @State private var adding = false
    @State private var failure: String?

    private var service: TeamService? {
        team.upcomingForConti.first { $0.id == serviceID }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("넣을 예배") {
                    let upcoming = team.upcomingForConti
                    if upcoming.isEmpty {
                        Text(team.isLoading ? "예배 일정을 읽는 중…" : "다가오는 예배가 없습니다")
                            .foregroundStyle(.secondary)
                    } else if !upcoming.contains(where: team.mayEditConti) {
                        Text(team.contiClosedReason()).foregroundStyle(.secondary)
                    }
                    ForEach(upcoming) { service in
                        let mine = team.mayEditConti(service)
                        Button { serviceID = service.id } label: {
                            HStack {
                                Image(systemName: serviceID == service.id ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(mine ? Color.accentColor : .secondary)
                                Text(service.date.formatted(.dateTime.month().day().weekday()) + " " + service.title)
                                    .foregroundStyle(mine ? Color.primary : .secondary)
                                Spacer(minLength: 0)
                                if !mine { Text("신청 안 함").font(.dense(.caption)).foregroundStyle(.secondary) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!mine)
                    }
                }
                Section {
                    ForEach(entries) { entry in
                        let there = alreadyThere(entry)
                        let picked = !there && !leftOut.contains(entry.id)
                        Button {
                            if leftOut.contains(entry.id) { leftOut.remove(entry.id) } else { leftOut.insert(entry.id) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(there ? Color.secondary : .accentColor)
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title).foregroundStyle(there ? Color.secondary : .primary).lineLimit(1)
                                    HStack(spacing: 4) {
                                        if let key = entry.key?.name { SongTag(text: key, tint: .accentColor) }
                                        if there {
                                            Text("이미 이 콘티에 있음").font(.dense(.caption)).foregroundStyle(.secondary)
                                        } else if draft.video(for: entry.title) != nil {
                                            Text("고른 영상으로"
                                                 + (YouTubeID.spanText(start: draft.start(for: entry.title),
                                                                       end: draft.end(for: entry.title)).map { " · \($0)" } ?? ""))
                                                .font(.dense(.caption)).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(there)
                    }
                } header: {
                    Text("넣을 곡 — 담아 둔 순서대로")
                } footer: {
                    Text("콘티에 이미 있는 곡 뒤에 붙습니다. 키는 곡에 적힌 키, 없으면 팀이 지난번에 부른 키로 넣습니다.")
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.dense(.footnote)) }
                }
            }
            .navigationTitle("예배 콘티에 넣기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(adding ? "넣는 중…" : "\(chosen.count)곡 넣기") { Task { await add() } }
                        .disabled(adding || service == nil || chosen.isEmpty)
                }
            }
            .onAppear {
                if serviceID == nil { serviceID = team.upcomingForConti.first(where: team.mayEditConti)?.id }
            }
        }
    }

    /// The songs to add, in the draft's order.
    private var chosen: [SongIndex.Entry] {
        entries.filter { !leftOut.contains($0.id) && !alreadyThere($0) }
    }

    private func alreadyThere(_ entry: SongIndex.Entry) -> Bool {
        guard let service else { return false }
        return team.plan(for: service).contains { item in
            item.kind == .song && PlanSongTitle.split(item.title).title.components(separatedBy: " + ")
                .contains { PlanSongTitle.sameSong($0, entry.title) }
        }
    }

    private func add() async {
        guard let service, let sheetId = TeamSheetSource.current else { return }
        adding = true
        failure = nil
        defer { adding = false }
        var added = 0, there = 0
        // One at a time, in order: each reads the sheet as the last left it,
        // so the 순서 numbers follow on (TeamStore.appendSong).
        for entry in chosen {
            let video = draft.video(for: entry.title) ?? entry.videos.first
            let result = await team.appendSong(
                title: entry.title, videoId: video, key: entry.key?.name,
                channel: video.flatMap { SongIndexStore.shared.videos[$0]?.channel },
                // The place marked in the picked version (SongDraft.start).
                start: draft.start(for: entry.title), end: draft.end(for: entry.title),
                to: service, sheetId: sheetId)
            switch result {
            case .added: added += 1
            case .alreadyThere: there += 1
            case .misplaced:
                failure = TeamStore.misplacedMessage
            case .failed(let message):
                failure = (added > 0 ? "\(added)곡을 넣은 뒤 멈췄습니다: " : "넣지 못했습니다: ") + message
            }
            if failure != nil { break }
        }
        let name = service.date.formatted(.dateTime.month(.defaultDigits).day()) + " " + service.title
        if failure == nil {
            Toast.shared.show("\(name) 콘티에 \(added)곡 넣었습니다" + (there > 0 ? " · \(there)곡은 이미 있음" : ""))
            dismiss()
        }
    }
}
