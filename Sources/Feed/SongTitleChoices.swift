//
//  SongTitleChoices.swift
//  SolaPraise
//
//  The song a video is of, as a person chose or typed it — kept by the
//  part of the video the song is, so everything that reads a song out of
//  a video's title starts from it.
//
//  WHY: a title is read out of the video's own, and the reading sometimes
//  takes an album or a worship series for the song. When it is put right
//  — in 곡 제목 확인, as a playlist fills the 콘티 — the player went on
//  suggesting searches for the series. The correction is now the title
//  the player searches with, finds 악보 and 음원 by, and adds to a 콘티 as.
//
//  BY THE PART, NOT THE VIDEO (2026-11-29): a video may hold several
//  songs, each a line of its own in a 순서 with its span in the link. Kept
//  by the video alone, the name given to a medley's second song became
//  the first's too, wherever the video was met outside that 순서. YouTube
//  goes by the video; the app goes by the song.
//
//  Kept on this device. The team's own title for a video, from a 순서,
//  is the next best (TeamStore.songTitle(forVideo:)).
//
//  Tools/check-title-choices.swift holds the rule.
//

import Foundation

enum SongTitleChoices {
    private static let key = "song.titleChoices"

    /// The choices as they are kept — a title for each part named:
    /// 「id」 the whole video, 「id@297」 from 4:57 on, 「id@297-600」 to
    /// 10:00, 「id@0-297」 its first 4:57. A video's id has no 「@」 in it.
    /// Every choice made before parts were kept is of a whole video, and
    /// reads as one.
    ///
    /// A value, so a loop over videos reads the device's choices once
    /// (`read()`), not once for every video.
    struct Kept {
        private(set) var stored: [String: String]
        private var parts: [String: [Part]] = [:]

        struct Part: Equatable {
            let start: Int?
            let end: Int?
            let title: String
        }

        init(_ stored: [String: String]) {
            self.stored = stored
            for (key, title) in stored {
                guard let (video, start, end) = Self.part(of: key) else { continue }
                parts[video, default: []].append(Part(start: start, end: end, title: title))
            }
        }

        /// Every title chosen — songs this device has put a name to.
        var titles: [String] { Array(stored.values) }

        /// The name chosen for the part of the video that has this place
        /// in it — the same question a 순서's line is asked
        /// (`VideoPart.covers`): a choice for the whole video names every
        /// place in it, one for a part only its own. Of several, the one
        /// that begins here and ends where this does; else the one that
        /// began last.
        ///
        /// Nil for both is the video played whole, from its start: a name
        /// given to a song further in is not the video's.
        func title(for video: String, from start: Int? = nil, to end: Int? = nil) -> String? {
            guard let parts = parts[video] else { return nil }
            return parts.filter { YouTubeID.part(from: $0.start, to: $0.end, covers: start) }
                .max { rank($0, start, end) < rank($1, start, end) }?.title
        }

        /// The name chosen for exactly this part — a choice with a span
        /// of its own, beginning where `start` does. Nil where only the
        /// whole video has a name: that is asked for with `title(for:)`.
        func partTitle(for video: String, from start: Int?, to end: Int? = nil) -> String? {
            guard let parts = parts[video] else { return nil }
            return parts.filter { ($0.start != nil || $0.end != nil) && YouTubeID.samePart($0.start, start) }
                .max { rank($0, start, end) < rank($1, start, end) }?.title
        }

        /// The name kept for this very span — the same start and the same
        /// end, the whole video for the whole video.
        func exactTitle(for video: String, from start: Int? = nil, to end: Int? = nil) -> String? {
            same(video, start, end).first?.title
        }

        private func same(_ video: String, _ start: Int?, _ end: Int?) -> [Part] {
            let (start, end) = Self.span(start, end)
            return (parts[video] ?? [])
                .filter { YouTubeID.samePart($0.start, start) && Self.sameEnd($0.end, end) }
                .sorted { ($0.start ?? 0, $0.title) < ($1.start ?? 0, $1.title) }
        }

        /// Which of two choices that cover a place is the nearer one. The
        /// title last, so the answer is the same every time.
        private func rank(_ part: Part, _ start: Int?, _ end: Int?) -> (Int, Int, Int, String) {
            (YouTubeID.samePart(part.start, start) ? 1 : 0,
             Self.sameEnd(part.end, end) ? 1 : 0,
             part.start ?? 0,
             part.title)
        }

