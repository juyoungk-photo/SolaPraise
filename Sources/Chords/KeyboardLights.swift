//
//  KeyboardLights.swift
//  SolaPraise
//
//  Which of the twelve keys of one octave to light, from the chroma the
//  chord reader already computes (NNLSChromaExtractor) — the notes heard
//  now, shown on a small keyboard under the live chords (beta).
//
//  WHAT IT CAN SAY: which pitch classes are sounding — not the octave, not
//  how many of each, and an overtone can faintly light a key nobody
//  played. The keyboard is one octave on purpose, so it claims no more.
//  Each lit key carries how loud it is heard (`level`, a share of the
//  loudest), and is drawn that bright: an overtone and a note played
//  softly are both faint, and cannot be told apart from the chroma — the
//  third harmonic of an A4 lights E at 0.26 while a G4 played in a C
//  chord comes in at 0.31 — so neither is hidden, and neither is shown as
//  sure as the chord's loud notes.
//
//  WHY THE THRESHOLDS: a key lit straight from each frame flickers, as the
//  weaker notes of a chord cross any single line on and off. So a key
//  comes on at `on` of the loudest and goes off only below `off`; at most
//  `most` keys light, the strongest; and when the sound drops to silence
//  every key goes dark — the chroma is normalised and would otherwise
//  light the room's hum as loudly as a chord.
//
//  Pure, so it is checked (Tools/check-keyboard-lights.swift).
//

import Foundation

struct KeyboardLights {
    /// A key comes on at this share of the loudest pitch class…
    /// Low on purpose: the loudest is usually a root doubled in the bass,
    /// and a chord's other notes, played once each, come in at 0.3–0.5 of
    /// it; overtones of piano-like notes stay under 0.15
    /// (Tools/check-keyboard-lights.swift prints none above 0.14).
    var on: Float = 0.25
    /// …and stays on until it falls under this.
    var off: Float = 0.16
    /// Never more keys than this: a chord with a seventh and a ninth.
    var most = 5
    /// RMS under which the input counts as silence (about −50 dBFS).
    var silence: Float = 0.003
    /// Frames of silence before the keys go dark — a breath between two
    /// chords is not silence.
    var silentFrames = 4
    /// Frames a lit key under `on` may keep falling before it goes off:
    /// a note let go fades through the chroma's smoothing, and held up by
    /// `off` alone it stayed lit a second into the next chord.
    var fallingFrames = 3

    private(set) var lit: Set<Int> = []
    /// For each lit key, how loud it is heard: its share of the loudest.
    private(set) var level: [Int: Float] = [:]
    private var quiet = 0
    private var last = [Float](repeating: 0, count: 12)
    private var falling = [Int](repeating: 0, count: 12)

    /// One frame: the 12-bin chroma, and the input's RMS level.
    @discardableResult
    mutating func update(chroma: [Float], level: Float) -> Set<Int> {
        guard chroma.count == 12 else { return lit }
        if level < silence {
            quiet += 1
            if quiet >= silentFrames { lit = []; self.level = [:] }
            return lit
        }
        quiet = 0
        guard let loudest = chroma.max(), loudest > 0 else { lit = []; self.level = [:]; return lit }
        let share = chroma.map { $0 / loudest }
        for pc in 0..<12 {
            falling[pc] = share[pc] < last[pc] - 0.005 ? falling[pc] + 1 : 0
        }
        last = share
        let candidates = (0..<12).filter { pc in
            if share[pc] >= on { return true }
            return lit.contains(pc) && share[pc] >= off && falling[pc] < fallingFrames
        }
        lit = Set(candidates.sorted { share[$0] > share[$1] }.prefix(most))
        self.level = Dictionary(uniqueKeysWithValues: lit.map { ($0, share[$0]) })
        return lit
    }

    mutating func reset() {
        lit = []
        level = [:]
        quiet = 0
        last = [Float](repeating: 0, count: 12)
        falling = [Int](repeating: 0, count: 12)
    }
}
