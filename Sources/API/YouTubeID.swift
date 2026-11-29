//
//  YouTubeID.swift
//  SolaPraise
//
//  Video-ID parsing ported verbatim from
//  PraiseTheLord/Sources/YouTubePlayerView.swift, extended with channel-URL
//  parsing so Settings can accept a pasted channel link or @handle.
//

import Foundation

enum YouTubeID {

    // MARK: - Video IDs

    /// Extracts the 11-char video ID from a variety of YouTube URL formats:
    ///   https://www.youtube.com/watch?v=XXXX
    ///   https://youtu.be/XXXX
    ///   https://www.youtube.com/embed/XXXX
    ///   https://www.youtube.com/shorts/XXXX
    ///   https://m.youtube.com/watch?v=XXXX
    /// A bare 11-character ID is also accepted and returned as-is.
    static func parse(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Already a bare ID?
        if isBareVideoID(trimmed) { return trimmed }

        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased() else { return nil }

        if host.contains("youtu.be") {
            return url.pathComponents.dropFirst().first
        }
        if host.contains("youtube.com") {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let v = comps.queryItems?.first(where: { $0.name == "v" })?.value {
                return v
            }
            // /embed/XXX, /shorts/XXX, /live/XXX
            let segs = url.pathComponents
            if let idx = segs.firstIndex(where: { $0 == "embed" || $0 == "shorts" || $0 == "live" }),
               idx + 1 < segs.count {
                return segs[idx + 1]
            }
        }
        return nil
    }

    private static func isBareVideoID(_ s: String) -> Bool {
        s.count == 11 && s.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_"
        }
    }

    // MARK: - Playlist IDs

    /// Extracts a playlist ID from a `?list=` URL, or accepts a bare ID.
    static func parsePlaylist(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("PL") || trimmed.hasPrefix("UU") || trimmed.hasPrefix("LL") {
            if !trimmed.contains("/") { return trimmed }
        }
        guard let url = URL(string: trimmed),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return comps.queryItems?.first(where: { $0.name == "list" })?.value
    }

    /// True when a pasted playlist link is a collaboration invite.
    ///
    /// YouTube marks those with a `jct` token. The token is the invite — it
    /// is what lets the person opening it join as a collaborator — so a link
    /// carrying one is worth keeping whole rather than reducing to an id.
    static func isCollaborationInvite(_ raw: String) -> Bool {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return false }
        return comps.queryItems?.contains { $0.name == "jct" } ?? false
    }

    // MARK: - Channel references

    /// What a pasted channel string resolved to. A `.handle` still needs one
    /// `channels.list?forHandle=` call (1 unit) to become a UC… id; a
    /// `.channelId` is usable immediately and costs nothing.
    enum ChannelRef: Equatable {
        case channelId(String)   // UC…
        case handle(String)      // without the leading "@"
        case username(String)    // legacy /user/NAME
    }

    /// Parses a channel URL or handle:
    ///   https://www.youtube.com/channel/UCxxxx  → .channelId
    ///   https://www.youtube.com/@handle         → .handle
    ///   https://www.youtube.com/c/CustomName    → .handle (best effort)
    ///   https://www.youtube.com/user/LegacyName → .username
    ///   @handle  /  UCxxxx                      → bare forms
    static func parseChannel(_ raw: String) -> ChannelRef? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Bare forms first.
        if trimmed.hasPrefix("@") {
            return .handle(String(trimmed.dropFirst()))
        }
        if trimmed.hasPrefix("UC"), trimmed.count == 24, !trimmed.contains("/") {
            return .channelId(trimmed)
        }

        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased(),
              host.contains("youtube.com") else { return nil }

        let segs = url.pathComponents.filter { $0 != "/" }
        guard let first = segs.first else { return nil }

        if first == "channel", segs.count > 1 {
            return .channelId(segs[1])
        }
        if first.hasPrefix("@") {
            return .handle(String(first.dropFirst()))
        }
        if first == "c", segs.count > 1 {
            return .handle(segs[1])
        }
        if first == "user", segs.count > 1 {
            return .username(segs[1])
        }
        return nil
    }

    // MARK: - Convenience URLs

    static func watchURL(_ videoId: String) -> URL? {
        URL(string: "https://www.youtube.com/watch?v=\(videoId)")
    }

    /// The link with where to begin in it — `…&t=298s` — when there is a
    /// place to begin; else the plain one.
    static func watchURL(_ videoId: String, start: Int?) -> URL? {
        guard let start, start > 0 else { return watchURL(videoId) }
        return URL(string: "https://www.youtube.com/watch?v=\(videoId)&t=\(start)s")
    }

    // MARK: - Where a link begins

    /// Where a link says to begin, in seconds — the `t` a link shared from
    /// part-way through a video carries: `t=298`, `t=298s`, `t=4m58s`,
    /// `t=1h2m3s`, `start=298`, in the query or after `#`. Nil for a link
    /// that names no time, or the very start.
    ///
    /// WHY: a song recommended for a service often comes as a link into
    /// the middle of a long recording — 「여기 후렴의 분위기로」 — and the
    /// link in the 순서 kept the video and lost the place (user,
    /// 2026-11-28). The place stays in the link, on the sheet, so a link
    /// pasted into the sheet by hand begins there too.
    static func start(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().contains("youtu"), let comps = URLComponents(string: trimmed) else { return nil }
        var items = comps.queryItems ?? []
        if let fragment = comps.fragment, let more = URLComponents(string: "?" + fragment)?.queryItems {
            items += more
        }
        guard let value = items.first(where: { $0.name == "t" || $0.name == "start" })?.value,
              let seconds = clock(value), seconds > 0 else { return nil }
        return seconds
    }

    /// 「298」, 「298s」, 「4m58s」, 「1h2m3s」 in seconds; nil for anything else.
    static func clock(_ value: String) -> Int? {
        var total = 0, digits = "", sawUnit = false
        for character in value.lowercased() {
            if character.isASCII, character.isNumber {
                digits.append(character)
                continue
            }
            guard let number = Int(digits) else { return nil }
            switch character {
            case "h": total += number * 3600
            case "m": total += number * 60
            case "s": total += number
            default: return nil
            }
            digits = ""
            sawUnit = true
        }
        if !digits.isEmpty {
            // Digits with no unit are seconds — the whole value, or its tail.
            guard let number = Int(digits) else { return nil }
            total += number
        } else if !sawUnit {
            return nil
        }
        return total
    }

    /// 「4:58」, 「1:02:03」 — a place in a video, as a person reads it.
    static func clockText(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        let tail = (s < 10 ? "0" : "") + String(s)
        return h > 0 ? "\(h):\(m < 10 ? "0" : "")\(m):\(tail)" : "\(m):\(tail)"
    }

    static func playlistURL(_ playlistId: String) -> URL? {
        URL(string: "https://www.youtube.com/playlist?list=\(playlistId)")
    }

    /// Zero-quota uploads feed for a channel.
    static func rssFeedURL(channelId: String) -> URL? {
        URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelId)")
    }
}
