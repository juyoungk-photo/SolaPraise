//
//  FormSuggestion.swift
//  SolaPraise
//
//  A 진행 suggested from a recording — 「I V1 C V2 C IT V3 C O」 — for the
//  leader to correct in 곡 정보, never written by itself.
//
//  HOW: the song is cut into its parts — where Music Understanding hears
//  the sections begin (iOS 27), or every eight bars without it. A part no
//  one sings in is an intro, an interlude or an outro by where it falls.
//  The sung parts are compared by their chords, beat by beat, and parts
//  that play the same progression are one part of the song. Then the
//  names, the way a band would give them: the first sung part is the
//  verse; the part that comes back most after it is the chorus; one that
//  is heard once, late, is the bridge; one that always sits between verse
//  and chorus is the pre-chorus. Verses are numbered as they come.
//
//  It is a guess about form from harmony and voice, and says so: a hymn
//  whose chorus has the verse's chords reads as verses only. The leader
//  knows the song; the suggestion saves the typing.
//
//  Pure, so it runs in the bench on recorded songs and in a check on
//  made-up ones (Tools/check-form-suggestion.swift).
//

import Foundation

enum FormSuggestion {

    /// One part as suggested, with where it is in the recording.
    struct Part: Equatable {
        var name: String            // 「V1」, 「C」, 「IT」 …
        var range: ClosedRange<TimeInterval>
        /// Which progression it plays: parts with the same group sound the
        /// same. -1 for a part no one sings in.
        var group: Int
    }

    /// The suggestion: parts in order. `form` is what 곡 정보 takes.
    struct Suggestion: Equatable {
        var parts: [Part]
        var form: SongForm { SongForm(parts: parts.map(\.name)) }
    }

    struct Tuning {
        /// Share of a part sung for it to count as sung.
        var sungShare = 0.35
        /// Share of beats on the same chord for two parts to be one. A
        /// verse and its chorus share much of their harmony — in a hymn
        /// 75% of beats — while a part and its repeat share 88–100%
        /// (Tools/bench-chord-audio.swift --form, six recorded songs).
        var sameShare = 0.8
        /// Parts shorter than this many bars join the part before.
        var minimumBars = 2.0
        /// Bars a part spans when there are no sections to go by.
        var barsPerPart = 8
    }

    /// - Parameters:
    ///   - chords: the recording's chords, a new entry where the chord changes.
    ///   - bars: bar lines, in seconds.
    ///   - sections: where the parts are, when known (Music Understanding).
    ///   - vocals: when someone is singing; empty means unknown, and every
    ///     part is taken as sung.
    static func suggest(chords: [SessionChord],
                        bars: [TimeInterval],
                        duration: TimeInterval,
                        sections: [ClosedRange<TimeInterval>],
                        vocals: [ClosedRange<TimeInterval>],
                        tuning: Tuning = Tuning()) -> Suggestion? {
        guard !chords.isEmpty, bars.count >= 4 else { return nil }
        let barLength = median(zip(bars.dropFirst(), bars).map { $0 - $1 }) ?? 2
        var ranges = sections.isEmpty
            ? phrases(bars: bars, duration: duration, every: tuning.barsPerPart)
            : sections.map { snap($0, to: bars) }
        ranges = merged(ranges, shorterThan: barLength * tuning.minimumBars)
        guard !ranges.isEmpty else { return nil }

        // Sung or not.
        let sung = ranges.map { range -> Bool in
            guard !vocals.isEmpty else { return true }
            return overlap(range, vocals) / (range.upperBound - range.lowerBound) >= tuning.sungShare
        }

        // Group the sung parts by their chords.
        let beat = barLength / 4
        let profiles = ranges.map { profile(of: $0, chords: chords, step: beat) }
        var group = [Int](repeating: -1, count: ranges.count)
        var representatives: [Int] = []
        for i in ranges.indices where sung[i] {
            // The closest group, not the first close enough: a chorus is
            // like the verse too, and more like the chorus.
            let scored = representatives.map { (index: $0, score: similarity(profiles[$0], profiles[i])) }
            if let match = scored.max(by: { $0.score < $1.score }), match.score >= tuning.sameShare {
                group[i] = group[match.index]
            } else {
                group[i] = representatives.count
                representatives.append(i)
            }
        }

        #if DEBUG
        if ProcessInfo.processInfo.environment["FORM_DEBUG"] != nil {
            for i in ranges.indices {
                let row = ranges.indices.map { j in sung[i] && sung[j] ? String(format: "%3.0f", similarity(profiles[i], profiles[j]) * 100) : "  ." }
                print(String(format: "    %5.0f-%-5.0f %@ g%-2d ", ranges[i].lowerBound, ranges[i].upperBound, sung[i] ? "♪" : " ", group[i]) + row.joined(separator: " "))
            }
        }
        #endif
        let names = name(groups: group)
        var verse = 0
        var parts: [Part] = []
        for i in ranges.indices {
            var name: String
            if group[i] < 0 {
                let before = group[..<i].contains { $0 >= 0 }
                let after = group[(i + 1)...].contains { $0 >= 0 }
                name = !before ? "I" : !after ? "O" : "IT"
                // An intro, an interlude or an outro is one, however many
                // sections it was heard as.
                if parts.last?.name == name {
                    parts[parts.count - 1].range = parts[parts.count - 1].range.lowerBound...ranges[i].upperBound
                    continue
                }
            } else {
                name = names[group[i]] ?? "V"
                if name == "V" {
                    verse += 1
                    name = "V\(min(verse, 9))"
                }
            }
            parts.append(Part(name: name, range: ranges[i], group: group[i]))
        }
        return parts.isEmpty ? nil : Suggestion(parts: parts)
    }

