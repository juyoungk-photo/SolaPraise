//
//  TeamSampleData.swift
//  SolaPraise
//
//  Sample roster and schedule, for looking at 예배 without a sheet.
//
//  DEBUG only, and deliberately shaped like the real thing: a run of Sundays
//  with a Friday and a rehearsal among them, some weeks fully answered, some
//  with 인도 missing, some with nobody having answered at all. A screen that
//  only ever gets looked at in its happy state is a screen whose awkward
//  states ship unseen.
//

#if DEBUG
import Foundation

enum TeamSampleData {

    @MainActor
    static func install(into store: TeamStore) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        func sunday(after weeks: Int) -> Date {
            let base = calendar.nextDate(
                after: today.addingTimeInterval(-86_400),
                matching: DateComponents(weekday: 1),
                matchingPolicy: .nextTime
            ) ?? today
            return calendar.date(byAdding: .weekOfYear, value: weeks, to: base) ?? base
        }

        let roles = ["인도", "반주", "Piano", "드럼", "베이스", "보컬"]
            .enumerated()
            .map { TeamRole(name: $0.element, order: Double($0.offset)) }

        var services: [TeamService] = []
        // Weeks already gone, so the past half of the list has something in
        // it — including a service whose songs are waiting to be archived.
        for week in -3 ..< 0 {
            services.append(TeamService(
                date: sunday(after: week),
                title: "주일 2부예배",
                time: "오전 11:30",
                location: "본당",
                notes: nil,
                assignments: [:]
            ))
        }
        for week in 0 ..< 6 {
            let day = sunday(after: week)
            services.append(TeamService(
                date: day,
                title: "주일 2부예배",
                time: "오전 11:30",
                location: "본당",
                notes: week == 0 ? "새가족 환영 주일입니다." : nil,
                assignments: week == 1 ? ["반주": "김은혜", "드럼": "성훈", "보컬": "지혜, 민수"] : [:]
            ))
            if week == 1 {
                services.append(TeamService(
                    date: calendar.date(byAdding: .day, value: -2, to: day) ?? day,
                    title: "금요 Worship",
                    time: "오후 7:30",
                    location: "소예배실",
                    notes: nil,
                    assignments: [:]
                ))
            }
            if week == 2 {
                services.append(TeamService(
                    date: calendar.date(byAdding: .day, value: -1, to: day) ?? day,
                    title: "팀연습",
                    time: "오전 9:30",
                    location: "본당",
                    notes: nil,
                    assignments: [:]
                ))
            }
        }
        services.sort { $0.date < $1.date }

        let people = [
            ("주영", "juyoung@example.com"),
            ("은혜", "eunhye@example.com"),
            ("민수", "minsu@example.com"),
            ("지혜", "jihye@example.com"),
            ("성훈", "sunghoon@example.com")
        ]

        var signups: [Date: [TeamSignup]] = [:]
        for (index, service) in services.enumerated() {
            let day = calendar.startOfDay(for: service.date)
            switch index % 3 {
            case 0:
                // Fully answered, both key parts taken.
                signups[day] = [
                    TeamSignup(role: "인도", email: people[0].1, name: people[0].0,
                               statusRaw: "available", row: 2 + index * 5),
                    TeamSignup(role: "반주", email: people[1].1, name: people[1].0,
                               statusRaw: "available", row: 3 + index * 5),
                    TeamSignup(role: "드럼", email: people[2].1, name: people[2].0,
                               statusRaw: "available", row: 4 + index * 5),
                    TeamSignup(role: "보컬", email: people[3].1, name: people[3].0,
                               statusRaw: "declined", row: 5 + index * 5)
                ]
            case 1:
                // 인도 missing — the state the row exists to shout about.
                signups[day] = [
                    TeamSignup(role: "베이스", email: people[2].1, name: people[2].0,
                               statusRaw: "available", row: 2 + index * 5),
                    TeamSignup(role: "보컬", email: people[4].1, name: people[4].0,
                               statusRaw: "away", row: 3 + index * 5)
                ]
            default:
                signups[day] = []
            }
        }

        func watch(_ id: String) -> URL? { YouTubeID.watchURL(id) }
        var plan = [
            PlanItem(order: 1, kind: .announcement, title: "환영과 광고", minutes: 3,
                     person: nil, key: nil, url: nil, notes: nil, row: 2),
            PlanItem(order: 2, kind: .song, title: "[새찬송가 546장] 주의 약속하신 말씀 위에 서 | 피아노 찬송",
                     minutes: 6, person: "주영", key: "G",
                     url: watch("EwY1Z6_6H3I"), notes: nil, row: 3),
            PlanItem(order: 3, kind: .song, title: "나의 믿음 주께 있네",
                     minutes: 5, person: "주영", key: "D",
                     // Linked part-way into a long medley: it plays from
                     // 4:58 and its row says 「4:58부터」 (PlanItem.startSeconds)
                     // — or, with -uiTestSongEnd N, to N seconds after:
                     // 「4:58–5:08」, and the queue goes on from there.
                     url: YouTubeID.watchURL("Xsnhus5FkKw", start: 298,
                                             end: DebugHarness.sampleSongEnd.map { 298 + $0 }), notes: "1절만 · 헌금찬양 · 헌금기도: 홍길동 형제님 · 진행: I(8마디) V1 C V2 C | B(도돌이) C×2 O(key 그대로)", row: 4),
            PlanItem(order: 4, kind: .prayer, title: "대표기도", minutes: 4,
                     person: "민수", key: nil, url: nil, notes: nil, row: 5),
            PlanItem(order: 5, kind: .sermon, title: "설교", minutes: 35,
                     person: "박요셉 목사", key: nil, url: nil, notes: nil, row: 6),
            PlanItem(order: 6, kind: .song, title: "주님 뜻대로 살기로 했네 No Turning Back | 더라이트 워십 2019 Live",
                     minutes: 4, person: "은혜", key: "A",
                     url: watch("0FM4gDmnPrk"), notes: nil, row: 7)
        ]

