//
//  ScoreChartView.swift
//  SolaPraise
//
//  코드표: the chart read as a chord sheet, laid out as ChordPro lays a
//  song out (ChordProSheet) — each verse whole, its chords over its own
//  words, the chorus once and named after it, an intro as chords alone.
//
//  WHY: the 코드표 was a hymnal — every verse stacked under one chord line,
//  note by note, syllables spaced into columns with dashes between. A band
//  reading it mid-song had to find their verse's row in every line, and
//  read words broken into syllables. ChordPro is how chord sheets are read
//  everywhere else: a verse is a paragraph of words, a chord sits over the
//  syllable it is played on, and a line breaks only between words.
//
//  What stays from the score: the words as Korean is written (LyricSpacing),
//  repeats (𝄆 𝄇), and 가사 고치기 on a line, which corrects the staff it
//  was read from.
//
//  Same on both devices; each sets the bars out for the width it has
//  (ChordProSheet.reflow, .draw) — four to a line, two on a phone where
//  four do not fit — on columns that fill the width, the page's block in
//  the middle of the screen, and up and down too when it is short of it.
//

import SwiftUI
import UIKit

struct ScoreChartView: View {
    let song: ChordProSheet.Song
    let scale: CGFloat
    /// How much room the words get, apart from their size: 1 as first
    /// drawn, more to space words and lines further apart.
    var spacing: CGFloat = 1
    /// What floats over the top and bottom of this view: the iPad's bars.
    /// The first line starts clear of them, and the page is centred between.
    var coveredTop: CGFloat = 0
    var coveredBottom: CGFloat = 0
    /// 가사 고치기 for a staff, by its index; nil where it cannot be edited.
    var onEditLine: ((Int) -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Larger on an iPad, which stands further away and has the width.
    private var deviceScale: CGFloat { sizeClass == .regular ? 1.4 : 1 }
    private var chordFont: Font { .system(size: 19 * scale * deviceScale, weight: .bold, design: .rounded) }
    /// A little under the chords: Hangul at the same size reads larger
    /// than a Latin capital.
    private var lyricFont: Font { .system(size: 18 * scale * deviceScale) }
    private var labelFont: Font { .system(size: 13 * scale * deviceScale, weight: .semibold) }

    /// The room the page has, measured: the bars are set out again for it.
    @State private var room = CGSize.zero

    var body: some View {
        let metrics = self.metrics
        let sections = song.sections.map { section in
            room.width > 0
                ? ChordProSheet.reflow(section, width: room.width, measure: { ChordProSheet.naturalWidth($0, metrics: metrics) })
                : section
        }
        let drawn = ChordProSheet.draw(sections.map(\.lines), width: room.width,
                                       barLimit: 170 * scale * deviceScale, metrics: metrics)
        // The block as wide as its widest line, and not so narrow that the
        // note under it reads as a column.
        let block = max(drawn.joined().map(\.width).max() ?? 0, min(room.width, 320))
        ScrollView {
            VStack(alignment: .leading, spacing: 22 * spacing) {
                if let key = song.key {
                    Text("Key \(key)")
                        .font(labelFont)
                        .foregroundStyle(.white.opacity(0.5))
                }
                ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                    sectionView(section, lines: drawn[index])
                }
                Text(onEditLine == nil
                     ? "악보에서 읽은 코드와 가사입니다. 틀린 글자가 있을 수 있으니 악보와 함께 확인하세요."
                     : "악보에서 읽은 코드와 가사입니다. 틀린 글자는 그 줄을 길게 눌러 고치세요.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.45))
            }
            .frame(width: block, alignment: .leading)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room.width = $0 }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
            // A song shorter than the screen stands in the middle of it.
            .frame(minHeight: max(0, room.height - coveredTop - coveredBottom))
        }
        .contentMargins(.top, coveredTop)
        .contentMargins(.bottom, coveredBottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room.height = $0 }
    }

    // MARK: - Sections