        /// Names a part, or — nil, or nothing but spaces — forgets its
        /// name: the reading is right again. A name already kept for the
        /// same part goes: a link's 298 and a description's 04:57 are one
        /// place, and must not be two names.
        mutating func set(_ title: String?, for video: String, from start: Int? = nil, to end: Int? = nil) {
            for part in same(video, start, end) { stored[Self.key(video, part.start, part.end)] = nil }
            let text = title?.trimmingCharacters(in: .whitespaces)
            if let text, !text.isEmpty { stored[Self.key(video, start, end)] = text }
            self = Kept(stored)
        }

        /// A line's span was changed — the whole video is now its first
        /// song, a song got its end: the name chosen for that line
        /// follows it. One left on the old span would go on naming what
        /// the line no longer is, the rest of the video with it. A name
        /// already kept for the new span stays.
        mutating func move(_ video: String, from old: (start: Int?, end: Int?), to new: (start: Int?, end: Int?)) {
            let (from, to) = (Self.span(old.start, old.end), Self.span(new.start, new.end))
            guard !(YouTubeID.samePart(from.start, to.start) && Self.sameEnd(from.end, to.end)),
                  let kept = same(video, old.start, old.end).first else { return }
            let there = exactTitle(for: video, from: new.start, to: new.end)
            stored[Self.key(video, kept.start, kept.end)] = nil
            self = Kept(stored)
            if there == nil { set(kept.title, for: video, from: new.start, to: new.end) }
        }

        // MARK: The key

        /// A span as it is kept: no start at 0:00, no end at or before
        /// the start — as the link itself is written (YouTubeID.watchURL).
        static func span(_ start: Int?, _ end: Int?) -> (start: Int?, end: Int?) {
            let start = start.flatMap { $0 > 0 ? $0 : nil }
            return (start, end.flatMap { $0 > (start ?? 0) ? $0 : nil })
        }

        static func sameEnd(_ a: Int?, _ b: Int?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case (let a?, let b?): return abs(a - b) <= YouTubeID.partSlack
            default: return false
            }
        }

        static func key(_ video: String, _ start: Int?, _ end: Int?) -> String {
            let (start, end) = span(start, end)
            switch (start, end) {
            case (nil, nil): return video
            case (let start?, nil): return "\(video)@\(start)"
            case (let start, let end?): return "\(video)@\(start ?? 0)-\(end)"
            }
        }

        /// Nil for a key that is not one of these: it names nothing.
        static func part(of key: String) -> (video: String, start: Int?, end: Int?)? {
            guard let at = key.firstIndex(of: "@") else { return key.isEmpty ? nil : (key, nil, nil) }
            let video = String(key[..<at])
            let numbers = key[key.index(after: at)...].split(separator: "-", omittingEmptySubsequences: false)
            guard !video.isEmpty, (1...2).contains(numbers.count), let start = Int(numbers[0]), start >= 0 else { return nil }
            guard numbers.count == 2 else { return (video, span(start, nil).start, nil) }
            guard let end = Int(numbers[1]), end > start else { return nil }
            return (video, span(start, end).start, end)
        }
    }

    /// The device's choices, read once.
    static func read() -> Kept {
        Kept((UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:])
    }

    private static func write(_ kept: Kept) {
        UserDefaults.standard.set(kept.stored, forKey: key)
    }

    /// One video's name. In a loop over videos, `read()` once instead.
    static func title(for videoId: String, from start: Int? = nil, to end: Int? = nil) -> String? {
        read().title(for: videoId, from: start, to: end)
    }

    static func partTitle(for videoId: String, from start: Int?, to end: Int? = nil) -> String? {
        read().partTitle(for: videoId, from: start, to: end)
    }

    /// Every title chosen here — songs this device has put a name to.
    static var all: [String] { read().titles }

    /// Nil forgets the choice: the reading is right again.
    static func set(_ title: String?, for videoId: String, from start: Int? = nil, to end: Int? = nil) {
        var kept = read()
        kept.set(title, for: videoId, from: start, to: end)
        write(kept)
    }

    static func move(_ videoId: String, from old: (start: Int?, end: Int?), to new: (start: Int?, end: Int?)) {
        var kept = read()
        let before = kept.stored
        kept.move(videoId, from: old, to: new)
        if kept.stored != before { write(kept) }
    }
}