    // MARK: - Names

    /// Verse, chorus, bridge and pre-chorus for each group of sung parts.
    ///
    /// The first sung part is the verse. The chorus is what comes back
    /// most of the rest (on a tie, the one heard first). A part that sits
    /// between a verse and the chorus each time is the pre-chorus. A part
    /// heard once is the bridge; one that comes back but is none of those
    /// is called a verse too — 「V」 is the part a leader renumbers, and
    /// a wrong 「B」 on a part sung three times misleads more.
    static func name(groups: [Int]) -> [Int: String] {
        let sung = groups.filter { $0 >= 0 }
        guard let first = sung.first else { return [:] }
        var count: [Int: Int] = [:]
        for g in sung { count[g, default: 0] += 1 }
        var names: [Int: String] = [first: "V"]

        let others = Set(sung).subtracting([first])
        let chorus = others.max { a, b in
            count[a]! != count[b]! ? count[a]! < count[b]!
                : sung.firstIndex(of: a)! > sung.firstIndex(of: b)!
        }
        if let chorus { names[chorus] = "C" }

        for g in others where g != chorus {
            let at = sung.indices.filter { sung[$0] == g }
            let between = at.allSatisfy { i in
                i > 0 && i + 1 < sung.count && names[sung[i - 1]] == "V" && sung[i + 1] == chorus
            }
            names[g] = between ? "PC" : count[g]! == 1 ? "B" : "V"
        }
        return names
    }

    // MARK: - Pieces

    /// What chord sounds on each beat of a part, as root and minor-ness.
    static func profile(of range: ClosedRange<TimeInterval>, chords: [SessionChord],
                        step: TimeInterval) -> [Int] {
        guard step > 0 else { return [] }
        var out: [Int] = []
        var index = 0
        var time = range.lowerBound + step / 2
        while time < range.upperBound {
            while index + 1 < chords.count, chords[index + 1].timestamp <= time { index += 1 }
            let chord = chords[index].asChord
            let minor = [.minor, .minor7, .minor9, .minor6, .diminished].contains(chord.quality)
            out.append(chords[index].timestamp <= time ? chord.root * 2 + (minor ? 1 : 0) : -1)
            time += step
        }
        return out
    }

    /// Share of beats on the same chord, over the shorter part, the
    /// shorter slid along the longer to its best place: a part heard a
    /// bar late, or a chorus with a tag, is still that part.
    static func similarity(_ a: [Int], _ b: [Int]) -> Double {
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        guard !short.isEmpty else { return 0 }
        // Parts of very different lengths are different parts.
        guard Double(short.count) >= Double(long.count) * 0.6 else { return 0 }
        var best = 0.0
        for offset in 0 ... (long.count - short.count) {
            var same = 0
            for i in short.indices where short[i] >= 0 && short[i] == long[i + offset] { same += 1 }
            best = max(best, Double(same) / Double(short.count))
        }
        return best
    }

    static func phrases(bars: [TimeInterval], duration: TimeInterval, every: Int) -> [ClosedRange<TimeInterval>] {
        var out: [ClosedRange<TimeInterval>] = []
        if let first = bars.first, first > 0.5 { out.append(0...first) }
        var i = 0
        while i < bars.count {
            let end = i + every < bars.count ? bars[i + every] : duration
            if end > bars[i] { out.append(bars[i]...end) }
            i += every
        }
        return out
    }

    /// A section's ends moved to the nearest bar lines.
    static func snap(_ range: ClosedRange<TimeInterval>, to bars: [TimeInterval]) -> ClosedRange<TimeInterval> {
        func nearest(_ t: TimeInterval) -> TimeInterval {
            bars.min { abs($0 - t) < abs($1 - t) }.map { abs($0 - t) < 1.5 ? $0 : t } ?? t
        }
        let start = nearest(range.lowerBound), end = nearest(range.upperBound)
        return end > start ? start...end : range
    }

    static func merged(_ ranges: [ClosedRange<TimeInterval>], shorterThan minimum: TimeInterval) -> [ClosedRange<TimeInterval>] {
        var out: [ClosedRange<TimeInterval>] = []
        for range in ranges {
            if let last = out.last, range.upperBound - range.lowerBound < minimum {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else if let last = out.last, last.upperBound - last.lowerBound < minimum, out.count == 1 {
                out[0] = last.lowerBound...range.upperBound
            } else {
                out.append(range)
            }
        }
        return out
    }

    static func overlap(_ range: ClosedRange<TimeInterval>, _ others: [ClosedRange<TimeInterval>]) -> TimeInterval {
        others.reduce(0) { total, other in
            total + max(0, min(range.upperBound, other.upperBound) - max(range.lowerBound, other.lowerBound))
        }
    }

    static func median(_ values: [TimeInterval]) -> TimeInterval? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }
}
