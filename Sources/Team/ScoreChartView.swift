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
//  Same on both devices; each breaks lines by bars for the width it has
//  (ChordProSheet.reflow) — four to a line, eight for a long phrase, two
//  on a phone where four do not fit. A sung line is drawn as a sentence
//  (ChordProSheet.draw): words at their usual spacing, chords over their
//  syllables, no barline through the words — read as easily as a printed
//  chord sheet, at the cost of bars standing under bars. Lines of chords
//  alone keep their bars. The block stands in the middle of the screen,
//  and up and down too when it is short of it. A screen with the width
//  for two columns sets the sections side by side.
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
    /// A little under the chords: Hangul at the same size reads larger
    /// than a Latin capital.
    private var lyricFont: Font { .system(size: 18 * scale * deviceScale) }
    private var labelFont: Font { .system(size: 13 * scale * deviceScale, weight: .semibold) }

    /// The room the page has, measured: the bars are set out again for it.
    @State private var room = CGSize.zero
    /// The song as last set out for that room, kept: this view's body runs
    /// again whenever anything on the stand changes.
    @State private var laid = Laid()

    var body: some View {
        let columns = ChordProSheet.columns(width: room.width, size: scale * deviceScale)
        let gaps = ChordProSheet.columnGap * CGFloat(columns - 1)
        let share = (room.width - gaps) / CGFloat(columns)
        let (sections, drawn) = setOut(share: share)
        // The block as wide as its widest line, and not so narrow that the
        // note under it reads as a column.
        let widest = drawn.joined().map(\.width).max() ?? 0
        let block = max(widest * CGFloat(columns) + gaps, min(room.width, 320))
        ScrollView {
            VStack(alignment: .leading, spacing: 22 * spacing) {
                if let key = song.key {
                    Text("Key \(ChordDisplay.signed(key))")
                        .font(labelFont)
                        .foregroundStyle(.white.opacity(0.5))
                }
                // Across, then down: the eye goes on to the next section
                // beside this one and the page never has to scroll back up,
                // as it would for a column read to its foot.
                ForEach(Array(stride(from: 0, to: sections.count, by: columns)), id: \.self) { start in
                    HStack(alignment: .top, spacing: ChordProSheet.columnGap) {
                        ForEach(start..<min(start + columns, sections.count), id: \.self) { index in
                            sectionView(sections[index], lines: drawn[index])
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                Text(onEditLine == nil
                     ? "악보에서 읽은 코드와 가사입니다. 틀린 글자가 있을 수 있으니 악보와 함께 확인하세요."
                     : "악보에서 읽은 코드와 가사입니다. 틀린 글자는 그 줄을 길게 눌러 고치세요.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.45))
            }
            .frame(width: block, alignment: .leading)
            // As wide as it is offered, whatever the block: a scroll view is
            // as wide as what it holds, and an iPad turned back upright stayed
            // as wide as it had been on its side.
            .frame(minWidth: 0, maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
            // A song shorter than the screen stands in the middle of it.
            .frame(minHeight: max(0, room.height - coveredTop - coveredBottom))
        }
        .contentMargins(.top, coveredTop)
        .contentMargins(.bottom, coveredBottom)
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            room = CGSize(width: max(0, $0.width - 32), height: $0.height)
        }
    }

    /// The song set out for the room it has, once for each song, room and
    /// size. Finding a line's breaks tries every run of bars, and it ran on
    /// the main thread whenever the stand was redrawn: a song's turn stopped
    /// for up to a second (2026-11-06). Nothing before the room is measured:
    /// every word drawn unbroken, to be thrown away a moment later.
    private func setOut(share: CGFloat) -> (sections: [ChordProSheet.Section], drawn: [[ChordProSheet.Drawn]]) {
        guard room.width > 0 else { return ([], []) }
        let wanted = Laid.Made(sections: song.sections, share: share, size: scale * deviceScale, spacing: spacing)
        if laid.made != wanted {
            let metrics = self.metrics
            laid.made = wanted
            laid.sections = song.sections.map { section in
                ChordProSheet.reflow(section, width: share, measure: { ChordProSheet.naturalWidth($0, metrics: metrics) })
            }
            laid.drawn = ChordProSheet.draw(laid.sections.map(\.lines), width: share,
                                            barLimit: 170 * scale * deviceScale, metrics: metrics)
        }
        return (laid.sections, laid.drawn)
    }

    private final class Laid {
        struct Made: Equatable {
            var sections: [ChordProSheet.Section]
            var share: CGFloat
            var size: CGFloat
            var spacing: CGFloat
        }
        var made: Made?
        var sections: [ChordProSheet.Section] = []
        var drawn: [[ChordProSheet.Drawn]] = []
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
            // it — out in the margin, so its words start where the verse's do.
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
                    ChordDisplay.text(chord, size: chordSize, weight: .bold, design: .rounded)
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
                    // On the words' row; a line of chords has only theirs,
                    // and a repeat starting inside a word goes up there too.
                    .frame(height: line.isInstrumental || mark.overChords ? chordHeight : nil, alignment: .bottomLeading)
                    .offset(x: mark.x, y: line.isInstrumental || mark.overChords ? 0 : lyricTop)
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
        let unit = scale * deviceScale
        let lyric = lyricSize, chord = chordSize
        return ChordProSheet.Metrics(lyric: { Self.lyricWidth($0, size: lyric) },
                                     chord: { Self.chordWidth($0, size: chord) },
                                     mark: Self.lyricWidth("𝄆", size: lyric),
                                     wordGap: 6 * unit * spacing,
                                     chordGap: 8 * unit,
                                     barPad: 4 * unit)
    }

    /// Text as measured in one font, kept: a song has a few dozen different
    /// syllables and chords, and setting out its bars asks for each thousands
    /// of times. Measuring them was the most of the time a 코드표 held the
    /// main thread. One size at a time, the size on screen: a pinch goes
    /// through hundreds.
    private struct Measured {
        let font: UIFont
        /// Chords as drawn: ♭ and ♯, the extension raised (ChordDisplay).
        var chords = false
        private var widths: [String: CGFloat] = [:]

        init(font: UIFont, chords: Bool = false) { self.font = font; self.chords = chords }

        mutating func width(_ text: String) -> CGFloat {
            if let known = widths[text] { return known }
            let wide = chords ? ChordDisplay.width(text, font: font)
                              : ceil((text as NSString).size(withAttributes: [.font: font]).width)
            widths[text] = wide
            return wide
        }
    }

    private static var lyricsMeasured: Measured?
    private static var chordsMeasured: Measured?

    private static func lyricWidth(_ text: String, size: CGFloat) -> CGFloat {
        if lyricsMeasured?.font.pointSize != size { lyricsMeasured = Measured(font: .systemFont(ofSize: size)) }
        return lyricsMeasured!.width(text)
    }

    private static func chordWidth(_ text: String, size: CGFloat) -> CGFloat {
        if chordsMeasured?.font.pointSize != size {
            let bold = UIFont.systemFont(ofSize: size, weight: .bold)
            chordsMeasured = Measured(font: bold.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? bold,
                                      chords: true)
        }
        return chordsMeasured!.width(text)
    }
}
