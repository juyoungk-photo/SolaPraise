//
//  StandPlayerBar.swift
//  SolaPraise
//
//  The chart's own song, under the chart: play it, see how far it has
//  got, drag to any minute and second, and jump to places marked.
//
//  WHY: the stand's player row worked whatever happened to be playing —
//  another song, a sermon — not the song on the stand. Practising a chart
//  means its recording: the bridge again, the key change again. A place
//  marked once (책갈피) is a tap away from then on, on this device.
//
//  Same on both devices: one thin line, no thumbnail — ten seconds back,
//  play, ten seconds on, where it is, the bar, its length, 책갈피.
//
//  THE SONG, NOT THE VIDEO (2026-11-29): where the song is a part of its
//  video — a line of the 순서 with a span in its link, the second song of
//  a medley — the bar is that part: it plays from the song's start, stops
//  at its end, and runs from the one to the other. Played from the
//  video's start, the chart of the second song had the first song under
//  it. Times are the video's, as the player and the 순서 say them
//  (「4:57부터」), and so the 책갈피 are the same in both.
//
//  The video itself plays in the system's floating PiP window, over the
//  chart, where it can be pushed aside: the stand covers the app's player.
//

import SwiftUI

struct StandPlayerBar: View {
    let item: ScoreStandItem
    @EnvironmentObject private var host: PlayerHost
    @EnvironmentObject private var team: TeamStore

    /// The song's recording: the video it was opened from, else the
    /// 순서's — and the part of it the song is, where its line says.
    @State private var song: PlayableVideo?
    /// Where the finger has the bar, while it drags.
    @State private var scrub: Double?
    @State private var marks: [SongBookmarks.Mark] = []

