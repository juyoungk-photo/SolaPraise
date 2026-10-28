//
//  DarkPages.swift
//  SolaPraise
//
//  악보 어둡게 보기 (베타): the chart's page shown light on black — its
//  notes, words and chords white on a dark stand, as the 코드표 already is.
//
//  The page image is inverted, then its hues turned half round, so a red
//  mark stays red and a blue chord blue while black becomes white — pixel
//  by pixel on the sRGB values, not through Core Image, which inverts in
//  linear light: there a scan's paper (253) came out dark grey (36) and
//  the soft grey edge of every stroke (200) came out BRIGHTER than its
//  core, so the words read hollow and the page grey. On screen only: a
//  PDF, a photo, a print stay as the page is.
//
//  Made once per page, off the main thread, and kept. It was a filter on
//  the whole page as drawn — image, chords, drawings — which the system
//  renders offscreen on every frame, and the stand took seconds to open.
//  The chords and drawings laid on the page are now drawn dark themselves.
//
//  오선·음표 밝기: what a player reads is the chords and the words. The
//  staves — lines, notes, stems — are found on the page (the same finder
//  the chord reader uses) and shaded to a grey the player chooses, so the
//  words below them and the chords above stand out. A page with no staff,
//  a lyric sheet, has nothing to shade.
//
//  The shade covers each staff and the ink joined to it, pixel by pixel,
//  and never the words or chords beside it (StaffShade). Still a beta, so
//  it has its own switch beside its knob: a chart it reads badly can be
//  shown plain.
//

import SwiftUI

enum DarkPages {
    static let key = "score.darkPages"
    /// How bright the staves stay in the dark: 1 as the words, down to a
    /// faint grey.
    static let staffKey = "score.darkStaffLevel"
    static let staffRange: ClosedRange<Double> = 0.2...1
    /// Whether the staves are shaded at all.
    static let staffOnKey = "score.darkStaffShade"
    /// 색 강조: the colour the chords, the words and the staves are drawn
    /// in on the dark page — white, or a highlighter's colour.
    /// 워터마크 지우기: a publisher's grey logo taken off the dark page
    /// (WatermarkClean). Off unless asked: most charts have none, and on
    /// a scan the rule can take grey it should not.
    static let watermarkKey = "score.darkWatermark"
    static let chordTintKey = "score.darkTint.chord"
    static let lyricTintKey = "score.darkTint.lyric"
    static let staffTintKey = "score.darkTint.staff"
}

/// A highlighter's colours, as Preview offers them, for the dark page:
/// each of the chords, the words and the staves can take one, so what a
/// player reads first stands out from the rest.
enum DarkTint: String, CaseIterable, Identifiable {
    case white, yellow, green, blue, pink, purple
    var id: String { rawValue }

    var name: String {
        switch self {
        case .white: return "흰색"
        case .yellow: return "노랑"
        case .green: return "연두"
        case .blue: return "하늘"
        case .pink: return "분홍"
        case .purple: return "보라"
        }
    }

    /// Light enough to read on black, each clearly its own.
    var color: Color {
        switch self {
        case .white: return .white
        case .yellow: return Color(red: 1.0, green: 0.86, blue: 0.25)
        case .green: return Color(red: 0.62, green: 0.93, blue: 0.40)
        case .blue: return Color(red: 0.45, green: 0.80, blue: 1.0)
        case .pink: return Color(red: 1.0, green: 0.55, blue: 0.75)
        case .purple: return Color(red: 0.78, green: 0.62, blue: 1.0)
        }
    }
}

/// The dark page and its staves, made once per page image.
final class DarkPageRenderer: @unchecked Sendable {
    static let shared = DarkPageRenderer()

    struct Result {
        let image: UIImage
        /// Black where the staves and the notes joined to them are, clear
        /// elsewhere, the page's size: laid over the page at the knob's
        /// strength. Nil on a page with no staff.
        let shade: UIImage?
        /// Black where the printed chords are — the ink in the strip above
        /// each staff that is not the staff's own — to colour them (색 강조)
        /// before the chords have been read. Nil on a page with no staff.
        let chords: UIImage?
        /// Whether the watermark was taken off: a page made one way is not
        /// shown when the other is asked for.
        let watermarkCleaned: Bool
    }

