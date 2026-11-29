//
//  TodaySteps.swift
//  SolaPraise
//
//  The parts of the 오늘 screen that are not the day's readings: the
//  songs the readings lead to, the team's next service, and what a step
//  and its buttons look like. The readings themselves — 오늘의 시편,
//  매일성경 — are in HomeView, with the days and the lookups they step
//  through.
//
//  Each part that follows something of its own is a view of its own:
//  the service step observes the team, the songs step reads the catalog,
//  and neither draws the screen again when it changes.
//

import SwiftUI

// MARK: - A step

extension View {
    /// One step of the day's way: a quiet block, the same on both devices.
    func todayStep() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A step's name with its symbol: 「오늘의 시편」.
struct TodayStepTitle: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.footnote)
                .foregroundStyle(.tint)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
    }
}

/// 「말씀」, 「찬양」, 「바로가기」: what the steps under it are.
struct TodaySectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A step's buttons: 읽기 · 듣기. The one the step is for is filled.
struct TodayActionStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .foregroundStyle(prominent ? Color.white : Color.accentColor)
            .background(Capsule().fill(prominent ? Color.accentColor : Color.accentColor.opacity(0.14)))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - 이 말씀의 찬양

/// The songs made from the day's readings, to play along (TodaySongs).
///
/// It reads the catalog, not the song index: the index is built for the
/// 찬양 tab from thousands of videos, and nothing that heavy starts for
/// the first screen. The catalog is read once for the whole app, off the
/// main thread, and each song's video is the one the catalog holds.
struct TodaySongsStep: View {
    /// 오늘의 시편, then the 매일성경 passage where the day has one.
    let readings: [ScriptureReference.Passage]
    /// To the 찬양 tab.
    let onMore: () -> Void

    @Environment(\.playerActions) private var host: PlayerHost!
    @Environment(\.horizontalSizeClass) private var sizeClass

    private enum Found: Equatable {
        case reading
        /// This build has no catalog.
        case noCatalog
        /// The readings' songs, and the psalms' from the day's on: what
        /// plays when the readings have none.
        case songs(ofReadings: [TodaySongs.Row], ofPsalms: [TodaySongs.Row])
    }

    @State private var found = Found.reading

