//
//  TeamNotifications.swift
//  SolaPraise
//
//  배정 · 응답 · 콘티 알림: told without opening the app — when the leader
//  puts you on a part, when a service this week is still waiting on your
//  answer, when a 콘티 is put up for a service you play at, and — for
//  whoever prepares it — when a teammate puts a chart on one of its songs.
//
//  WHY: the in-app line at the top of 예배 준비 only helps someone who opens
//  예배 준비. Most of the team opens it when asked to. The early-morning
//  background refresh reads the team sheet now and then and says what is
//  new, once each — local notifications, no server.
//
//  Best effort by nature: iOS decides when a background refresh runs, and
//  a refresh after the app was quit may not have the team sheet's sign-in
//  ready. Nothing here is the only way to learn anything.
//

import Foundation
import UserNotifications

@MainActor
enum TeamNotifications {

    static let enabledKey = "team.notifications"
    private static let notifiedKey = "team.notifiedAssignments"
    private static let remindedKey = "team.remindedAnswers"

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// The assignment keys already said — in the app or by a notification —
    /// so each is said once.
    static func markNotified(_ keys: [String]) {
        var set = Set(UserDefaults.standard.stringArray(forKey: notifiedKey) ?? [])
        set.formUnion(keys)
        UserDefaults.standard.set(Array(set.suffix(300)), forKey: notifiedKey)
    }

    /// Reads what the team store holds now and notifies what is new.
    static func check(team: TeamStore, email: String?) async {
        guard enabled, let email, let me = team.rosterName(for: email) else { return }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }

        let notified = Set(UserDefaults.standard.stringArray(forKey: notifiedKey) ?? [])
        for entry in team.assignments(of: me) where !notified.contains(entry.key) {
            let content = UNMutableNotificationContent()
            content.title = RosterMessage.day(entry.service.date) + " " + entry.service.title
            content.body = RosterMessage.withRo(entry.parts.joined(separator: ", ")) + " 배정되었습니다."
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "assign-" + entry.key, content: content, trigger: nil))
            markNotified([entry.key])
        }

        // This week's services not yet answered — once each.
        var reminded = Set(UserDefaults.standard.stringArray(forKey: remindedKey) ?? [])
        let soon = Calendar.current.date(byAdding: .day, value: 6, to: Date()) ?? Date()
        for service in team.services where !service.isPast && service.date <= soon && !reminded.contains(service.id) {
            guard !team.hasAnswered(service, email: email, name: me) else { continue }
            let content = UNMutableNotificationContent()
            content.title = RosterMessage.day(service.date) + " " + service.title
            content.body = "아직 응답하지 않았습니다 — 가능 · 미정 · 어려움을 알려 주세요."
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "answer-" + service.id, content: content, trigger: nil))
            reminded.insert(service.id)
        }
        UserDefaults.standard.set(Array(reminded.suffix(100)), forKey: remindedKey)

        await contis(team: team, email: email, me: me, center: center)
    }

    private static let contiKey = "team.notifiedContis"
    private static let proposalKey = "team.notifiedProposals"

    /// A 콘티 put up for a service this member plays at, once per version —
    /// unless they put it up, or have already seen it in the app. And for
    /// whoever prepares a 콘티: a chart a teammate put on one of its songs.
    private static func contis(team: TeamStore, email: String, me: String, center: UNUserNotificationCenter) async {
        var said = Set(UserDefaults.standard.stringArray(forKey: contiKey) ?? [])
        for entry in team.assignments(of: me) {
            let manifests = team.manifests(for: entry.service)
            guard let latest = manifests.first, latest.by != me else { continue }
            let scope = ContiChoice.scope(entry.service)
            // By identity: a version taken down and made again is said again.
            let key = ContiManifest.fileKey(scope: scope, version: latest.version) + "@" + latest.identity
            guard !said.contains(key), ContiManifest.isUnseen(latest) else { continue }
            let what = manifests.dropFirst().first.map {
                ContiManifest.summary(ContiManifest.changes(from: $0.working, to: latest.working, same: PlanSongTitle.sameSong)) {
                    PlanSongTitle.split($0).title
                }
            } ?? "곡 \(latest.songs.count)개"
            let content = UNMutableNotificationContent()
            content.title = RosterMessage.day(entry.service.date) + " " + entry.service.title
            content.body = "콘티 v\(latest.version)이 올라왔습니다" + (what.isEmpty ? "." : " — " + what)
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "conti-" + key, content: content, trigger: nil))
            said.insert(key)
        }
        UserDefaults.standard.set(Array(said.suffix(200)), forKey: contiKey)

        var proposed = Set(UserDefaults.standard.stringArray(forKey: proposalKey) ?? [])
        let recent = Date().addingTimeInterval(-2 * 86_400)
        let soon = Date().addingTimeInterval(8 * 86_400)
        for service in team.services where !service.isPast && service.date <= soon {
            let preparing = team.latestManifest(for: service)?.by == me
                || (team.hasLeaderColumn && team.isLeader(email: email))
            guard preparing else { continue }
            for chart in team.attachments(for: service)
            where !chart.belongsToService && !proposed.contains(chart.fileId)
                && (chart.addedAt ?? .distantPast) > recent
                && chart.addedBy.lowercased() != email.lowercased() && !team.isLeader(email: chart.addedBy) {
                let who = team.rosterName(for: chart.addedBy) ?? "팀원"
                let content = UNMutableNotificationContent()
                content.title = RosterMessage.day(service.date) + " " + service.title
                content.body = "\(who) 님이 「\(PlanSongTitle.split(chart.song).title)」에 악보를 올렸습니다 — 전체 악보에서 비교해 보세요."
                content.sound = .default
                try? await center.add(UNNotificationRequest(identifier: "proposal-" + chart.fileId, content: content, trigger: nil))
                proposed.insert(chart.fileId)
            }
        }
        UserDefaults.standard.set(Array(proposed.suffix(300)), forKey: proposalKey)
    }
}