        // Two songs out of one video, each its own line with its own part
        // of it (-uiTestSampleMedley N): what a medley or a whole service
        // recording gives a 순서.
        if let at = DebugHarness.sampleMedley {
            let video = "9ypxWDqUNL4", n = abs(at)
            let first = PlanItem(order: 2, kind: .song, title: "주 내 아버지", minutes: 5, person: "주영", key: "G",
                                 url: YouTubeID.watchURL(video, start: nil, end: n), notes: nil, row: 3)
            let second = PlanItem(order: 3, kind: .song, title: "아 하나님의 은혜로", minutes: 2, person: "주영", key: "A",
                                  url: YouTubeID.watchURL(video, start: n, end: at < 0 ? 2 * n : nil), notes: nil, row: 4)
            plan.replaceSubrange(1...2, with: at < 0 ? [second, first] : [first, second])
            for index in plan.indices { plan[index].order = index + 1 }
        }

        // With a sample 콘티 file, a 순서 whose songs are the charts in it.
        if DebugHarness.sampleContiPath != nil {
            plan = [
                PlanItem(order: 1, kind: .song, title: "주 예수 내 산 소망", minutes: 5, person: "주영",
                         key: "D", url: nil, notes: nil, row: 2),
                PlanItem(order: 2, kind: .song, title: "거룩하신 전능의 주", minutes: 5, person: "주영",
                         key: "A", url: nil, notes: nil, row: 3),
                PlanItem(order: 3, kind: .prayer, title: "대표기도", minutes: 4, person: "민수",
                         key: nil, url: nil, notes: nil, row: 4),
                PlanItem(order: 4, kind: .song, title: "어려운 일 당할 때", minutes: 4, person: "은혜",
                         key: "F", url: nil, notes: nil, row: 5),
            ]
        }

        // The real 콘티 folder against a 순서 of the songs in its 10/11 콘티:
        //   -uiTestTeam -uiTestContiFolderPlan
        if DebugHarness.contiFolderPlan {
            plan = ["빚진 자", "구주 예수 의지함이", "주 예수 내 산 소망", "내게 있는 모든 것을", "이 땅의 황무함을 보소서"]
                .enumerated().map { index, title in
                    PlanItem(order: index + 1, kind: .song, title: title, minutes: 5, person: "주영",
                             key: ["G", "F", "D", "E", "A"][index], url: nil, notes: nil, row: index + 2)
                }
        }

        var plans: [Date: [PlanItem]] = [:]
        // Services already past sang one more song than those to come: a
        // song to carry on, for 순서 추가's 지난 예배 찬양.
        let carried = PlanItem(order: plan.count + 1, kind: .song, title: "내게 있는 모든 것을",
                               minutes: 4, person: "주영", key: "E", url: nil, notes: nil, row: plan.count + 2)
        for service in services where !service.isRehearsal {
            let past = service.date < calendar.startOfDay(for: Date())
            plans[calendar.startOfDay(for: service.date)] = past ? plan + [carried] : plan
        }
        // A 콘티 received as a PDF: the services to come have no 순서 yet —
        // or one begun (-uiTestImportPlan), a prayer after its first song.
        if DebugHarness.importContiPath != nil {
            let begun = (DebugHarness.importPlanTitles ?? []).enumerated().map { index, title in
                PlanItem(order: index + 1, kind: .song, title: title, minutes: 5, person: "주영",
                         key: ["G", "D", "A", "E"][index % 4], url: nil, notes: nil, row: index + 2)
            }
            var plan = begun
            if !plan.isEmpty {
                plan.insert(PlanItem(order: 0, kind: .prayer, title: "대표기도", minutes: 4, person: "민수",
                                     key: nil, url: nil, notes: nil, row: begun.count + 2), at: 1)
                plan = plan.enumerated().map { index, item in var copy = item; copy.order = index + 1; return copy }
            }
            for service in services where service.date >= calendar.startOfDay(for: Date()) {
                plans[calendar.startOfDay(for: service.date)] = plan
            }
        }