    private let cache = NSCache<UIImage, Box>()
    private let lyricCache = NSCache<UIImage, UIImage>()
    private final class Box { let result: Result; init(_ r: Result) { result = r } }

    /// A dark page is the page's size in colour, its shade a quarter of
    /// that: kept within a few charts' worth.
    private init() { cache.totalCostLimit = 300 * 1024 * 1024 }

    func cached(_ page: UIImage, watermark: Bool) -> Result? {
        guard let result = cache.object(forKey: page)?.result, result.watermarkCleaned == watermark else { return nil }
        return result
    }

    func render(_ page: UIImage, watermark: Bool) async -> Result? {
        if let done = cached(page, watermark: watermark) { return done }
        let result = await Task.detached(priority: .userInitiated) { () -> Result? in
            guard let cg = page.cgImage else { return nil }
            // A publisher's grey logo across the page goes first, when
            // asked: inverted it would be a slab over the words
            // (WatermarkClean).
            let gray = ScoreRecognition.grayscale(cg)
            let source = !watermark ? cg : gray.flatMap { g in
                WatermarkClean.mask(gray: g, width: cg.width, height: cg.height).flatMap { WatermarkClean.cleaned(cg, mask: $0, gray: g) }
            } ?? cg
            #if DEBUG
            #endif
            guard let dark = Self.inverted(source) else { return nil }
            let staves = ScoreRecognition.staves(in: cg)
            let found = staves.map(\.staff)
            var shade: CGImage?, chords: CGImage?
            if !found.isEmpty, let gray {
                let staffMask = StaffShade.mask(gray: gray, width: cg.width, height: cg.height, staves: found)
                shade = Self.shadeImage(staffMask, width: cg.width, height: cg.height)
                // The chords: ink in the strip above each staff that the
                // staff's own ink does not reach.
                // Not the measure number over the clef, and not a volta's
                // bracket — a stroke longer than two staff spacings.
                var chordMask = [UInt8](repeating: 0, count: cg.width * cg.height)
                for (band, staff) in staves {
                    let y0 = max(0, Int(band.minY * CGFloat(cg.height))), y1 = min(cg.height - 1, Int(band.maxY * CGFloat(cg.height)))
                    guard y1 >= y0 else { continue }
                    let spacing = staff.height * CGFloat(cg.height) / 4
                    let gapX = spacing * 2
                    let left = ScoreRecognition.staffStart(staff, in: cg).map { Int($0 * CGFloat(cg.width) + gapX) } ?? 0
                    let longRun = Int(spacing * 2)
                    for y in y0...y1 {
                        var x = left
                        while x < cg.width {
                            guard gray[y * cg.width + x] < 200 else { x += 1; continue }
                            var end = x
                            while end < cg.width, gray[y * cg.width + end] < 200 { end += 1 }
                            if end - x < longRun {
                                for i in x..<end where staffMask[y * cg.width + i] == 0 { chordMask[y * cg.width + i] = 255 }
                            }
                            x = end
                        }
                    }
                }
                chords = Self.shadeImage(chordMask, width: cg.width, height: cg.height)
            }
            let wrap = { (image: CGImage?) in image.map { UIImage(cgImage: $0, scale: page.scale, orientation: page.imageOrientation) } }
            return Result(image: UIImage(cgImage: dark, scale: page.scale, orientation: page.imageOrientation),
                          shade: wrap(shade), chords: wrap(chords), watermarkCleaned: watermark)
        }.value
        if let result, let cg = result.image.cgImage {
            cache.setObject(Box(result), forKey: page, cost: cg.width * cg.height * 6)
        }
        return result
    }

