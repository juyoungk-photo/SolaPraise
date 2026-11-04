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
//  가사 외 흐리게: what a player reads is the words — the lyrics, the
//  title, 「Chorus」 — and the chords. Those are found on the page (the
//  chord reader's word finder, Vision) and everything else printed is
//  shaded to a grey the player chooses: the staves, the notes, a volta, a
//  page number. It was the other way about — the staves found and shaded,
//  the rest left — and a dynamic, a bracket, a mark the finder did not
//  know stayed bright among the words. A page with no staff, a lyric
//  sheet, has nothing to shade.
//
//  Two steps, since finding the words is a Vision pass of its own: the
//  dark page comes with the staves shaded (StaffShade.mask, at once), and
//  the shade of all but the words takes its place when they are found. The
//  printed chords are never shaded: read, the chords drawn over them
//  cover them; before that, they are what the player has. Still a beta,
//  so it has its own switch beside its knob: a chart whose words it
//  misses can be shown plain.
//

import SwiftUI

enum DarkPages {
    static let key = "score.darkPages"
    /// How bright all but the words stays in the dark: 1 as the words,
    /// down to a faint grey.
    static let staffKey = "score.darkStaffLevel"
    static let staffRange: ClosedRange<Double> = 0.2...1
    /// Whether anything is shaded at all.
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
        /// strength until the words are read (`Detail`). Nil on a page
        /// with no staff.
        let shade: UIImage?
        /// Whether the watermark was taken off: a page made one way is not
        /// shown when the other is asked for.
        let watermarkCleaned: Bool
    }

    /// What the words' reading gives, seconds after the page.
    struct Detail {
        /// Black where everything printed but the words and the chords is
        /// — the shade of 가사 외 흐리게 — the page's size.
        let shade: UIImage
        /// Black where the lyrics' own ink is, to colour them. Nil when no
        /// lyric was read.
        let lyrics: UIImage?
    }

    /// What is worked out from a page once and kept — the slow parts,
    /// small enough to write down: a scanner's frame, the staves, and the
    /// lines a player reads (a Vision pass, the slowest of all). On disk
    /// under the page's own key, so a chart opened again, even after the
    /// app was relaunched, shows its dark page and its shade at once;
    /// the user saw the shade arrive late on every opening, and the
    /// frame's white line before the page was made.
    struct Analysis: Codable {
        /// 2: the frame found deeper and taken a safe margin further in.
        static let version = 2
        var version = Self.version
        var frame = ScanEdges.Frame()
        var staves: [Staff] = []
        /// Nil until the words are looked for.
        var lines: ScoreChart.ReadableLines?
        struct Staff: Codable { var band: CGRect; var staff: CGRect }
        var pairs: [(band: CGRect, staff: CGRect)] { staves.map { ($0.band, $0.staff) } }
    }

    /// By the page image itself — the fast lookup from a view's body —
    /// and by the page's key, which outlives the image: a chart read
    /// again is a new image of the same page.
    private let cache = NSCache<UIImage, Box>()
    private let byKey = NSCache<NSString, Box>()
    private let detailCache = NSCache<UIImage, DetailBox>()
    private let detailByKey = NSCache<NSString, DetailBox>()
    private final class Box { let result: Result; init(_ r: Result) { result = r } }
    private final class DetailBox { let detail: Detail; init(_ d: Detail) { detail = d } }
    private var analyses: [String: Analysis] = [:]
    private let lock = NSLock()

    /// A dark page is the page's size in colour, its shade a quarter of
    /// that: kept within a few charts' worth.
    private init() {
        cache.totalCostLimit = 300 * 1024 * 1024
        byKey.totalCostLimit = 300 * 1024 * 1024
        detailByKey.totalCostLimit = 200 * 1024 * 1024
    }

    func cached(_ page: UIImage, watermark: Bool) -> Result? {
        guard let result = cache.object(forKey: page)?.result, result.watermarkCleaned == watermark else { return nil }
        return result
    }

    /// The page's key: its size and a hash over its grey, every 61st
    /// pixel — the same page read again from its file has the same key,
    /// another page or another scan of it does not.
    static func key(gray: [UInt8], width: Int, height: Int) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        var i = 0
        while i < gray.count {
            hash = (hash ^ UInt64(gray[i])) &* 0x100000001b3
            i += 61
        }
        return "\(width)x\(height)-\(String(hash, radix: 16))"
    }

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("DarkPages", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// The analysis kept for a key: in memory, else on disk.
    private func analysis(for key: String) -> Analysis? {
        lock.lock(); defer { lock.unlock() }
        if let known = analyses[key] { return known }
        guard let data = try? Data(contentsOf: Self.folder.appendingPathComponent(key + ".json")),
              let read = try? JSONDecoder().decode(Analysis.self, from: data), read.version == Analysis.version else { return nil }
        analyses[key] = read
        return read
    }

    private func store(_ analysis: Analysis, for key: String) {
        lock.lock(); analyses[key] = analysis; lock.unlock()
        if let data = try? JSONEncoder().encode(analysis) {
            try? data.write(to: Self.folder.appendingPathComponent(key + ".json"), options: .atomic)
        }
    }

    /// The page's grey, its key and its analysis — the frame and the
    /// staves found now if never before.
    private func prepare(_ cg: CGImage) -> (gray: [UInt8], key: String, analysis: Analysis)? {
        guard let raw = ScoreRecognition.grayscale(cg) else { return nil }
        let key = Self.key(gray: raw, width: cg.width, height: cg.height)
        var analysis = self.analysis(for: key)
        if analysis == nil {
            var made = Analysis()
            made.frame = ScanEdges.frame(gray: raw, width: cg.width, height: cg.height)
            made.staves = ScoreRecognition.staves(in: cg).map { Analysis.Staff(band: $0.band, staff: $0.staff) }
            store(made, for: key)
            analysis = made
        }
        guard let analysis else { return nil }
        return (ScanEdges.erased(raw, width: cg.width, height: cg.height, frame: analysis.frame), key, analysis)
    }

    /// A page's key and its staves, as kept with its analysis — found now,
    /// and kept, if never before: what reading its lyrics needs
    /// (PageLyricStore), without making a dark page. Off the main thread.
    func keyAndStaves(_ cg: CGImage) -> (key: String, staves: [CGRect])? {
        guard let ready = prepare(cg) else { return nil }
        return (ready.key, ready.analysis.staves.map(\.staff))
    }

    /// The dark page alone, before its shade: a frame or two sooner than
    /// `render`, for the moment the page is first shown — the filter the
    /// view shows until then cannot take a scanner's frame off.
    /// Nothing else is worked out first — not the staves, not the key —
    /// so it comes in a frame or two, the frame already black.
    func base(_ page: UIImage, watermark: Bool) async -> Result? {
        if let done = cached(page, watermark: watermark) { return done }
        return await Task.detached(priority: .userInitiated) { () -> Result? in
            guard let cg = page.cgImage, let gray = ScoreRecognition.grayscale(cg) else { return nil }
            let frame = ScanEdges.frame(gray: gray, width: cg.width, height: cg.height)
            guard let dark = Self.inverted(cg, blanking: frame) else { return nil }
            return Result(image: UIImage(cgImage: dark, scale: page.scale, orientation: page.imageOrientation),
                          shade: nil, watermarkCleaned: watermark)
        }.value
    }

    func render(_ page: UIImage, watermark: Bool) async -> Result? {
        if let done = cached(page, watermark: watermark) { return done }
        let result = await Task.detached(priority: .userInitiated) { () -> Result? in
            guard let cg = page.cgImage, let ready = self.prepare(cg) else { return nil }
            let cacheKey = "\(ready.key)-\(watermark)" as NSString
            if let done = self.byKey.object(forKey: cacheKey)?.result { return done }
            let gray = ready.gray, frame = ready.analysis.frame
            // A publisher's grey logo across the page goes first, when
            // asked: inverted it would be a slab over the words
            // (WatermarkClean). A scanner's black frame along an edge
            // would invert to a white line round the page: paper for
            // everything judged from the grey, black on the dark page.
            let source = !watermark ? cg
                : WatermarkClean.mask(gray: gray, width: cg.width, height: cg.height).flatMap { WatermarkClean.cleaned(cg, mask: $0, gray: gray) } ?? cg
            guard let dark = Self.inverted(source, blanking: frame) else { return nil }
            let staves = ready.analysis.pairs
            var shade: CGImage?
            if !staves.isEmpty {
                let masks = Self.masks(gray: gray, cg: cg, staves: staves)
                shade = Self.shadeImage(masks.staff, width: cg.width, height: cg.height)
            }
            let wrap = { (image: CGImage?) in image.map { UIImage(cgImage: $0, scale: page.scale, orientation: page.imageOrientation) } }
            let result = Result(image: UIImage(cgImage: dark, scale: page.scale, orientation: page.imageOrientation),
                                shade: wrap(shade), watermarkCleaned: watermark)
            self.byKey.setObject(Box(result), forKey: cacheKey, cost: cg.width * cg.height * 6)
            return result
        }.value
        if let result, let cg = result.image.cgImage {
            cache.setObject(Box(result), forKey: page, cost: cg.width * cg.height * 6)
        }
        return result
    }

    /// The staff's ink and the printed chords' ink, each 255 where it is:
    /// the chords are the ink in the strip above each staff that the
    /// staff's own ink does not reach — not the measure number over the
    /// clef, and not a volta's bracket, a stroke longer than two staff
    /// spacings.
    private static func masks(gray: [UInt8], cg: CGImage, staves: [(band: CGRect, staff: CGRect)]) -> (staff: [UInt8], chords: [UInt8]) {
        let staffMask = StaffShade.mask(gray: gray, width: cg.width, height: cg.height, staves: staves.map(\.staff))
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
        return (staffMask, chordMask)
    }

    /// The shade of all but the words, and the words' own ink, once the
    /// words are found: one Vision pass over the page for the lines a
    /// player reads (ScoreChart.readableLines), a third of a second.
    /// Made only when the shade or a word colour is asked for, and kept.
    /// Nil on a page with no staff, or where no line at all was read —
    /// there the staff shade stands.
    /// The words' layer, if made already: drawn with the page from its
    /// first frame — one made ahead for the next song comes in with it.
    func cachedDetail(_ page: UIImage) -> Detail? { detailCache.object(forKey: page)?.detail }

    func detail(for page: UIImage) async -> Detail? {
        if let done = detailCache.object(forKey: page) { return done.detail }
        // Behind the dark pages themselves: the shade can come a moment
        // later, the page cannot.
        let made = await Task.detached(priority: .utility) { () -> Detail? in
            guard let cg = page.cgImage, let ready = self.prepare(cg) else { return nil }
            if let done = self.detailByKey.object(forKey: ready.key as NSString)?.detail { return done }
            let gray = ready.gray
            let staves = ready.analysis.pairs
            guard !staves.isEmpty else { return nil }
            // The lines as kept, or found now and kept.
            let lines: ScoreChart.ReadableLines
            if let kept = ready.analysis.lines {
                lines = kept
            } else {
                lines = ScoreChart.readableLines(in: cg, staves: staves.map(\.staff))
                var analysis = ready.analysis
                analysis.lines = lines
                self.store(analysis, for: ready.key)
            }
            guard !lines.isEmpty else { return nil }
            let width = cg.width, height = cg.height
            let masks = Self.masks(gray: gray, cg: cg, staves: staves)
            // A lyric row is spared across the whole page: a syllable at
            // either end that Vision missed stays bright with the rest. A
            // row between two staves holds nothing else but the next
            // staff's chords, where they share a height — kept anyway.
            let rows = lines.lyricRows.map { CGRect(x: 0, y: $0.minY, width: 1, height: $0.height) }
            let shade = StaffShade.allButWords(gray: gray, width: width, height: height, keep: lines.kept + rows, spare: masks.chords)
            guard let shadeImage = Self.shadeImage(shade, width: width, height: height) else { return nil }
            let wrap = { (image: CGImage?) in image.map { UIImage(cgImage: $0, scale: page.scale, orientation: page.imageOrientation) } }
            // The lyrics' ink, for their colour: the rows as read, not
            // across the page — there the clef's tail took the colour.
            let lyrics = lines.lyricRows.isEmpty ? nil
                : Self.shadeImage(StaffShade.inkWithin(gray: gray, width: width, height: height, boxes: lines.lyricRows), width: width, height: height)
            let detail = Detail(shade: wrap(shadeImage)!, lyrics: wrap(lyrics))
            self.detailByKey.setObject(DetailBox(detail), forKey: ready.key as NSString, cost: width * height * 8)
            return detail
        }.value
        if let made, let cg = made.shade.cgImage { detailCache.setObject(DetailBox(made), forKey: page, cost: cg.width * cg.height * 8) }
        return made
    }

    /// The page light on black, its colours kept: each channel becomes
    /// 255 − min − max + channel, which is an inversion followed by a half
    /// turn of hue — black to white, white to black, a grey to its
    /// opposite grey, a red mark still red. On the sRGB values as stored.
    /// The pixels of `blanking`, a scanner's frame, come out black.
    static func inverted(_ page: CGImage, blanking frame: ScanEdges.Frame = .init()) -> CGImage? {
        let width = page.width, height = page.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // White beneath: a transparent pixel — the half-covered last row of
        // a page enlarged to a fractional height — would be drawn black and
        // inverted into a light line.
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(page, in: CGRect(x: 0, y: 0, width: width, height: height))
        rgba.withUnsafeMutableBufferPointer { px in
            var i = 0
            while i < px.count {
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                let span = 255 - min(r, min(g, b)) - max(r, max(g, b))
                px[i] = UInt8(clamping: span + r); px[i + 1] = UInt8(clamping: span + g); px[i + 2] = UInt8(clamping: span + b)
                i += 4
            }
            ScanEdges.forEachPixel(of: frame, width: width, height: height) { p in
                px[p * 4] = 0; px[p * 4 + 1] = 0; px[p * 4 + 2] = 0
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
/// staves shaded, or — for the moment before it is made — black, the
/// page's size: never a white flash on a dark stand.
struct DarkPageImage: View {
    let image: UIImage
    let dark: Bool

    @AppStorage(DarkPages.staffKey) private var staffLevel = 0.45
    @AppStorage(DarkPages.staffOnKey) private var shading = true
    @AppStorage(DarkPages.lyricTintKey) private var lyricTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.staffTintKey) private var staffTint = DarkTint.white.rawValue
    @AppStorage(DarkPages.watermarkKey) private var watermark = false
    @State private var made: DarkPageRenderer.Result?
    @State private var detail: DarkPageRenderer.Detail?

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
                        // the staves', the words' — then all but the words
                        // shaded as dark as the knob says, over whatever
                        // colour they took. The staves alone until the words
                        // are read.
                        let detail = self.detail ?? DarkPageRenderer.shared.cachedDetail(image)
                        let shade = detail?.shade ?? made.shade
                        if let tint = DarkTint(rawValue: staffTint), tint != .white, let shade {
                            tint.color.mask { Image(uiImage: shade).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                                .allowsHitTesting(false)
                        }
                        if let tint = DarkTint(rawValue: lyricTint), tint != .white, let lyrics = detail?.lyrics {
                            tint.color.mask { Image(uiImage: lyrics).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                                .allowsHitTesting(false)
                        }
                        if shading, staffLevel < 0.99, let shade {
                            Image(uiImage: shade).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                                .opacity(1 - staffLevel)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                // Black, the page's size, for the moment before the dark
                // page is made — a tenth of a second. The page filtered on
                // screen stood here, and showed a scanner's black frame or
                // a photo's black padding as a white band round the page.
                Color.black.aspectRatio(image.size, contentMode: .fit)
            }
        }
        .task(id: dark ? "\(ObjectIdentifier(image).hashValue)-\(watermark)" : nil) {
            guard dark else { return }
            // The page first, its shade a moment after — unless both are
            // already made.
            #if DEBUG
            HitchLog.mark("dark \(Int(image.size.width))x\(Int(image.size.height)) cached=\(DarkPageRenderer.shared.cached(image, watermark: watermark) != nil)")
            #endif
            // The quick page only if the whole one is not there in a moment:
            // two large pages swapped in a tenth of a second apart cost two
            // dropped frames, and a page made ahead (the next song's) shows
            // whole at once.
            let full = Task { await DarkPageRenderer.shared.render(image, watermark: watermark) }
            if DarkPageRenderer.shared.cached(image, watermark: watermark) == nil {
                let quick = Task { await DarkPageRenderer.shared.base(image, watermark: watermark) }
                try? await Task.sleep(for: .milliseconds(120))
                if DarkPageRenderer.shared.cached(image, watermark: watermark) == nil, let page = await quick.value {
                    made = page
                    #if DEBUG
                    HitchLog.mark("dark base shown")
                    #endif
                }
            }
            made = await full.value
            #if DEBUG
            HitchLog.mark("dark rendered")
            #endif
        }
        // The words, read only when the shade or a word colour asks for them.
        .task(id: dark && (shading || lyricTint != DarkTint.white.rawValue) ? ObjectIdentifier(image) : nil) {
            guard dark, shading || lyricTint != DarkTint.white.rawValue else { return }
            detail = await DarkPageRenderer.shared.detail(for: image)
            #if DEBUG
            HitchLog.mark("dark detail")
            #endif
        }
    }
}

/// 🌙 on the stand's header: 악보 어둡게 보기, where it is seen. It was in
/// 설정 and at the foot of the 저장·공유 menu, and could not be found.
/// Off, a tap turns it on; on, a tap opens the 가사 외 흐리게 knob, with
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
        .accessibilityLabel(on ? "가사 외 흐리게, 악보 밝게 보기" : "악보 어둡게 보기 (베타)")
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

/// The knob: whether all but the words is shaded, and how far, so the
/// chords and words stand out. Seen on the page behind it as it moves.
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
                Text("가사 외 흐리게 (베타)").font(.headline)
            }
            HStack(spacing: 10) {
                Image(systemName: "music.note").foregroundStyle(.secondary)
                Slider(value: $staffLevel, in: DarkPages.staffRange)
                Image(systemName: "music.note").font(.title3)
            }
            .disabled(!shading)
            .opacity(shading ? 1 : 0.4)
            Text(shading
                 ? "가사·제목·구조 표시와 코드만 남기고 오선·음표 등 나머지를 흐리게 합니다. 가사를 찾기 전에는 오선·음표만 흐려집니다. 가사를 못 찾는 악보면 끄세요."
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