    /// As many as say what is there without becoming a list to scroll:
    /// the rest follow in the queue.
    private var shownRows: Int { sizeClass == .regular ? 6 : 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TodayStepTitle(title: "이 말씀의 찬양", symbol: "music.note")
            switch found {
            case .reading:
                ProgressView().controlSize(.small)
            case .noCatalog:
                note("이 빌드에는 찬양집 목록이 없습니다.")
                moreButton
            case let .songs(ofReadings, ofPsalms):
                let own = ofReadings.filter { $0.video != nil }
                let psalms = ofPsalms.filter { $0.video != nil }
                if !own.isEmpty {
                    songs(own, title: "\(readings.map(TodaySongs.name).joined(separator: " · "))의 찬양",
                          unplayable: ofReadings.count - own.count)
                    // Of the rows in sight: said of a list that shows no
                    // such row, it explains nothing.
                    if own.prefix(shownRows).contains(where: { !$0.exact }) {
                        note("흐린 절은 같은 장의 다른 절에서 나온 곡입니다.")
                    }
                } else if !psalms.isEmpty {
                    note("오늘 읽는 말씀에서 나온 곡은 찬양집에 아직 없습니다. 가까운 시편의 찬양으로 이어집니다.")
                    songs(psalms, title: "시편의 찬양", unplayable: 0)
                } else {
                    note("오늘 읽는 말씀에서 나온 곡은 찬양집에 아직 없습니다.")
                    moreButton
                }
            }
        }
        .todayStep()
        .task(id: readings.map(\.id)) { await find() }
    }

    private func find() async {
        let read = await Task.detached(priority: .userInitiated) {
            (SongScripture.bundled, SongCatalog.bundled)
        }.value
        guard let scripture = read.0, let catalog = read.1 else {
            found = .noCatalog
            return
        }
        let own = TodaySongs.rows(readings: readings, scripture: scripture, video: catalog.video)
        // The psalms' songs only where the readings' have nothing to play.
        var psalms: [TodaySongs.Row] = []
        if !own.contains(where: { $0.video != nil }), let psalm = readings.first(where: \.isPsalms) {
            psalms = TodaySongs.bookRows(code: "PSA", from: psalm.chapter, scripture: scripture, video: catalog.video)
        }
        found = .songs(ofReadings: own, ofPsalms: psalms)
    }

    // MARK: Songs

    @ViewBuilder
    private func songs(_ rows: [TodaySongs.Row], title: String, unplayable: Int) -> some View {
        Button { play(rows, from: 0) } label: {
            Label("\(rows.count)곡 이어 듣기", systemImage: "play.fill")
        }
        .buttonStyle(TodayActionStyle(prominent: true))
        .accessibilityLabel("\(title) \(rows.count)곡 이어 듣기")

        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.prefix(shownRows).enumerated()), id: \.element.id) { index, row in
                Button { play(rows, from: index) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.place)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(row.exact ? Color.accentColor : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 64, alignment: .leading)
                        Text(row.title)
                            .font(.subheadline)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "play.circle")
                            .font(.body)
                            .foregroundStyle(.tint)
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(row.title), \(row.place), 여기부터 듣기")
                if index < min(rows.count, shownRows) - 1 { Divider() }
            }
        }

        let more = rows.count - min(rows.count, shownRows)
        let tail = [more > 0 ? "외 \(more)곡이 이어서 나옵니다" : nil,
                    unplayable > 0 ? "영상 없는 \(unplayable)곡은 찬양 탭 「말씀」에 있습니다" : nil].compactMap { $0 }
        if !tail.isEmpty { note(tail.joined(separator: " · ")) }
    }

    private func play(_ rows: [TodaySongs.Row], from index: Int) {
        let queue = rows.compactMap { row in row.video.map { PlayableVideo(id: $0, title: row.title) } }
        guard !queue.isEmpty else { return }
        host.play(queue: queue, startIndex: index, purpose: .worship, curated: true)
    }

    private var moreButton: some View {
        Button(action: onMore) { Label("찬양 탭에서 듣기", systemImage: "music.note") }
            .buttonStyle(TodayActionStyle())
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 이번 주 예배

/// The team's next service with songs in its 순서: what the day's way
/// ends at — and begins with on the day before and the day itself, when
/// it is what the screen is opened for.
///
/// The same step in two places, and each draws it only when the day says
/// it is its turn (`place`): the screen need not follow the team to know
/// where the step goes.
struct TodayServiceStep: View {
    enum Place { case first, last }
    let place: Place
    /// To the 예배 tab.
    let onOpen: () -> Void

    @EnvironmentObject private var team: TeamStore
    @Environment(\.playerActions) private var host: PlayerHost!

    private struct Next {
        let service: TeamService
        let songs: [PlanItem]
        /// Days from today: 0 on the day.
        let days: Int
    }

    private var next: Next? {
        let today = Calendar.current.startOfDay(for: Date())
        for service in team.services.filter({ !$0.isPast && !$0.isRehearsal }).sorted(by: { $0.date < $1.date }) {
            let songs = team.plan(for: service).filter { $0.kind == .song }
            guard !songs.isEmpty else { continue }
            let day = Calendar.current.startOfDay(for: service.date)
            return Next(service: service, songs: songs,
                        days: Calendar.current.dateComponents([.day], from: today, to: day).day ?? 0)
        }
        return nil
    }

    var body: some View {
        if let next, (next.days <= 1) == (place == .first) {
            let playable = next.songs.filter { $0.videoId != nil }
            VStack(alignment: .leading, spacing: 10) {
                TodayStepTitle(title: title(next.days), symbol: "calendar.badge.clock")
                VStack(alignment: .leading, spacing: 3) {
                    Text(RosterMessage.day(next.service.date) + " " + next.service.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(next.songs.map { PlanSongTitle.split($0.title).title }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 8) {
                    if !playable.isEmpty {
                        Button {
                            host.play(queue: playable.compactMap { item in
                                          item.videoId.map { PlayableVideo(id: $0, title: item.title) }
                                      },
                                      startIndex: 0, purpose: .worship, curated: true)
                        } label: {
                            Label("찬양 \(playable.count)곡 듣기", systemImage: "play.fill")
                        }
                        .buttonStyle(TodayActionStyle(prominent: place == .first))
                    }
                    Button(action: onOpen) { Label("예배 준비", systemImage: "chevron.right") }
                        .buttonStyle(TodayActionStyle())
                }
            }
            .todayStep()
        }
    }

    private func title(_ days: Int) -> String {
        switch days {
        case 0: return "오늘 예배"
        case 1: return "내일 예배"
        case 2...6: return "이번 주 예배"
        default: return "다음 예배"
        }
    }
}

// MARK: - 바로가기

/// One shortcut on the shelf: a channel's episode for the day, a
/// playlist, a video, a search kept. Small on purpose — the shelf is
/// what one keeps within reach, under the day's way and not instead of
/// it.
struct ShortcutTile: View {
    let card: HomeCard
    let subtitle: String?
    let thumbnailURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    if let thumbnailURL {
                        CachedAsyncImage(url: thumbnailURL) { phase in
                            switch phase {
                            case .success(let image): image.resizable().scaledToFill()
                            default: placeholder
                            }
                        }
                    } else {
                        placeholder
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: card.kind.symbolName)
                        .font(.caption2)
                        .foregroundStyle(.tint)
                    Text(card.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                // A line always, so tiles with and without one stand level.
                Text(subtitle ?? " ")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Stands in for missing artwork: the card's own symbol on a wash.
    private var placeholder: some View {
        Color.accentColor.opacity(0.14)
            .overlay {
                Image(systemName: card.kind.symbolName)
                    .font(.title3)
                    .foregroundStyle(.tint.opacity(0.8))
            }
    }
}