    var body: some View {
        Group {
            if let song {
                // The player says where it is without publishing it: looked
                // at twice a second while the bar is up.
                HStack(spacing: 10) {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        row(song)
                    }
                    // Outside the half-second redraw: a menu redrawn under
                    // the finger closed before it opened.
                    bookmarkMenu(song, playing: isThis(song))
                }
                .font(.caption)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            } else {
                // Something for the lookup below to run on: an empty view
                // runs no tasks.
                Color.clear.frame(height: 0)
            }
        }
        .task(id: item.id) {
            song = Self.recording(of: item, team: team, playing: host.current)
            marks = (song?.id).map(SongBookmarks.load) ?? []
            #if DEBUG
            if DebugHarness.openStand {
                print("[Harness] stand 「\(item.song)」 plays \(song.map { "\($0.id) \($0.start ?? 0)s to \($0.end.map(String.init) ?? "the end")" } ?? "nothing")")
            }
            // -uiTestStandSong N: play pressed, and where it then is.
            if DebugHarness.standSong != nil, let song {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                playPause(song)
                for _ in 0..<3 {
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled else { return }
                    print("[Harness] stand 「\(item.song)」 at \(Int(host.coordinator.currentTime))s, \(host.coordinator.state), this song \(isThis(song))")
                }
            }
            #endif
        }
    }

    /// The song's recording and the part of it the song is.
    ///
    /// The 순서's line for the song says both — of the video the chart
    /// was opened from, when it was opened from one. A chart opened from
    /// a video the 순서 does not have plays that video: the part of it
    /// being played, when it is the one playing.
    static func recording(of item: ScoreStandItem, team: TeamStore, playing: PlayableVideo?) -> PlayableVideo? {
        if let line = team.songLine(forSong: item.song, on: item.attachment.date, video: item.videoId),
           let video = line.videoId {
            return PlayableVideo(id: video, title: item.song, start: line.startSeconds, end: line.endSeconds)
        }
        guard let video = item.videoId else { return nil }
        let same = playing?.id == video ? playing : nil
        return PlayableVideo(id: video, title: item.song, start: same?.start, end: same?.end)
    }

    /// Where the song begins and stops in its video, in seconds: its own
    /// marks, else the video's start and — once it plays — its length.
    private func span(of song: PlayableVideo, duration: Double) -> (from: Double, to: Double) {
        let from = Double(song.start ?? 0)
        let to = song.end.map(Double.init) ?? duration
        return (from, to > from ? to : from)
    }

    private func row(_ song: PlayableVideo) -> some View {
        let player = host.coordinator
        let playing = isThis(song)
        let (from, to) = span(of: song, duration: playing ? player.duration : 0)
        let now = min(max(scrub ?? (playing ? player.currentTime : from), from), max(to, from))
        return HStack(spacing: 6) {
            // Ten seconds back and on, either side of play: a bar missed,
            // heard again, without aiming for it on the bar. Back stops
            // at the song's start: before it is another song.
            Button {
                if player.currentTime - 10 < from { player.seek(to: from) } else { player.skip(forward: false) }
            } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 30, height: 30)
            }
            .disabled(!playing)
            .accessibilityLabel("10초 뒤로")
            Button { playPause(song) } label: {
                Image(systemName: playing && player.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel(playing && player.state == .playing ? "일시정지" : "이 곡 재생")
            Button { player.skip(forward: true) } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 30, height: 30)
            }
            .disabled(!playing)
            .accessibilityLabel("10초 앞으로")

            Text(Self.clock(now))
                .monospacedDigit()
                .frame(minWidth: 36, alignment: .trailing)
            Slider(value: Binding(get: { now }, set: { scrub = $0 }),
                   in: from...max(to, from + 1)) { editing in
                guard !editing, let target = scrub else { return }
                player.seek(to: target)
                scrub = nil
            }
            .tint(.white.opacity(0.8))
            .overlay { markTicks(from: from, to: to) }
            .disabled(!playing || to <= from)
            .accessibilityLabel("재생 위치")
            // Where the song stops; not yet known for one that runs to
            // the end of a video that has not begun.
            Text(to > from || from == 0 ? Self.clock(to) : "–:––")
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
                .frame(minWidth: 36, alignment: .leading)
        }
    }

    /// The marked places along the bar, each in its colour — those in
    /// the song. Only shown: a mark that took taps sat over the bar's
    /// thumb and stopped the drag.
    private func markTicks(from: Double, to: Double) -> some View {
        GeometryReader { geo in
            if to > from {
                ForEach(marks.filter { $0.time >= from && $0.time <= to }) { mark in
                    Capsule()
                        .fill(mark.color)
                        .frame(width: 3, height: 14)
                        .position(x: 8 + (geo.size.width - 16) * (mark.time - from) / (to - from), y: geo.size.height / 2)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func bookmarkMenu(_ song: PlayableVideo, playing: Bool) -> some View {
        // The song's own marks: another song of the same video has its.
        let from = Double(song.start ?? 0), to = song.end.map(Double.init)
        return SongBookmarkMenu(videoId: song.id, marks: $marks, canMark: playing,
                                shows: { time in time >= from && (to.map { time <= $0 } ?? true) },
                                now: { host.coordinator.currentTime },
                                jump: { jump(to: $0, in: song) }) { hasMarks in
            Image(systemName: hasMarks ? "bookmark.fill" : "bookmark")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 30, height: 30)
        }
    }

    /// Whether what plays is this song: its video, at this part of it —
    /// a medley's first song playing is not its second (`YouTubeID.part`).
    private func isThis(_ song: PlayableVideo) -> Bool {
        guard host.mode != .closed, host.queue.indices.contains(host.index) else { return false }
        let playing = host.queue[host.index]
        return playing.id == song.id && YouTubeID.part(from: song.start, to: song.end, covers: playing.start)
    }

    /// This song: paused or played; another playing: this one instead —
    /// from where the song begins. Another part of the video already
    /// playing is moved to, not loaded again (PlayerCoordinator.load).
    private func playPause(_ song: PlayableVideo) {
        if isThis(song) {
            host.coordinator.togglePlay()
        } else {
            host.playInPictureInPicture(queue: [song], purpose: .worship)
        }
    }

    private func jump(to mark: Double, in song: PlayableVideo) {
        if isThis(song) {
            host.coordinator.seek(to: mark)
        } else {
            host.playInPictureInPicture(queue: [song], purpose: .worship)
            // Once the video has loaded enough to seek in.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                host.coordinator.seek(to: mark)
            }
        }
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// 책갈피: mark where the song is now, go to a mark, take one off — the
/// same menu under the chart and in the player, the same marks in both.
struct SongBookmarkMenu<Face: View>: View {
    let videoId: String
    @Binding var marks: [SongBookmarks.Mark]
    /// The song is playing here, so there is a place to mark.
    let canMark: Bool
    /// Which marks are listed: under a chart, those in its song's part
    /// of the video. All of them in the player.
    var shows: (Double) -> Bool = { _ in true }
    let now: () -> Double
    let jump: (Double) -> Void
    @ViewBuilder let face: (_ hasMarks: Bool) -> Face

    var body: some View {
        Menu {
            Button {
                marks = SongBookmarks.add(now(), to: videoId)
            } label: {
                Label("지금 위치에 책갈피", systemImage: "bookmark")
            }
            .disabled(!canMark)
            let shown = marks.filter { shows($0.time) }
            if !shown.isEmpty {
                Section("가기") {
                    ForEach(shown) { mark in
                        Button("\(mark.dot)  \(StandPlayerBar.clock(mark.time))") { jump(mark.time) }
                    }
                }
                Menu("책갈피 지우기") {
                    ForEach(shown) { mark in
                        Button("\(mark.dot)  \(StandPlayerBar.clock(mark.time))", role: .destructive) {
                            marks = SongBookmarks.remove(mark, from: videoId)
                        }
                    }
                }
            }
        } label: {
            face(marks.contains { shows($0.time) })
        }
        .menuOrder(.fixed)
        .accessibilityLabel("책갈피")
    }
}

/// Places marked in a song's recording, by video, on this device — each
/// in a colour of its own, so the bridge and the key change are told apart
/// on the bar at a glance.
enum SongBookmarks {
    struct Mark: Identifiable, Equatable {
        let time: Double
        let hue: Int
        var id: Double { time }
        var color: Color { SongBookmarks.palette[hue % SongBookmarks.palette.count] }
        /// The same colour where a menu draws its icons in one: a dot in the text.
        var dot: String { SongBookmarks.dots[hue % SongBookmarks.dots.count] }
    }

    static let palette: [Color] = [.orange, .blue, .green, .red, .yellow, .purple]
    static let dots = ["🟠", "🔵", "🟢", "🔴", "🟡", "🟣"]
    private static let key = "stand.bookmarks.v2"

    private static var all: [String: [[Double]]] {
        get { (UserDefaults.standard.dictionary(forKey: key) as? [String: [[Double]]]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func load(_ videoId: String) -> [Mark] {
        (all[videoId] ?? []).compactMap { pair in
            pair.count == 2 ? Mark(time: pair[0], hue: Int(pair[1])) : nil
        }
    }

    private static func save(_ marks: [Mark], for videoId: String) {
        all[videoId] = marks.isEmpty ? nil : marks.map { [$0.time, Double($0.hue)] }
    }

    /// Kept in order of time; one within two seconds of another is the same
    /// place. A new mark takes the next colour not in use.
    static func add(_ seconds: Double, to videoId: String) -> [Mark] {
        var marks = load(videoId)
        guard !marks.contains(where: { abs($0.time - seconds) < 2 }) else { return marks }
        let used = Set(marks.map(\.hue))
        let hue = (0..<palette.count).first { !used.contains($0) } ?? marks.count
        marks.append(Mark(time: seconds.rounded(), hue: hue))
        marks.sort { $0.time < $1.time }
        save(marks, for: videoId)
        return marks
    }

    static func remove(_ mark: Mark, from videoId: String) -> [Mark] {
        let marks = load(videoId).filter { $0 != mark }
        save(marks, for: videoId)
        return marks
    }
}