    /// The words' ink: black where a lyric syllable is printed, clear
    /// elsewhere, the page's size — to colour the words on the dark page.
    /// Found with the chord reader's word finder, which takes a second or
    /// two a page, so made only when a word colour is chosen and kept.
    /// Nil on a page with no staff, where it cannot tell words apart.
    func lyricMask(_ page: UIImage) async -> UIImage? {
        if let done = lyricCache.object(forKey: page) { return done }
        let made = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let cg = page.cgImage, let gray = ScoreRecognition.grayscale(cg) else { return nil }
            let staves = ScoreRecognition.staves(in: cg).map(\.staff)
            guard !staves.isEmpty else { return nil }
            let words = ScoreChart.lyricWords(in: cg, staves: staves)
            guard !words.isEmpty else { return nil }
            let width = cg.width, height = cg.height
            var mask = [UInt8](repeating: 0, count: width * height)
            for word in words {
                // A pixel or two round the box, for the soft edge of a glyph.
                let x0 = max(0, Int(word.box.minX * CGFloat(width)) - 2), x1 = min(width - 1, Int(word.box.maxX * CGFloat(width)) + 2)
                let y0 = max(0, Int(word.box.minY * CGFloat(height)) - 2), y1 = min(height - 1, Int(word.box.maxY * CGFloat(height)) + 2)
                guard x1 >= x0, y1 >= y0 else { continue }
                for y in y0...y1 { for x in x0...x1 where gray[y * width + x] < 200 { mask[y * width + x] = 255 } }
            }
            return Self.shadeImage(mask, width: width, height: height)
                .map { UIImage(cgImage: $0, scale: page.scale, orientation: page.imageOrientation) }
        }.value
        if let made, let cg = made.cgImage { lyricCache.setObject(made, forKey: page, cost: cg.width * cg.height * 2) }
        return made
    }

    /// The page light on black, its colours kept: each channel becomes
    /// 255 − min − max + channel, which is an inversion followed by a half
    /// turn of hue — black to white, white to black, a grey to its
    /// opposite grey, a red mark still red. On the sRGB values as stored.
    static func inverted(_ page: CGImage) -> CGImage? {
        let width = page.width, height = page.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(page, in: CGRect(x: 0, y: 0, width: width, height: height))
        rgba.withUnsafeMutableBufferPointer { px in
            var i = 0
            while i < px.count {
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                let span = 255 - min(r, min(g, b)) - max(r, max(g, b))
                px[i] = UInt8(clamping: span + r); px[i + 1] = UInt8(clamping: span + g); px[i + 2] = UInt8(clamping: span + b)
                i += 4
            }
        }
        return context.makeImage()
    }

    /// Black, its alpha the mask. RGBA, not grey-and-alpha: a two-byte
    /// grey image laid over the page came out with every stroke under it
    /// hollowed — the words grey inside with white rims — on a large scan,
    /// where the system resampled the two-channel bitmap wrongly.
    private static func shadeImage(_ mask: [UInt8], width: Int, height: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) { bytes[i * 4 + 3] = mask[i] }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The page image, dark when 어둡게 보기 is on: the made dark page with its
/// staves shaded, or — for the moment before it is made — the page
/// filtered on screen, never a white flash on a dark stand.
struct DarkPageImage: View {
    let image: UIImage
    let dark: Bool