        // What the church office has filled in so far. Deliberately partial:
        // the nearest Sunday has both, the next has only a 설교제목, and the
        // ones after that have nothing — which is how the sheet actually
        // looks weeks ahead, and the state the block has to handle without
        // reading as an error.
        var churchNotes: [Date: ChurchNote] = [:]
        let sundays = services
            .filter { $0.title.contains("주일") && $0.date >= calendar.startOfDay(for: Date()) }
            .map { calendar.startOfDay(for: $0.date) }
            .sorted()
        if let first = sundays.first {
            churchNotes[first] = ChurchNote(date: first,
                                            dedicationSong: "주 은혜임을",
                                            sermonTitle: "기브아의 비극",
                                            offeringPrayer: "김철수 형제님")
        }
        if sundays.count > 1 {
            churchNotes[sundays[1]] = ChurchNote(date: sundays[1],
                                                 dedicationSong: nil,
                                                 sermonTitle: "다시 세우시는 하나님")
        }

        // A local score on two songs of every Sunday, when one is given —
        // so the 악보 stand can be opened from the real paperclip menu and
        // the service's 전체 악보 button without uploading anything:
        //   -uiTestTeam -uiTestSampleScore /path/to/score.pdf
        var attachments: [Date: [Attachment]] = [:]
        if let path = DebugHarness.sampleContiPath {
            for service in services where !service.isRehearsal {
                let day = calendar.startOfDay(for: service.date)
                attachments[day] = [Attachment(date: day, song: "", name: "팀원 콘티.pdf",
                                               fileId: "sample-conti-\(day.timeIntervalSince1970)",
                                               url: URL(fileURLWithPath: path), addedBy: "")]
            }
        }
        // With the real 콘티 folder: one song's chart attached after the 콘티,
        // as a team does while settling a song.
        if DebugHarness.contiFolderPlan, let path = DebugHarness.sampleScorePath {
            for service in services where !service.isRehearsal {
                let day = calendar.startOfDay(for: service.date)
                attachments[day] = [Attachment(date: day, song: "주 예수 내 산 소망", name: "주 예수 내 산 소망 (C).pdf",
                                               fileId: "sample-hope-\(day.timeIntervalSince1970)",
                                               url: URL(fileURLWithPath: path), addedBy: "", addedAt: Date())]
            }
        } else if let path = DebugHarness.sampleScorePath {
            // The nearest Sunday only, as a team puts charts up: the next
            // one has the same songs and none yet — what a song coming
            // round again looks like (TeamStore.earlierCharts).
            let today = calendar.startOfDay(for: Date())
            for service in services.filter({ !$0.isRehearsal && $0.date >= today }).prefix(1) {
                let day = calendar.startOfDay(for: service.date)
                attachments[day] = ["주의 약속하신 말씀 위에 서", "주님 뜻대로 살기로 했네"]
                    .enumerated().map { index, song in
                        Attachment(date: day, song: song, name: "\(song).pdf",
                                   fileId: "sample-\(index)-\(day.timeIntervalSince1970)",
                                   url: URL(fileURLWithPath: path), addedBy: "")
                    }
                // A second version of the first song, put up later in
                // another key — for the stand's version chips.
                attachments[day, default: []].append(
                    Attachment(date: day, song: "주의 약속하신 말씀 위에 서", name: "주의 약속하신 말씀 위에 서 (A).pdf",
                               fileId: "sample-0a-\(day.timeIntervalSince1970)",
                               url: URL(fileURLWithPath: path), addedBy: "", addedAt: Date()))
            }
        }

        // The 순서 begun for an import: its first song's own chart.
        if DebugHarness.importContiPath != nil, let first = DebugHarness.importPlanTitles?.first,
           let path = DebugHarness.sampleScorePath {
            let today = calendar.startOfDay(for: Date())
            for service in services where !service.isRehearsal && service.date >= today {
                let day = calendar.startOfDay(for: service.date)
                attachments[day] = [Attachment(date: day, song: first, name: "\(first) (G).pdf",
                                               fileId: "sample-own-\(day.timeIntervalSince1970)",
                                               url: URL(fileURLWithPath: path), addedBy: "",
                                               addedAt: Date().addingTimeInterval(-86_400))]
            }
        }

        store.installSample(
            services: services,
            roles: roles,
            signups: signups,
            plans: plans,
            members: Set(people.map { $0.1.lowercased() }),
            // The roster, with names — which is what the chips show, so a
            // harness without it was testing the fallback rather than the
            // thing people will see.
            roster: people.enumerated().map { index, person in
                TeamStore.Member(email: person.1, name: person.0,
                                 isActive: true, row: index + 2)
            },
            churchNotes: churchNotes,
            attachments: attachments
        )
        // A 콘티 put up by another leader — v1, then a v2 with a key
        // changed and a song taken off — as a member sees it arrive.
        if DebugHarness.samplePublished,
           let service = services.filter({ !$0.isRehearsal && $0.date >= calendar.startOfDay(for: Date()) }).first {
            store.installSamplePublished(for: service)
        }
        Task { await store.loadContiFolder() }
    }
}
#endif
