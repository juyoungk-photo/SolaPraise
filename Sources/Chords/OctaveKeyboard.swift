//
//  OctaveKeyboard.swift
//  SolaPraise
//
//  One octave of a piano, C to B, with the notes heard now lit
//  (KeyboardLights) and the bass in its own colour — under the live
//  chords, beta. One octave because the chroma has no octave: it says
//  which notes, not where on the keyboard.
//
//  Drawn as a keyboard looks — white and black keys — in light and dark
//  mode alike.
//

import SwiftUI

struct OctaveKeyboard: View {
    /// Pitch classes to light, 0 = C, each with how loud it is heard
    /// (share of the loudest): a faint one — soft, or an overtone — is
    /// drawn faint.
    let heard: [Int: Float]
    /// The bass heard now, in its own colour; nil when none.
    let bass: Int?
    var width: CGFloat = 154
    var height: CGFloat = 40

    /// The bass's colour, also used for its name beside the keyboard:
    /// a hue apart from the app's gold accent, which lights the rest.
    static let bassColor = Color.cyan

    private static let whites = [0, 2, 4, 5, 7, 9, 11]
    /// Each black key, and the white key whose right edge it sits on.
    private static let blacks: [(pc: Int, after: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]

    var body: some View {
        let white = width / 7
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(Self.whites, id: \.self) { pc in
                    Rectangle()
                        .fill(Color.white)
                        .overlay(Rectangle().fill(fill(pc) ?? .clear))
                        .overlay(Rectangle().stroke(Color.gray.opacity(0.6), lineWidth: 0.5))
                        .overlay(alignment: .bottom) {
                            if fill(pc) != nil {
                                Text(Chord.sharpNames[pc])
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.black.opacity(0.75))
                                    .padding(.bottom, 2)
                            }
                        }
                }
            }
            ForEach(Self.blacks, id: \.pc) { key in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 1.5).fill(fill(key.pc, onBlack: true) ?? .clear))
                    .overlay(RoundedRectangle(cornerRadius: 1.5).stroke(Color.black, lineWidth: fill(key.pc) == nil ? 0 : 1))
                    .frame(width: white * 0.6, height: height * 0.6)
                    .offset(x: white * CGFloat(key.after + 1) - white * 0.3)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .animation(.easeOut(duration: 0.12), value: heard)
        .animation(.easeOut(duration: 0.12), value: bass)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// The bass first: a note both heard and in the bass is shown as bass.
    /// Others from 45 % at the faintest lit to full at the loudest — from
    /// 75 % on a black key, where a faint gold over black read as brown.
    private func fill(_ pc: Int, onBlack: Bool = false) -> Color? {
        if pc == bass { return Self.bassColor }
        guard let level = heard[pc] else { return nil }
        let faintest = onBlack ? 0.75 : 0.45
        return Color.accentColor.opacity(faintest + (1 - faintest) * Double(min(1, max(0, (level - 0.25) / 0.5))))
    }

    private var accessibilityText: String {
        let notes = heard.keys.sorted().map { Chord.sharpNames[$0] }
        var text = notes.isEmpty ? "들리는 음 없음" : "들리는 음 " + notes.joined(separator: ", ")
        if let bass { text += ", 베이스 " + Chord.sharpNames[bass] }
        return text
    }
}