    @AppStorage(DarkPages.staffKey) private var staffLevel = 0.45
    @AppStorage(DarkPages.staffOnKey) private var shading = true
    @AppStorage(DarkPages.lyricTintKey) private var lyricTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.staffTintKey) private var staffTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.chordTintKey) private var chordTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.watermarkKey) private var watermark = false
    @State private var made: DarkPageRenderer.Result?
    @State private var lyrics: UIImage?

    var body: some View {
        Group {
            if !dark {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else if let made = (made?.watermarkCleaned == watermark ? made : nil) ?? DarkPageRenderer.shared.cached(image, watermark: watermark) {
                // Drawn with the better filter: with an overlay on it, the
                // page was composited offscreen and every stroke came out
                // hollow — grey inside, white-rimmed — on a large scan.
                Image(uiImage: made.image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .overlay {
                        // 색 강조: the colour laid on the ink the mask marks —
                        // the staves', the words' — then the staves shaded as
                        // dark as the knob says, over whatever colour they took.
                        if let tint = DarkTint(rawValue: staffTint), tint != .white, let shade = made.shade {
                            tint.color.mask { Image(uiImage: shade).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                                .allowsHitTesting(false)
                        }
                        if let tint = DarkTint(rawValue: chordTint), tint != .white, let chords = made.chords {
                            tint.color.mask { Image(uiImage: chords).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                                .allowsHitTesting(false)
                        }
                        if let tint = DarkTint(rawValue: lyricTint), tint != .white, let lyrics {
                            tint.color.mask { Image(uiImage: lyrics).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                                .allowsHitTesting(false)
                        }
                        if shading, staffLevel < 0.99, let shade = made.shade {
                            Image(uiImage: shade).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                                .opacity(1 - staffLevel)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                    .colorInvert().hueRotation(.degrees(180))
            }
        }
        .task(id: dark ? "\(ObjectIdentifier(image).hashValue)-\(watermark)" : nil) {
            guard dark else { return }
            made = await DarkPageRenderer.shared.render(image, watermark: watermark)
        }
        // The words' ink, found only once a word colour is chosen.
        .task(id: dark && lyricTint != DarkTint.white.rawValue ? ObjectIdentifier(image) : nil) {
            guard dark, lyricTint != DarkTint.white.rawValue else { return }
            lyrics = await DarkPageRenderer.shared.lyricMask(image)
        }
    }
}

/// 🌙 on the stand's header: 악보 어둡게 보기, where it is seen. It was in
/// 설정 and at the foot of the 저장·공유 menu, and could not be found.
/// Off, a tap turns it on; on, a tap opens the 오선·음표 밝기 knob, with
/// the way back to a light page beside it.
struct DarkPagesButton: View {
    @AppStorage(DarkPages.key) private var on = false
    @State private var adjusting = false

    var body: some View {
        Button {
            if on { adjusting = true } else { on = true }
        } label: {
            Image(systemName: on ? "moon.fill" : "moon")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 30)
                .background(on ? Color.accentColor.opacity(0.5) : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "오선·음표 밝기, 악보 밝게 보기" : "악보 어둡게 보기 (베타)")
        // White on the button only: set on the button, it reached the
        // popover's text, which then vanished on a light popover.
        .popover(isPresented: $adjusting) {
            DarkPagesPanel(onLight: { on = false; adjusting = false })
                .padding(16)
                .frame(width: 300)
                .preferredColorScheme(.dark)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The knob: whether the staves are shaded, and how far, so the chords
/// and words stand out. Seen on the page behind it as it moves.
struct DarkPagesPanel: View {
    var onLight: (() -> Void)?
    @AppStorage(DarkPages.staffKey) private var staffLevel = 0.45
    @AppStorage(DarkPages.staffOnKey) private var shading = true
    @AppStorage(DarkPages.chordTintKey) private var chordTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.lyricTintKey) private var lyricTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.staffTintKey) private var staffTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.watermarkKey) private var watermark = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 색 강조: a highlighter's colour for the chords, the words,
            // the staves — what a player reads first, in its own colour.
            Text("색 강조").font(.headline)
            tintRow("코드", $chordTint)
            tintRow("가사", $lyricTint)
            tintRow("오선·음표", $staffTint)
            Text("오선이 있는 악보에서 듭니다.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle(isOn: $shading) {
                Text("오선·음표 흐리게 (베타)").font(.headline)
            }
            HStack(spacing: 10) {
                Image(systemName: "music.note").foregroundStyle(.secondary)
                Slider(value: $staffLevel, in: DarkPages.staffRange)
                Image(systemName: "music.note").font(.title3)
            }
            .disabled(!shading)
            .opacity(shading ? 1 : 0.4)
            Text(shading
                 ? "오선과 음표를 흐리게 하면 코드와 가사가 더 잘 보입니다. 이상하게 보이는 악보면 끄세요."
                 : "악보를 그대로 어둡게 보여 줍니다.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            // Off unless asked: most charts have no logo, and on a scan the
            // rule can take grey it should not.
            Toggle(isOn: $watermark) {
                Text("워터마크 지우기 (베타)").font(.headline)
            }
            Text("악보 뒤에 옅게 찍힌 출판사 로고를 지웁니다. 로고가 있는 악보에서만 켜세요.")
                .font(.caption).foregroundStyle(.secondary)
            if let onLight {
                Button(action: onLight) {
                    Label("악보 밝게 보기", systemImage: "sun.max")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    /// One row: what it colours, and a swatch for each colour, the chosen
    /// one ringed.
    private func tintRow(_ title: String, _ chosen: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.subheadline).frame(width: 68, alignment: .leading)
            ForEach(DarkTint.allCases) { tint in
                Button { chosen.wrappedValue = tint.rawValue } label: {
                    Circle().fill(tint.color)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: chosen.wrappedValue == tint.rawValue ? 3 : 0))
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) \(tint.name)")
                .accessibilityAddTraits(chosen.wrappedValue == tint.rawValue ? .isSelected : [])
            }
        }
    }
}
