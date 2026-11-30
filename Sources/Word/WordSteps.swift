//
//  WordSteps.swift
//  SolaPraise
//
//  The parts of the 말씀 tab that are a view of their own: the Sunday
//  service's recording, the strip of the week's days, a step's note, and
//  a channel on the shelf. The steps themselves are laid out in
//  WordFeedView; 암송 is in MemoryViews.
//
//  Each part that follows something of its own observes it here — the
//  recording's place follows the team and the church's streams — so the
//  tab is not drawn again when that changes.
//

import SwiftUI

// MARK: - 예배 실황

/// The Sunday's whole service, from where the service begins — the place
/// the 찬양 tab's 예배 실황 row opens the same stream at
/// (ServiceRecordingPlaces): what someone marked 「여기부터」, else the
/// service's hour by the clock, not the broadcast test before it.
///
/// Which stream it is: the one the clock gives the team's service of that
/// Sunday, where the team's sheet is read — titles are typed by hand and
/// come in every shape — else the video whose title says so (`service`).
struct SundayServiceButton: View {
    let day: Date
    let service: WordVideo?
    /// What the church's Live playlists are filtered by (찬양's own).
    let filters: [String]
    var prominent = false

    @EnvironmentObject private var team: TeamStore
    @ObservedObject private var recordings = ServiceRecordingStore.shared
    @Environment(\.playerActions) private var host: PlayerHost!

    private var place: ServiceRecordingPlace? {
        let calendar = Calendar.current
        let places = recordings.places(team: team, filters: filters)
        if let ofDay = places.first(where: {
            calendar.isDate($0.service?.date ?? $0.recording.startedAt, inSameDayAs: day)
        }) {
            return ofDay
        }
        return service.flatMap { recordings.place(ofVideo: $0.id, team: team, filters: filters) }
    }

    var body: some View {
        if let place {
            let live = place.recording.isLive
            Button { play(place, from: place.start) } label: {
                Label(live ? "예배 실황 중"
                           : place.start > 0 ? "예배 실황 · \(YouTubeID.clockText(place.start))부터" : "예배 실황",
                      systemImage: live ? "dot.radiowaves.left.and.right" : "video")
            }
            .buttonStyle(TodayActionStyle(prominent: prominent || live))
            .contextMenu {
                if place.start > 0, !live {
                    Button { play(place, from: 0) } label: {
                        Label("방송 처음부터", systemImage: "backward.end")
                    }
                }
                if place.marked {
                    Button(role: .destructive) {
                        recordings.mark(nil, video: place.id)
                    } label: {
                        Label("찬양 시작 표시 지우기", systemImage: "flag.slash")
                    }
                }
            }
            .accessibilityLabel(live ? "예배 실황 보기"
                                     : place.placeText.map { "예배 실황, \($0) 보기" } ?? "예배 실황 보기")
            #if DEBUG
            // -uiTestWord service: the button pressed, for a simulator
            // nobody is there to tap — the player says where it begins.
            .task {
                guard DebugHarness.word == "service" else { return }
                try? await Task.sleep(for: .seconds(2))
                print("[Word] service \(place.id) from \(place.start)s marked=\(place.marked)")
                play(place, from: place.start)
            }
            #endif
        } else if let service {
            Button {
                host.play(queue: [service.playable], startIndex: 0, purpose: .word, curated: true)
            } label: {
                Label(service.isLive ? "예배 실황 중" : "예배 실황",
                      systemImage: service.isLive ? "dot.radiowaves.left.and.right" : "video")
            }
            .buttonStyle(TodayActionStyle(prominent: prominent || service.isLive))
        }
    }

    /// The recording alone: the service goes on into its sermon, so
    /// nothing is queued after it.
    private func play(_ place: ServiceRecordingPlace, from start: Int) {
        host.play(queue: [place.playable(from: start)], startIndex: 0, purpose: .word, curated: true)
    }
}

// MARK: - The week's days

/// 주일 월 화 수 목 금 토: the days of the week shown, each to press.
/// Today is marked, the day shown is filled, a day written on has a dot,
/// and a day with no reading in hand is faint.
struct WeekStrip: View {
    let days: [Date]
    let today: Date
    let selected: Date
    let hasReading: (Date) -> Bool
    let hasNote: (Date) -> Bool
    let onSelect: (Date) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let isSelected = day == selected
                let isToday = day == today
                Button { onSelect(day) } label: {
                    VStack(spacing: 2) {
                        Text(WordWeek.weekdayName(day))
                            .font(.caption2.weight(.medium))
                        Text("\(Calendar.current.component(.day, from: day))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                        Circle()
                            .fill(hasNote(day) ? (isSelected ? Color.white : Color.accentColor) : Color.clear)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.white)
                                     : hasReading(day) || isToday ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.tertiary))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? Color.accentColor : isToday ? Color.accentColor.opacity(0.14) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(spoken(day, isToday: isToday))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func spoken(_ day: Date, isToday: Bool) -> String {
        let date = day.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "ko_KR")))
        return [date, isToday ? "오늘" : nil, hasNote(day) ? "묵상 적음" : nil,
                hasReading(day) ? nil : "본문 없음"].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - A step's note

/// Under a step: what the reader wrote on it, to read and to write again
/// — or the way to write it.
struct WordNoteRow: View {
    let note: MeditationNote?
    /// 「이 말씀에서 붙든 것 적기」
    let prompt: String
    let write: () -> Void

    var body: some View {
        Divider()
        Button(action: write) {
            if let note {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "quote.opening")
                        .font(.caption)
                        .foregroundStyle(.tint)
                    Text(note.text)
                        .font(.callout)
                        .foregroundStyle(Color.primary)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "pencil")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            } else {
                Label(prompt, systemImage: "square.and.pencil")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.tint)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(note.map { "묵상: \($0.text). 고치기" } ?? prompt)
    }
}

// MARK: - 말씀 채널

/// A channel on the shelf: its newest video's picture, its name, and
/// what that video is. Small on purpose — the shelf is what one keeps
/// within reach, under the week and not instead of it (as 오늘's is).
struct WordChannelTile: View {
    let title: String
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
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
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

    private var placeholder: some View {
        Color.accentColor.opacity(0.14)
            .overlay {
                Image(systemName: "play.rectangle")
                    .font(.title3)
                    .foregroundStyle(.tint.opacity(0.8))
            }
    }
}

// MARK: - Chips

/// Where a button will be, for what is not up yet: 「설교 클립 준비 중」,
/// 「모닝워십 준비 중」. Dotted, and nothing to press — the step says what
/// is coming instead of showing an older thing in its place.
struct WaitingChip: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "clock")
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .foregroundStyle(.secondary)
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.6),
                                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .accessibilityElement(children: .combine)
    }
}

/// A channel's own picture in a button, small and round: whose video the
/// button plays. A symbol where the picture has not been read.
struct ChannelAvatar: View {
    let url: URL?
    let fallback: String

    var body: some View {
        if let url {
            CachedAsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Circle().fill(Color.secondary.opacity(0.3))
            }
            .frame(width: 20, height: 20)
            .clipShape(Circle())
        } else {
            Image(systemName: fallback)
        }
    }
}

/// The passages a step opens to read: the Sunday's may be two.
struct PassageSet: Identifiable {
    let passages: [ScriptureReference.Passage]
    var id: String { passages.map(\.id).joined(separator: "|") }
}
