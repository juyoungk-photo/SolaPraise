//
//  ChordFileAnalysis.swift
//  SolaPraise
//
//  The chords of an audio file, as a pure function: file in, Session out.
//
//  Taken out of AudioFileAnalyzer so the same code that runs in the app
//  can be run on real recordings from a Mac (Tools/bench-chord-audio.swift)
//  — the synthetic harness passed while nobody knew how it did on a band.
//  AudioFileAnalyzer keeps the job, the progress and the saving.
//

import AVFoundation
import Foundation

enum ChordFileAnalysis {

    /// The hop the DSP is fed at.
    ///
    /// 1024, matching the live path and the harness. It used to read 8192 at a
    /// time — the chroma extractor's entire FFT window — so it analysed one
    /// window per 8192 frames with no overlap, eight times coarser in time
    /// than live detection and measuring something the test harness never
    /// checked. Short chords fell between windows entirely.
    static let hop: AVAudioFrameCount = 1024

    enum Outcome {
        case success(Analysis)
        case failure(String)
    }

    /// What was found, and what it was found from — the bench reads both.
    struct Analysis {
        let session: Session
        let rhythm: Rhythm?
        /// The frame-by-frame chords before the bars, as the live path
        /// would have shown them.
        let timeline: [SessionChord]
        /// One chord per bar, as it was decided before BeatChords — kept
        /// for the bench to compare against.
        let perBar: [SessionChord]?
        /// The evidence BeatChords decided from, so the bench can decide
        /// again with other settings without reading the audio twice.
        let beats: [BeatChords.Beat]
        let key: (root: Int, isMajor: Bool)?
        /// The keys the chords were judged in, each from where it starts:
        /// more than one where the song steps up.
        let keys: [BeatChords.KeyFrom]
        let duration: TimeInterval
    }

    /// What another analysis already knows about the recording — Apple's
    /// Music Understanding on iOS 27 (AppleMusicAnalysis) — taken in place
    /// of this file's own beat tracker and key estimate.
    struct Given {
        var rhythm: Rhythm?
        var key: (root: Int, isMajor: Bool)?
        /// Every key heard, in order, each from where it starts. `key` is
        /// the one held longest, the key a chart is written in.
        var keys: [BeatChords.KeyFrom] = []
        /// Where the song's parts begin and end, as Music Understanding
        /// hears them — the boundaries the 진행 is suggested within.
        var sections: [ClosedRange<TimeInterval>] = []
        /// When someone is singing: a part with no voice is an intro, an
        /// interlude or an outro, whatever its chords.
        var vocals: [ClosedRange<TimeInterval>] = []
    }

    /// Runs on the calling thread; call it off the main actor.
    static func run(
        url: URL,
        title: String,
        given: Given = Given(),
        isCancelled: () -> Bool = { false },
        report: (Double, String) -> Void = { _, _ in }
    ) -> Outcome {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            return .failure("오디오 파일을 열 수 없습니다: \(error.localizedDescription)")
        }

        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let totalFrames = file.length
        guard totalFrames > 0, sampleRate > 0 else {
            return .failure("빈 오디오 파일입니다.")
        }

        let chroma = NNLSChromaExtractor(sampleRate: sampleRate)
        let bass = BassDetector(sampleRate: sampleRate)
        let detector = ChordDetector(includeSevenths: true)
        let hmm = ChordHMM(chords: detector.chordSpace)
        let keyEstimator = KeyEstimator()

        let duration = Double(totalFrames) / sampleRate
        report(0, "코드 분석 중… 0:00 / \(clock(duration))")

        // Kept so the chords can be re-decided once the bar lines are
        // known. ~43 frames a second × 12 floats is about 5MB for a
        // forty-minute service, which is worth it: a chord placed on a
        // bar line is readable and one placed at 0:47.3 is not.
        let onset = OnsetDetector()
        var flux: [Float] = []
        var frames: [(time: TimeInterval, chroma: [Float])] = []
        var basses: [(time: TimeInterval, result: BassDetector.Result)] = []