    @ViewBuilder
    private func sectionView(_ section: ChordProSheet.Section, lines: [ChordProSheet.Drawn]) -> some View {
        switch section.kind {
        case .chorusAgain:
            // Named, not written out again — as ChordPro's {chorus}.
            Label(section.label ?? "후렴", systemImage: "arrow.uturn.left")
                .font(labelFont)
                .foregroundStyle(Color.accentColor.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))
        default:
            VStack(alignment: .leading, spacing: 12 * spacing) {
                if let label = section.label {
                    Text(label)
                        .font(labelFont)
                        .foregroundStyle(.white.opacity(0.55))
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    lineView(line)
                }
            }
            // The chorus set off by a bar down its side, as ChordPro prints
            // it — out in the margin, so its bars stand under the verse's.
            .overlay(alignment: .leading) {
                if section.kind == .chorus {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor.opacity(0.6)).frame(width: 3)
                        .offset(x: -10)
                }
            }
        }
    }

    // MARK: - Lines

    private func lineView(_ drawn: ChordProSheet.Drawn) -> some View {
        let line = drawn.line
        let chorded = line.words.contains { $0.pieces.contains { $0.chord != nil } }
        let lyricTop = chorded ? chordHeight + 1 : 0
        let height = lyricTop + (line.isInstrumental ? 0 : lyricHeight)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(drawn.barlines.enumerated()), id: \.offset) { _, x in
                Rectangle()
                    .fill(.white.opacity(0.16))
                    .frame(width: 1, height: height)
                    .offset(x: x)
            }
            ForEach(Array(drawn.items.enumerated()), id: \.offset) { _, item in
                if let chord = item.chord {
                    Text(chord)
                        .font(chordFont)
                        .foregroundStyle(Color.accentColor)
                        .fixedSize()
                        .frame(height: chordHeight, alignment: .bottomLeading)
                        .offset(x: item.x)
                }
                if !item.text.isEmpty {
                    Text(item.text)
                        .font(lyricFont)
                        .foregroundStyle(.white)
                        .fixedSize()
                        .offset(x: item.x, y: lyricTop)
                }
            }
            ForEach(Array(drawn.marks.enumerated()), id: \.offset) { _, mark in
                Text(mark.symbol)
                    .font(lyricFont)
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize()
                    // On the words' row; a line of chords has only theirs.
                    .frame(height: line.isInstrumental ? chordHeight : nil, alignment: .bottomLeading)
                    .offset(x: mark.x, y: line.isInstrumental ? 0 : lyricTop)
            }
        }
        .frame(width: drawn.width, height: height, alignment: .topLeading)
        .contentShape(Rectangle())
        // Long-pressed, as text is everywhere else on iOS.
        .contextMenu {
            if let onEditLine, !line.isInstrumental {
                Button { onEditLine(line.system) } label: {
                    Label("이 줄 가사 고치기", systemImage: "pencil")
                }
            }
        }
    }

    private var chordSize: CGFloat { 19 * scale * deviceScale }
    private var lyricSize: CGFloat { 18 * scale * deviceScale }
    private var chordHeight: CGFloat { chordSize * 1.25 }
    private var lyricHeight: CGFloat { ceil(UIFont.systemFont(ofSize: lyricSize).lineHeight) }

    private var metrics: ChordProSheet.Metrics {
        let lyric = UIFont.systemFont(ofSize: lyricSize)
        let bold = UIFont.systemFont(ofSize: chordSize, weight: .bold)
        let rounded = bold.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: chordSize) } ?? bold
        let unit = scale * deviceScale
        return ChordProSheet.Metrics(lyric: { Self.width($0, lyric) },
                                     chord: { Self.width($0, rounded) },
                                     mark: Self.width("𝄆", lyric),
                                     wordGap: 6 * unit * spacing,
                                     chordGap: 8 * unit,
                                     barPad: 4 * unit)
    }

    private static func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}
