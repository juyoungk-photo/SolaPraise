//
//  SteadyChord.swift
//  SolaPraise
//
//  The chord the live readout shows: the HMM's frame-by-frame guess, held
//  until a different chord has lasted long enough to be one.
//
//  WHY: on real recordings (Tools/bench-chord-audio.swift, `frames`) the
//  live path changed its chord 90–170 times a minute — a song changes
//  perhaps 15–25 — because a sung note or a passing bass over one frame
//  is a different best template. A player cannot read that, and the
//  history saved from it is mostly flicker.
//
//  Two holds: a new root must last `rootHold`, a new colour on the same
//  root (A → Aadd9 → A) the longer `colourHold`, since that is where the
//  flicker mostly is and where it matters least. The templates are also
//  weighed with BeatChords' prior — the same colour and key costs the
//  file analysis uses — so live and saved charts agree on what a chord is.
//

import Foundation

struct SteadyChord {
    var rootHold: TimeInterval = 0.35
    var colourHold: TimeInterval = 0.9

    private(set) var shown: Chord?
    private var candidate: Chord?
    private var candidateSince: TimeInterval = 0

    /// Similarities less each chord's prior, floored for ChordHMM's log.
    static func weighed(_ similarities: [Float], space: [Chord],
                        key: (root: Int, isMajor: Bool)?,
                        tuning: BeatChords.Tuning = BeatChords.Tuning()) -> [Float] {
        guard similarities.count == space.count else { return similarities }
        return similarities.indices.map { i in
            max(1e-4, similarities[i] - Float(BeatChords.priorCost(of: space[i], key: key, tuning: tuning)))
        }
    }

    /// Feeds the HMM's chord at `time`; returns the chord to show.
    mutating func step(_ chord: Chord, at time: TimeInterval) -> Chord {
        guard let current = shown else {
            shown = chord
            return chord
        }
        if chord == current {
            candidate = nil
            return current
        }
        // A new root keeps its clock while its colour wavers (E, E7, E):
        // that is one change to E, not three that each start over. A seek
        // backwards puts the video's time behind the candidate's.
        let sameCandidate = chord.root == current.root
            ? chord == candidate
            : chord.root == candidate?.root
        if !sameCandidate || time < candidateSince {
            candidateSince = time
        }
        candidate = chord
        let hold = chord.root == current.root ? colourHold : rootHold
        if time - candidateSince >= hold {
            shown = chord
            candidate = nil
        }
        return shown ?? chord
    }

    mutating func reset() {
        shown = nil
        candidate = nil
    }
}