        var collected: [SessionChord] = []
        var lastChord: Chord?
        // The timeline is read the way the live 코드 듣기 reads it — the
        // key as it is known so far, the chord held until it is one.
        var steady = SteadyChord()
        var runningKey: (root: Int, isMajor: Bool)?
        var keyCheckedAt: TimeInterval = 0
        var framesRead: AVAudioFramePosition = 0
        var sinceReport = 0

        // Read in larger blocks than the DSP hop: file reads are the slow
        // part, the hop is what the analysis needs.
        let blockFrames: AVAudioFrameCount = 16384
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: blockFrames),
              let mono = AVAudioPCMBuffer(
                  pcmFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                           sampleRate: sampleRate,
                                           channels: 1,
                                           interleaved: false)!,
                  frameCapacity: hop
              )
        else { return .failure("오디오 버퍼를 만들 수 없습니다.") }

        while framesRead < totalFrames {
            if isCancelled() { return .failure("") }

            do { try file.read(into: block, frameCount: blockFrames) }
            catch { break }
            let available = Int(block.frameLength)
            guard available > 0, let source = block.floatChannelData else { break }
            let channels = Int(block.format.channelCount)

            var offset = 0
            while offset < available {
                let count = min(Int(hop), available - offset)
                guard let destination = mono.floatChannelData?[0] else { break }
                mono.frameLength = AVAudioFrameCount(count)

                // Downmix rather than taking the left channel.
                //
                // Reading channel 0 only discarded anything panned right,
                // which on a worship mix is regularly a guitar or a
                // keyboard — harmony the detector then never saw.
                if channels == 1 {
                    memcpy(destination, source[0] + offset, count * MemoryLayout<Float>.size)
                } else {
                    let scale = 1 / Float(channels)
                    for i in 0 ..< count {
                        var sum: Float = 0
                        for c in 0 ..< channels { sum += source[c][offset + i] }
                        destination[i] = sum * scale
                    }
                }

                let position = TimeInterval(framesRead + AVAudioFramePosition(offset)) / sampleRate
                offset += count

                flux.append(onset?.process(buffer: mono) ?? 0)

                guard let pcp = chroma.process(buffer: mono) else { continue }
                keyEstimator.add(chroma: pcp)
                frames.append((position, pcp))
                if position - keyCheckedAt >= 10 {
                    keyCheckedAt = position
                    runningKey = key(of: keyEstimator)
                }

                let bassResult = bass.process(buffer: mono)
                if let bassResult { basses.append((position, bassResult)) }
                let similarities = SteadyChord.weighed(detector.similarities(from: pcp),
                                                       space: detector.chordSpace, key: runningKey)
                guard !similarities.isEmpty,
                      var chord = hmm.step(similarities: similarities) else { continue }

                if let bassResult, bassResult.strength >= 0.70,
                   bassResult.pitchClass != chord.root,
                   chord.tones.contains(bassResult.pitchClass) {
                    chord.bass = bassResult.pitchClass
                }
                chord = steady.step(chord, at: position)

                if chord != lastChord {
                    lastChord = chord
                    collected.append(SessionChord(chord: chord, timestamp: position))
                }
            }

            framesRead += AVAudioFramePosition(available)

            // Driven by frames read, not by chord changes, so the bar
            // moves through silence too.
            sinceReport += available
            if sinceReport >= Int(sampleRate * 2) {
                sinceReport = 0
                let done = Double(framesRead) / Double(totalFrames)
                let at = Double(framesRead) / sampleRate
                report(done, "코드 분석 중… \(clock(at)) / \(clock(duration))")
            }
        }

        report(0.98, "박자 맞추는 중…")

        // Put the chords on the bar lines.
        //
        // Until now a chart said "G at 0:47.3" — a time decided by when
        // the analysis changed its mind, which corresponds to nothing a
        // musician can find. You cannot count yourself in to 0:47.3. A
        // chord belongs to a bar, so the bars are located and each one
        // gets the single chord that best explains the whole bar.
        //
        // Falls back to the raw timeline when no pulse is found —
        // through-composed, free-tempo or badly recorded audio should
        // still produce a chart, just not a barred one.
        let hopSeconds = Double(hop) / sampleRate
        let rhythm = given.rhythm ?? BeatTracker.track(flux: flux, hopSeconds: hopSeconds)
        let key = given.key ?? key(of: keyEstimator)
        let beatEvidence = rhythm.map { beats(frames: frames, basses: basses, rhythm: $0) } ?? []
        // A song that steps up for its last chorus is judged in the new key
        // from the step on, not in the key it spent longest in. Music
        // Understanding says where the key changes when it hears it; it
        // heard one key in both step-ups made from bench recordings
        // (2026-11-22), so where it hears one, the step is listened for
        // here (KeySteps), on the same beats the chords are decided from.
        let keys: [BeatChords.KeyFrom] = {
            if given.keys.count > 1 { return given.keys }
            guard let key else { return [] }
            return KeySteps.keys(beats: beatEvidence, key: key)
        }()
        let beatChords: [SessionChord]? = {
            let chords = BeatChords.decode(beats: beatEvidence, space: detector.chordSpace, keys: keys)
            return chords.isEmpty ? nil : chords
        }()
        let perBar = rhythm.flatMap {
            chordsPerBar(frames: frames, rhythm: $0, detector: detector)
        }

        report(0.99, "정리 중…")
        // Beat-decided chords are already one entry per change; the
        // frame timeline still needs its flicker collapsed.
        let collapsed = beatChords ?? collapseRuns(collected)
        guard !collapsed.isEmpty else {
            return .failure("코드를 찾지 못했습니다. 반주가 뚜렷한 구간이 있는 파일인지 확인해 주세요.")
        }

        let session = Session(
            title: title,
            youTubeURL: nil,
            detectedKey: keyEstimator.displayString(),
            createdAt: Date(),
            chords: collapsed
        )
        return .success(Analysis(session: session, rhythm: rhythm,
                                 timeline: collected, perBar: perBar.map { collapseRuns($0) },
                                 beats: beatEvidence, key: key, keys: keys,
                                 duration: duration))
    }

    static func key(of estimator: KeyEstimator) -> (root: Int, isMajor: Bool)? {
        estimator.estimate().flatMap { estimate in
            Chord.sharpNames.firstIndex(of: estimate.rootName).map { (root: $0, isMajor: estimate.isMajor) }
        }
    }

    /// Chroma and bass summed per beat, each beat knowing where in the bar
    /// it falls.
    static func beats(frames: [(time: TimeInterval, chroma: [Float])],
                      basses: [(time: TimeInterval, result: BassDetector.Result)],
                      rhythm: Rhythm) -> [BeatChords.Beat] {
        guard let first = rhythm.downbeats.first else { return [] }
        let perBar = rhythm.beatsPerBar
        // Where a beat falls is counted from the last bar line before it,
        // not from a fixed four: bars from Music Understanding follow the
        // music, a 3/4 song and a bar of two included. Beats before the
        // first bar line count back from it.
        let lead = rhythm.beats.filter { $0 < first - 0.03 }.count
        var bar = -1            // the last bar line passed
        var barBeat = 0         // the beat it fell on
        var out: [BeatChords.Beat] = []
        var f = 0, b = 0
        for (index, start) in rhythm.beats.enumerated() {
            let end = index + 1 < rhythm.beats.count ? rhythm.beats[index + 1] : start + rhythm.secondsPerBeat
            var chroma = [Float](repeating: 0, count: 12)
            var bass = [Float](repeating: 0, count: 12)
            while f < frames.count, frames[f].time < start { f += 1 }
            while f < frames.count, frames[f].time < end {
                for i in 0 ..< 12 { chroma[i] += frames[f].chroma[i] }
                f += 1
            }
            while b < basses.count, basses[b].time < start { b += 1 }
            while b < basses.count, basses[b].time < end {
                bass[basses[b].result.pitchClass] += basses[b].result.strength
                b += 1
            }
            while bar + 1 < rhythm.downbeats.count, rhythm.downbeats[bar + 1] <= start + 0.03 {
                bar += 1
                barBeat = index
            }
            let position = bar < 0
                ? ((index - lead) % perBar + perBar) % perBar
                : index - barBeat
            out.append(BeatChords.Beat(time: start, chroma: chroma, bass: bass, position: position))
        }
        return out
    }

    /// One chord per bar, decided from the whole bar rather than from the
    /// instant the detector happened to change its mind.
    ///
    /// Summing the chroma across a bar is also simply a better measurement:
    /// four beats of evidence instead of one 23ms frame, which is why this
    /// both reads better and guesses better. A bar whose audio is silent
    /// contributes nothing and is skipped rather than being given whatever
    /// chord best matches noise.
    static func chordsPerBar(
        frames: [(time: TimeInterval, chroma: [Float])],
        rhythm: Rhythm,
        detector: ChordDetector
    ) -> [SessionChord]? {
        guard !frames.isEmpty, rhythm.downbeats.count >= 2 else { return nil }

        var out: [SessionChord] = []
        var index = 0
        for (position, start) in rhythm.downbeats.enumerated() {
            let end = position + 1 < rhythm.downbeats.count
                ? rhythm.downbeats[position + 1]
                : start + rhythm.secondsPerBar

            // The frames are in time order, so the cursor only moves forward.
            while index < frames.count, frames[index].time < start { index += 1 }
            var total = [Float](repeating: 0, count: 12)
            var counted = 0
            var scan = index
            while scan < frames.count, frames[scan].time < end {
                for i in 0..<12 { total[i] += frames[scan].chroma[i] }
                counted += 1
                scan += 1
            }
            guard counted > 0 else { continue }

            let energy = total.reduce(0, +)
            guard energy > 0 else { continue }
            for i in 0..<12 { total[i] /= Float(counted) }

            // similarities() returns a score per template, in chordSpace
            // order — so the winner is an index, not a chord.
            let similarities = detector.similarities(from: total)
            let space = detector.chordSpace
            guard similarities.count == space.count,
                  let bestIndex = similarities.indices.max(by: {
                      similarities[$0] < similarities[$1]
                  }) else { continue }
            out.append(SessionChord(chord: space[bestIndex], timestamp: start))
        }
        return out.isEmpty ? nil : out
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Collapses consecutive readings that share a root into one chord.
    ///
    /// At a chord boundary the previous chord is still ringing under the new
    /// one, so the detector reads the blend — C decaying under F genuinely is
    /// Fmaj7. Verified on a synthetic C-F-G-Am progression, where every
    /// boundary produced exactly one such artefact and the run looked like
    /// Fmaj7 → F → Fadd9 for a single F chord.
    ///
    /// The ROOT is the dependable part of the estimate, so consecutive entries
    /// sharing a root become one chord, taking whichever quality was held
    /// longest. Filtering purely on duration does not work: a real chord is
    /// often followed immediately by its own artefact, making it look brief.
    ///
    /// NOTE: quality selection is validated only against that synthetic case.
    /// On real recordings it may still pick an artefact's quality over the
    /// true one, which is why the lead sheet stays editable.
    static func collapseRuns(_ items: [SessionChord],
                             minimumHold: TimeInterval = 0.8) -> [SessionChord] {
        guard items.count > 1 else { return items }

        // Group consecutive entries by root.
        var groups: [[(item: SessionChord, duration: TimeInterval)]] = []
        for (index, item) in items.enumerated() {
            let end = index + 1 < items.count
                ? items[index + 1].timestamp
                : item.timestamp + minimumHold
            let entry = (item: item, duration: end - item.timestamp)

            if var last = groups.last, last.first?.item.root == item.root {
                last.append(entry)
                groups[groups.count - 1] = last
            } else {
                groups.append([entry])
            }
        }

        var out: [SessionChord] = []
        for group in groups {
            let total = group.reduce(0) { $0 + $1.duration }
            guard total >= minimumHold else { continue }
            guard let dominant = group.max(by: { $0.duration < $1.duration }) else { continue }
            // Keep the group's start time, but the longest-held quality.
            out.append(SessionChord(
                chord: dominant.item.asChord,
                timestamp: group[0].item.timestamp
            ))
        }
        return out.isEmpty ? items : out
    }
}
