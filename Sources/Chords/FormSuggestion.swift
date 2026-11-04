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

    // MARK: - Guided by the chart

    /// A part of the song as its chart prints it: its mark and its chords
    /// in order — 「Verse」 D G D A …, 「후렴」 Bm Em A D ….
    struct ChartSection: Equatable {
        var label: String
        var chords: [Chord]
    }

    /// The 진행 letter for a chart's mark: 「1절」 V1, 「Verse 2」 V2,
    /// 「후렴」 and 「Chorus」 C, 「Bridge」 B. The letters a Korean chart
    /// prints alone — A, B, C — are verse, chorus and bridge, in that
    /// order, as 「A 1」, 「B 2」. Nil for a mark that is none of these.
    static func part(forLabel label: String) -> String? {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        if let letter = trimmed.first, "ABC".contains(letter),
           trimmed.dropFirst().allSatisfy({ $0.isWhitespace || $0.isNumber }) {
            return ["A": "V", "B": "C", "C": "B"][String(letter)]
        }
        guard let parsed = SongForm.parse(trimmed), parsed.parts.count == 1 else { return nil }
        return parsed.parts[0]
    }

    /// The recording followed through its chart, as a player follows a
    /// page: within a section, chord after chord; at a section's end, to
    /// the start of any section — the chorus again, the next verse, the
    /// bridge. Where it changed section is where a part begins, and the
    /// chart's own mark names it: no guessing which repeated part is the
    /// chorus, and a hymn's verse and refrain on the same three chords are
    /// told apart by their order.
    ///
    /// Followed on each beat's sound (its chroma), not on the chords the
    /// file analysis settled on: those are smoothed for a readable chart,
    /// and a hymn's passing Bm and F# — what tells its verse from its
    /// refrain — are smoothed away (the recorded 찬송가 50장 read D A G
    /// only).
    ///
    /// Parts no one sings in (when the voice is known) are I, IT or O by
    /// where they fall. Verses are numbered as they come, since a hymn's
    /// verses share their chords. Nil when the chart has no marked
    /// sections, or the recording does not follow it.
    ///
    /// With `sections` (Music Understanding's), the parts are those
    /// sections — their edges are surer than where the path changed — each
    /// named by the chart section most of its beats were followed in; two
    /// sections in a row inside one pass through a chart section are one
    /// part.
    static func follow(beats: [BeatChords.Beat],
                       duration: TimeInterval,
                       sections: [ClosedRange<TimeInterval>] = [],
                       vocals: [ClosedRange<TimeInterval>],
                       chart: [ChartSection],
                       tuning: Tuning = Tuning()) -> Suggestion? {
        struct Printed { let letter: String; let chords: [Chord] }
        let printed = chart.compactMap { section -> Printed? in
            guard let letter = part(forLabel: section.label) else { return nil }
            var chords: [Chord] = []
            for chord in section.chords where chords.last.map(family) != family(chord) { chords.append(chord) }
            return chords.isEmpty ? nil : Printed(letter: letter, chords: chords)
        }
        let heard = beats.filter { $0.chroma.contains { $0 > 0 } }
        guard !printed.isEmpty, heard.count >= 8 else { return nil }
        var states: [(section: Int, position: Int, last: Bool, chord: Chord)] = []
        for (s, section) in printed.enumerated() {
            for (p, chord) in section.chords.enumerated() {
                states.append((s, p, p == section.chords.count - 1, chord))
            }
        }
        let normalised = heard.map { beat -> [Double] in
            let norm = sqrt(beat.chroma.reduce(0) { $0 + Double($1 * $1) })
            return beat.chroma.map { Double($0) / max(norm, 1e-9) }
        }

        // Costs per beat, in units of template fit (0 perfect, 1 nothing
        // alike): moving on is nearly free, skipping a printed chord costs
        // half a beat heard wrong, leaving a section anywhere but its end
        // a beat and a half.
        let advance = 0.05, skip = 0.5, nextSection = 0.1, breakOff = 1.5

        func align(shift: Int) -> (cost: Double, path: [Int]) {
            let templates = states.map { BeatChords.template(for: $0.chord.transposed(by: shift)) }
            let n = heard.count, m = states.count
            func emit(_ k: Int, _ j: Int) -> Double {
                var dot = 0.0
                for i in 0..<12 { dot += normalised[k][i] * templates[j][i] }
                return 1 - dot
            }
            var cost = (0..<m).map { emit(0, $0) + (states[$0].position == 0 ? 0 : skip) }
            var back: [[Int32]] = []
            back.reserveCapacity(n)
            back.append(Array(repeating: -1, count: m))
            for k in 1..<n {
                var bestEnd = Double.infinity, bestEndFrom = 0, bestAny = Double.infinity, bestAnyFrom = 0
                for j in 0..<m {
                    if states[j].last, cost[j] < bestEnd { bestEnd = cost[j]; bestEndFrom = j }
                    if cost[j] < bestAny { bestAny = cost[j]; bestAnyFrom = j }
                }
                var next = [Double](repeating: 0, count: m)
                var from = [Int32](repeating: 0, count: m)
                for j in 0..<m {
                    var best = cost[j], source = j                      // the chord holds
                    if j > 0, states[j - 1].section == states[j].section, cost[j - 1] + advance < best {
                        best = cost[j - 1] + advance; source = j - 1
                    }
                    if j > 1, states[j - 2].section == states[j].section, cost[j - 2] + skip < best {
                        best = cost[j - 2] + skip; source = j - 2
                    }
                    if states[j].position == 0 {
                        if bestEnd + nextSection < best { best = bestEnd + nextSection; source = bestEndFrom }
                        if bestAny + breakOff < best { best = bestAny + breakOff; source = bestAnyFrom }
                    }
                    next[j] = best + emit(k, j)
                    from[j] = Int32(source)
                }
                cost = next
                back.append(from)
            }
            var j = (0..<m).min { cost[$0] < cost[$1] }!
            let total = cost[j]
            var path = [Int](repeating: 0, count: n)
            for k in stride(from: n - 1, through: 0, by: -1) {
                path[k] = j
                if k > 0 { j = Int(back[k][j]) }
            }
            return (total, path)
        }
        let (cost, path) = (0..<12).map { align(shift: $0) }.min { $0.cost < $1.cost }!
        // Followed at all: the beats fit the page better than chance.
        guard cost / Double(heard.count) < 0.5 else { return nil }

        // Instances: a new one wherever the path enters a section afresh.
        var instances: [(section: Int, range: ClosedRange<TimeInterval>)] = []
        for k in heard.indices {
            let state = states[path[k]]
            let end = k + 1 < heard.count ? heard[k + 1].time : duration
            let entered = k == 0 || {
                let before = states[path[k - 1]]
                return before.section != state.section || state.position < before.position
            }()
            if entered {
                instances.append((state.section, heard[k].time...max(end, heard[k].time + 0.01)))
            } else {
                instances[instances.count - 1].range = instances[instances.count - 1].range.lowerBound...end
            }
        }

        #if DEBUG
        if ProcessInfo.processInfo.environment["FORM_DEBUG"] != nil {
            print("    path: " + instances.map { "\(printed[$0.section].letter)@\(Int($0.range.lowerBound))-\(Int($0.range.upperBound))" }.joined(separator: " "))
        }
        #endif
        // On Music Understanding's sections: each the chart section most of
        // its beats were in, and which pass through it.
        if !sections.isEmpty {
            let instanceAt: [Int] = heard.indices.map { k in
                instances.lastIndex { $0.range.lowerBound <= heard[k].time } ?? 0
            }
            var relabelled: [(section: Int, range: ClosedRange<TimeInterval>)] = []
            var passes: [Int] = []
            for range in sections {
                var votes: [Int: Int] = [:], passVotes: [Int: Int] = [:]
                for k in heard.indices where range.contains(heard[k].time) {
                    votes[states[path[k]].section, default: 0] += 1
                    passVotes[instanceAt[k], default: 0] += 1
                }
                guard let section = votes.max(by: { $0.value < $1.value })?.key,
                      let pass = passVotes.max(by: { $0.value < $1.value })?.key else { continue }
                let sungHere = vocals.isEmpty || overlap(range, vocals) / (range.upperBound - range.lowerBound) >= tuning.sungShare
                let sungLast = relabelled.last.map { last in
                    vocals.isEmpty || overlap(last.range, vocals) / (last.range.upperBound - last.range.lowerBound) >= tuning.sungShare
                }
                if let last = relabelled.last, last.section == section, passes.last == pass, sungLast == sungHere {
                    relabelled[relabelled.count - 1].range = last.range.lowerBound...range.upperBound
                } else {
                    relabelled.append((section, range))
                    passes.append(pass)
                }
            }
            if !relabelled.isEmpty { instances = relabelled }
        }

        // Cut where the singing starts or stops: an interlude the band
        // plays on the verse's chords is followed into the verse, and is
        // still an interlude, not a verse of its own.
        if !vocals.isEmpty {
            let barLength = 4 * (median(zip(heard.dropFirst(), heard).map { $0.time - $1.time }) ?? 0.5)
            // Only where singing really starts or stops: two runs of voice a
            // breath apart are one.
            var runs: [ClosedRange<TimeInterval>] = []
            for range in vocals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if let last = runs.last, range.lowerBound - last.upperBound < barLength / 2 {
                    runs[runs.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
                } else {
                    runs.append(range)
                }
            }
            let edges = runs.flatMap { [$0.lowerBound, $0.upperBound] }
            var cut: [(section: Int, range: ClosedRange<TimeInterval>)] = []
            for instance in instances {
                var start = instance.range.lowerBound
                for edge in edges.sorted() where edge > start + barLength && edge < instance.range.upperBound - barLength {
                    cut.append((instance.section, start...edge))
                    start = edge
                }
                cut.append((instance.section, start...instance.range.upperBound))
            }
            instances = cut
        }
        // A piece of a bar or so — the path stepping into the next section
        // on the last chord of this one — belongs to the part before it.
        let beatLength = median(zip(heard.dropFirst(), heard).map { $0.time - $1.time }) ?? 0.5
        let shortest = tuning.minimumBars * 4 * beatLength + beatLength / 2
        var kept: [(section: Int, range: ClosedRange<TimeInterval>)] = []
        for instance in instances {
            if let last = kept.last, instance.range.upperBound - instance.range.lowerBound < shortest {
                kept[kept.count - 1].range = last.range.lowerBound...instance.range.upperBound
            } else if let last = kept.last, last.range.upperBound - last.range.lowerBound < shortest {
                kept[kept.count - 1] = (instance.section, last.range.lowerBound...instance.range.upperBound)
            } else {
                kept.append(instance)
            }
        }
        instances = kept

        let sung = instances.map { instance -> Bool in
            guard !vocals.isEmpty else { return true }
            let length = instance.range.upperBound - instance.range.lowerBound
            return overlap(instance.range, vocals) / max(length, 0.01) >= tuning.sungShare
        }
        var parts: [Part] = []
        var verse = 0
        for (i, instance) in instances.enumerated() {
            var name: String
            if !sung[i] {
                let before = sung[..<i].contains(true), after = sung[(i + 1)...].contains(true)
                name = !before ? "I" : !after ? "O" : "IT"
                if parts.last?.name == name {
                    parts[parts.count - 1].range = parts[parts.count - 1].range.lowerBound...instance.range.upperBound
                    continue
                }
            } else {
                name = printed[instance.section].letter
                if name.hasPrefix("V") {
                    verse += 1
                    name = "V\(min(verse, 9))"
                }
            }
            parts.append(Part(name: name, range: instance.range, group: sung[i] ? instance.section : -1))
        }
        return parts.isEmpty ? nil : Suggestion(parts: parts)
    }

    static func family(_ chord: Chord) -> Int {
        let minor = [.minor, .minor7, .minor9, .minor6, .diminished].contains(chord.quality)
        return chord.root * 2 + (minor ? 1 : 0)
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
