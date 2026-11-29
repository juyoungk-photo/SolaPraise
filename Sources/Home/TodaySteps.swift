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

// MARK: - 오늘의 찬양

/// One song for the day, and where it is from (TodaySongs.today): of the
/// 매일성경 passage, else of the psalm, else of the passage's chapter;
/// where the readings have none, one the team sings at the coming
/// service; and with no service in hand, the nearest psalm's.
///
/// It was the list of every song of the day's readings (user,
/// 2026-11-29: a day may have one or not — 「있으면 너무 좋고」 — and
/// nobody need hear every song of the psalm). The others are behind
/// 「N곡 더」, and play on after the one.
///
/// It reads the catalog, not the song index: the index is built for the
/// 찬양 tab from thousands of videos, and nothing that heavy starts for
/// the first screen. The catalog is read once for the whole app, off the
/// main thread, and each song's video is the one the catalog holds.
struct TodaySongsStep: View {
    /// The 매일성경 passage where the day has one, then 오늘의 시편.
    let readings: [ScriptureReference.Passage]
    /// To the 찬양 tab.
    let onMore: () -> Void

    @Environment(\.playerActions) private var host: PlayerHost!

    private enum Found: Equatable {
        case reading
        /// This build has no catalog.
        case noCatalog
        /// The readings' songs, and the psalms' from the day's on: what
        /// is left when the readings have none and no service is near.
        case songs(ofReadings: [TodaySongs.Row], ofPsalms: [TodaySongs.Row])
    }

    @State private var found = Found.reading
    @State private var showsOthers = false

    /// The day, as a number that goes up by one: what turns a reading's
    /// several songs (TodaySongs.today).
    private var day: Int {
        Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TodayStepTitle(title: "오늘의 찬양", symbol: "music.note")
            switch found {
            case .reading:
                ProgressView().controlSize(.small)
            case .noCatalog:
                TodayServiceSong(day: day) {
                    note("이 빌드에는 찬양집 목록이 없습니다.")
                    moreButton
                }
            case let .songs(ofReadings, ofPsalms):
                if let today = TodaySongs.today(ofReadings, day: day) {
                    let queue = [today.one] + today.others
                    TodayOneSong(caption: caption(today.one), title: today.one.title) {
                        play(queue, from: 0)
                    } beside: {
                        if !today.others.isEmpty {
                            Button { showsOthers.toggle() } label: {
                                Label("\(today.others.count)곡 더",
                                      systemImage: showsOthers ? "chevron.up" : "chevron.down")
                            }
                            .buttonStyle(TodayActionStyle())
                        }
                    }
                    if showsOthers {
                        others(today.others, in: queue)
                        let unplayable = ofReadings.filter { $0.video == nil }.count
                        let notes = [today.others.contains { !$0.exact } ? "흐린 절은 같은 장의 다른 절에서 나온 곡입니다." : nil,
                                     unplayable > 0 ? "영상 없는 \(unplayable)곡은 찬양 탭 「말씀」에 있습니다." : nil]
                        ForEach(notes.compactMap { $0 }, id: \.self) { note($0) }
                    }
                } else {
                    // Nothing of the day's readings to play: the song is
                    // the week's service's — one to know by Sunday — and
                    // a psalm near the day's only where no service is.
                    TodayServiceSong(day: day) {
                        let psalms = ofPsalms.filter { $0.video != nil }
                        if let near = psalms.first {
                            TodayOneSong(caption: "가까운 시편 · \(near.from)", title: near.title) {
                                play(psalms, from: 0)
                            } beside: { EmptyView() }
                        } else {
                            note("오늘 읽는 말씀에서 나온 곡은 찬양집에 아직 없습니다.")
                            moreButton
                        }
                    }
                }
            }
        }
        .todayStep()
        .task(id: readings.map(\.id)) {
            showsOthers = false
            await find()
        }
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

    /// Where the song is from, as the line over its title: which of the
    /// day's readings, and its own verses.
    private func caption(_ row: TodaySongs.Row) -> String {
        guard row.exact else { return "같은 장 · \(row.from)" }
        let psalm = readings.first { $0.isPsalms && $0.verses == nil }.map(TodaySongs.name)
        return (row.reading == psalm ? "오늘의 시편 · " : "오늘 본문 · ") + row.from
    }

    // MARK: Songs

    /// The others, each to play from: the queue is the same one, begun
    /// further along.
    private func others(_ rows: [TodaySongs.Row], in queue: [TodaySongs.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                Button { play(queue, from: index + 1) } label: {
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
                if index < rows.count - 1 { Divider() }
            }
        }
    }

    private func play(_ rows: [TodaySongs.Row], from index: Int) {
        let queue = rows.compactMap { row in row.video.map { PlayableVideo(id: $0, title: row.title) } }
        guard !queue.isEmpty else { return }
        host.play(queue: queue, startIndex: min(index, queue.count - 1), purpose: .worship, curated: true)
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

/// The one song as the step shows it: where it is from, its name, and
/// 「듣기」 — with whatever stands beside that button.
private struct TodayOneSong<Beside: View>: View {
    let caption: String
    let title: String
    let play: () -> Void
    @ViewBuilder let beside: () -> Beside

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(caption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(title)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
            Button(action: play) { Label("듣기", systemImage: "play.fill") }
                .buttonStyle(TodayActionStyle(prominent: true))
                .accessibilityLabel("\(title) 듣기")
            beside()
        }
    }
}

/// One song of the coming service's 순서, where the day's readings have
/// none: the day still ends in a song, and it is one the congregation
/// will sing — another each day until the service. `otherwise` where no
/// service with songs to play is in hand: signed out, or none put up.
///
/// A view of its own so that the step above need not follow the team:
/// only this draws again when the team's sheet comes in.
private struct TodayServiceSong<Otherwise: View>: View {
    let day: Int
    @ViewBuilder let otherwise: () -> Otherwise

    @EnvironmentObject private var team: TeamStore
    @Environment(\.playerActions) private var host: PlayerHost!

    var body: some View {
        let next = TodayServiceStep.next(in: team)
        let songs = (next?.songs ?? []).compactMap { item in item.playable.map { (item: item, video: $0) } }
        if let next, !songs.isEmpty {
            let at = ((day % songs.count) + songs.count) % songs.count
            TodayOneSong(caption: "\(TodayServiceStep.title(next.days))에서 부를 곡",
                         title: PlanSongTitle.split(songs[at].item.title).title) {
                // The set from this song on: what comes after it there.
                host.play(queue: songs.map(\.video), startIndex: at, purpose: .worship, curated: true)
            } beside: { EmptyView() }
        } else {
            otherwise()
        }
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

    struct Next {
        let service: TeamService
        let songs: [PlanItem]
        /// Days from today: 0 on the day.
        let days: Int
    }

    private var next: Next? { Self.next(in: team) }

    /// The next service with songs in its 순서. One reading of it for
    /// this step and for 오늘의 찬양, which turns to its songs.
    @MainActor
    static func next(in team: TeamStore) -> Next? {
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
                TodayStepTitle(title: Self.title(next.days), symbol: "calendar.badge.clock")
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
                            host.play(queue: playable.compactMap(\.playable),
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

    static func title(_ days: Int) -> String {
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
