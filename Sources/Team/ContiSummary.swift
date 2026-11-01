//
//  ContiSummary.swift
//  SolaPraise
//
//  순서 요약: a finished 콘티 as the short paragraph the team passes around —
//
//      10/25 주일2부 예배
//
//      1. 곡 제목 G
//      2. 곡 제목 G
//
//      헌금찬양: 곡 제목 D
//      헌신찬양: 곡 제목 A
//      팀연습: 11시 (시편인도: 이름)
//      —
//
//      CCC 찬양콘티
//      https://www.youtube.com/playlist?list=…
//
//  WHY: once the 콘티 is set, a leader retyped exactly this into the chat
//  every week, from the 순서 already on the screen. The songs are numbered
//  as sung; the 헌금 and 헌신 찬양 stand apart, as they come at another
//  point in the service. The text opens editable before it is sent — the
//  rehearsal is not always on the sheet.
//
//  The playlist last, after the closing mark (user, 2026-10-31): once the
//  콘티 is in it, its link is shared again with the songs. It is the
//  service's own (Schedule tab's 재생목록 column) when it has one, else the
//  team's (설정 › 팀 콘티 재생목록, usually CCC 찬양콘티) — the one
//  「재생목록으로 내보내기」 writes to. Its own line, so a chat app shows
//  the link's preview.
//
//  Pure, so the wording is checked (Tools/check-conti-summary.swift).
//

import Foundation

enum ContiSummary {

    struct Song {
        let title: String
        let key: String?
        let role: SongRole
    }

    struct Rehearsal {
        let date: Date
        /// Hour and minute as the sheet gives them; nil when it gives none —
        /// a guessed hour would be sent to the whole team as fact.
        let time: DateComponents?
        /// Who leads the rehearsal's devotion, by part: (「시편」, 「이름」).
        let leads: [(part: String, who: String)]
    }

    /// - dedication: the church sheet's 헌신찬양, used only when no song of
    ///   the 순서 is marked as one.
    struct Playlist {
        /// 「CCC 찬양콘티」; nil when not known — a service's own playlist.
        let title: String?
        let url: URL
    }

    static func text(day: Date, service: String, songs: [Song], dedication: String? = nil,
                     rehearsal: Rehearsal? = nil, playlist: Playlist? = nil,
                     calendar: Calendar = .current) -> String {
        var blocks: [[String]] = [[heading(day: day, service: service, calendar: calendar)]]

        let plain = songs.filter { $0.role == .plain }
        if !plain.isEmpty {
            blocks.append(plain.enumerated().map { "\($0.offset + 1). " + line($0.element) })
        }

        var extras: [String] = []
        for song in songs {
            if case .offering = song.role { extras.append("헌금찬양: " + line(song)) }
        }
        let marked = songs.filter { $0.role == .dedication }
        if !marked.isEmpty {
            extras += marked.map { "헌신찬양: " + line($0) }
        } else if let dedication = dedication?.trimmingCharacters(in: .whitespaces), !dedication.isEmpty {
            extras.append("헌신찬양: " + dedication)
        }
        if let rehearsal, let said = rehearsalLine(rehearsal, serviceDay: day, calendar: calendar) {
            extras.append(said)
        }
        if !extras.isEmpty { blocks.append(extras) }
        // The closing mark under whatever came last.
        blocks[blocks.count - 1].append("—")
        if let playlist {
            let title = playlist.title?.trimmingCharacters(in: .whitespaces)
            blocks.append([(title?.isEmpty == false ? title! : "찬양 재생목록"), playlist.url.absoluteString])
        }

        return blocks.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    /// 「10/25 주일2부 예배」: 「예배」 kept at the end, after a space, only
    /// when the service's name has it — 「금요 Worship」 stays as it is.
    static func heading(day: Date, service: String, calendar: Calendar = .current) -> String {
        let d = calendar.dateComponents([.month, .day], from: day)
        let date = "\(d.month ?? 0)/\(d.day ?? 0)"
        let raw = service.trimmingCharacters(in: .whitespaces)
        let name = raw.replacingOccurrences(of: " ", with: "").hasSuffix("예배")
            ? ContiCaption.serviceName(raw) + " 예배"
            : raw
        return [date, name].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 「곡 제목 G」.
    static func line(_ song: Song) -> String {
        let title = song.title.trimmingCharacters(in: .whitespaces)
        guard let key = song.key?.trimmingCharacters(in: .whitespaces), !key.isEmpty else { return title }
        return title + " " + key
    }

    /// 「팀연습: 11시 (시편인도: 이름)」; on another day, with the day —
    /// 「팀연습: 10/24(토) 9시 30분」. Nothing when there is nothing to say.
    static func rehearsalLine(_ rehearsal: Rehearsal, serviceDay: Date, calendar: Calendar = .current) -> String? {
        var when: [String] = []
        if !calendar.isDate(rehearsal.date, inSameDayAs: serviceDay) {
            when.append(RosterMessage.day(rehearsal.date, calendar: calendar))
        }
        if let time = rehearsal.time, let hour = time.hour { when.append(clock(hour: hour, minute: time.minute ?? 0)) }
        let leads = rehearsal.leads
            .filter { !$0.who.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { "\(leadLabel($0.part)): \($0.who)" }
        guard !when.isEmpty || !leads.isEmpty else { return nil }
        var line = "팀연습:"
        if !when.isEmpty { line += " " + when.joined(separator: " ") }
        if !leads.isEmpty { line += " (" + leads.joined(separator: ", ") + ")" }
        return line
    }

    /// 「11시」, 「9시 30분」 — the way the team writes it in the chat; 1:30 PM
    /// is 「1시 30분」, as nobody rehearses at 1:30 in the night.
    static func clock(hour: Int, minute: Int) -> String {
        let h = hour % 12 == 0 ? 12 : hour % 12
        return minute == 0 ? "\(h)시" : "\(h)시 \(minute)분"
    }

    /// A rehearsal's part that is a devotion, not an instrument: 시편, 말씀,
    /// 묵상, 기도, QT.
    static func isDevotion(_ part: String) -> Bool {
        let key = part.replacingOccurrences(of: " ", with: "").lowercased()
        return ["시편", "말씀", "묵상", "기도", "큐티", "qt"].contains { key.contains($0) }
    }

    /// 「시편」 → 「시편인도」; 「기도」 and anything already 「…인도」 as written.
    static func leadLabel(_ part: String) -> String {
        let name = part.trimmingCharacters(in: .whitespaces)
        let key = name.replacingOccurrences(of: " ", with: "")
        return key.hasSuffix("인도") || key.hasSuffix("기도") ? name : name + "인도"
    }
}
