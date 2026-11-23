//
//  ScorePDF.swift
//  ScoreKit
//
//  Reading a PDF page with what the PDF itself says.
//
//  A PDF is more than a picture of a page. A chart typed in a word
//  processor or set in notation software carries its chords as text — the
//  letters exactly, where they stand — and a page scanned or photographed
//  carries an image of so many pixels, drawn so large. Every page used to
//  be drawn at 2× and read as pixels, which threw both away:
//  - a typed chart was read by recognising letters the file already had
//    (a lead sheet on a 콘티 of 2026-11-22: 59 chords set as text);
//  - a photo placed on a letter page with a margin round it was read
//    with the margin: Vision found 44 of its 61 chords, and 58 in the
//    photo alone.
//
//  So each page is read with the reader the PDF calls for, and the same
//  reader as before for everything it does not:
//  - chords set as text, outside any picture, are taken from the text.
//    Nothing is recognised, so nothing is misread, and a page with no
//    picture on it is not given to Vision at all;
//  - each picture is read alone — only its own part of the page, at the
//    scale the stand draws the page, or at its own pixels if it has fewer.
//    Never more pixels than before: it is where Vision looks that
//    changed, not how much it reads;
//  - a page with neither is drawn at 2× and read, as it always was.
//
//  The text is trusted only where it is plainly chords:
//  - a chord font is one whose words are mostly chords — the lyrics,
//    titles and credits are in fonts that are not;
//  - text inside a picture is ignored. A scanner's invisible OCR layer
//    is a guess at the same pixels, no better than reading them;
//  - a chord font with a word that starts like a chord and goes on in
//    glyphs no chord is written in — a notation font's own, 「D¨(„ˆˆ2)」
//    for D(add2) — is not trusted for any of the page: a chord read from
//    it could be silently wrong, so the page is read as pixels instead.
//    A plain chord the grammar does not know, 「C♯m7(9)」, is only left
//    out, as a read the grammar refuses always was.
//
//  Words are joined from characters by where they stand, not by the order
//  of the text: notation software sets a chord's root, its raised 7 and
//  its ♯ one glyph at a time, in an order of its own. The rule — a font's
//  glyphs and any accidental touching them on their line — is the one that
//  labelled 59,013 chords on MuseScore pages exactly (the vector-PDF
//  labels in the test data, outside the repository).
//
//  The text is read from the page's content stream itself (CGPDFScanner),
//  font by font. PDFKit's text says every glyph is Helvetica 12, so a
//  chord font could not be told from a lyric font by it.
//
//  PDFKit and CoreGraphics only, so the Tools/ benches run it on a Mac.
//

import Foundation
import CoreGraphics
import PDFKit

public enum ScorePDF {

    public typealias Found = ScoreRecognition.Found

    /// How a page was read, for the benches and the stand's notes.
    public enum Source: String { case text, picture, page }

    public struct Read {
        public let found: [Found]
        public let source: Source
        /// The scale the page was drawn at to be read, points to pixels;
        /// nil when nothing was drawn — every chord came from the text.
        public let readScale: CGFloat?
    }

    /// The chords of one page.
    /// - shown: the page as the stand shows it — drawn at `shownScale` —
    ///   reused when the page is read at that scale, and what chords taken
    ///   from the text are fitted to.
    public static func chords(on page: PDFPage, shown: CGImage?, shownScale: CGFloat = 2) -> Read {
        let crop = page.bounds(for: .cropBox)
        guard crop.width > 1, crop.height > 1 else { return Read(found: [], source: .page, readScale: nil) }
        // A turned page: what the text and the pictures say is in the
        // page's own frame, not the one shown. Rare enough to read as before.
        guard page.rotation % 360 == 0 else {
            return Read(found: pixels(page, scale: shownScale, shown: shown, shownScale: shownScale, enlargedBy: 1),
                        source: .page, readScale: shownScale)
        }
        let scan = PageScan.of(page)
        let large = charts(scan.pictures)
        let pictured = large.reduce(0) { $0 + $1.rect.width * $1.rect.height } >= 0.25
        let typed = textChords(scan, crop: crop, outside: pictured ? large.map(\.rect) : [])
        let fitted = typed.map { reads in reads.map { fit($0, to: shown) } } ?? []

        guard pictured else {
            if !fitted.isEmpty { return Read(found: fitted, source: .text, readScale: nil) }
            return Read(found: pixels(page, scale: shownScale, shown: shown, shownScale: shownScale, enlargedBy: 1),
                        source: .page, readScale: shownScale)
        }
        // Each picture read alone: its own part of the page, at the scale
        // the stand draws the page — or at its own pixels, if it has fewer.
        // Vision reads letters by their size in the whole image it is
        // given: a lead sheet on a 콘티 page, read with the margins round it,
        // gave 44 of 61 chords, alone 58. Drawn larger than 2× it gained
        // nothing, and 300 dpi scans lost a chord a page (2026-11-22).
        var read: [Found] = []
        var scales: [CGFloat] = []
        for picture in large {
            let scale = min(picture.pixelsPerPoint, shownScale)
            // A picture that is the whole page is the page as shown.
            let whole = picture.rect.minX < 0.001 && picture.rect.minY < 0.001
                && picture.rect.maxX > 0.999 && picture.rect.maxY > 0.999 && abs(scale - shownScale) < 0.01
            guard let image = whole ? (shown ?? render(page, scale: scale)) : render(page, scale: scale, region: picture.rect)
            else { continue }
            scales.append(scale)
            let r = picture.rect
            for item in ScoreRecognition.chords(in: image, enlargedBy: 1) {
                let box = CGRect(x: r.minX + item.box.minX * r.width, y: r.minY + item.box.minY * r.height,
                                 width: item.box.width * r.width, height: item.box.height * r.height)
                // Two pictures that overlap read what they share twice.
                guard !read.contains(where: { $0.original == item.original && $0.box.intersects(box) }) else { continue }
                read.append(Found(id: item.id, original: item.original, box: box, confidence: item.confidence))
            }
        }
        // Text outside the pictures, Vision inside them.
        let inside = read.filter { item in !fitted.contains { $0.box.intersects(item.box) } }
        return Read(found: fitted + inside, source: .picture, readScale: scales.max())
    }

    // MARK: - Drawing

    /// The page's crop box drawn on white, `scale` pixels to the point —
    /// or only `region` of it, normalised to the crop box from the top left.
    public static func render(_ page: PDFPage, scale: CGFloat, region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> CGImage? {
        let bounds = page.bounds(for: .cropBox)
        let points = CGSize(width: region.width * bounds.width, height: region.height * bounds.height)
        let width = Int((points.width * scale).rounded()), height = Int((points.height * scale).rounded())
        guard width > 0, height > 0, width * height <= 40_000_000,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: CGFloat(width) / points.width, y: CGFloat(height) / points.height)
        // The crop box is drawn from the origin; the region's corner there.
        context.translateBy(x: -region.minX * bounds.width, y: -(1 - region.maxY) * bounds.height)
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }

    private static func pixels(_ page: PDFPage, scale: CGFloat, shown: CGImage?, shownScale: CGFloat,
                               enlargedBy factor: CGFloat) -> [Found] {
        let image = abs(scale - shownScale) < 0.01 ? (shown ?? render(page, scale: scale)) : render(page, scale: scale)
        return image.map { ScoreRecognition.chords(in: $0, enlargedBy: factor) } ?? []
    }

    // MARK: - What the page draws

    /// An image the page draws: where (normalised to the crop box, from the
    /// top left) and how densely — its pixels to each point of the page.
    public struct Picture {
        public let rect: CGRect
        public let pixelsPerPoint: CGFloat
    }

    /// Every image the page draws, forms included. Only the dictionaries
    /// are read — the images are not decoded.
    public static func pictures(on page: PDFPage) -> [Picture] { PageScan.of(page).pictures }


    /// The pictures that hold a chart. A scan can come as a stack of
    /// strips, each a thirtieth of the page: pictures that touch are one.
    /// A logo is not a chart — each is a twentieth of the page or more; a
    /// 콘티 page can hold two charts side by side.
    static func charts(_ pictures: [Picture]) -> [Picture] {
        var merged: [Picture] = []
        for picture in pictures {
            var joined = picture
            var rest: [Picture] = []
            for other in merged {
                if other.rect.insetBy(dx: -0.005, dy: -0.005).intersects(joined.rect) {
                    joined = Picture(rect: other.rect.union(joined.rect),
                                     pixelsPerPoint: max(other.pixelsPerPoint, joined.pixelsPerPoint))
                } else {
                    rest.append(other)
                }
            }
            merged = rest + [joined]
        }
        return merged.filter { $0.rect.width * $0.rect.height >= 0.05 }
    }

    /// The chords set as text on a page, outside its pictures: nil when its
    /// text cannot be trusted, empty when it sets none.
    public static func textChords(on page: PDFPage) -> [Found]? {
        let scan = PageScan.of(page)
        let large = charts(scan.pictures)
        let pictured = large.reduce(0) { $0 + $1.rect.width * $1.rect.height } >= 0.25
        return textChords(scan, crop: page.bounds(for: .cropBox), outside: pictured ? large.map(\.rect) : [])
    }

    /// One glyph as the page sets it, in the page's space.
    fileprivate struct Glyph {
        let text: String
        /// The font's dictionary: the same font wherever it is named.
        let font: OpaquePointer
        /// Its em, and the point its baseline starts at and runs to.
        let size: CGFloat
        let x: CGFloat, y: CGFloat, advance: CGFloat
        /// Drawn as an accidental — ♯ or ♭ from any font, a music font's
        /// included — not a letter 「b」.
        let accidental: Bool
    }

    fileprivate final class Font {
        var unicode: [Int: String] = [:]
        var widths: [Int: CGFloat] = [:]
        var defaultWidth: CGFloat = 1000
        var twoByte = false
        /// Glyph space to text space: a thousandth, or a Type 3 font's own.
        var unit: CGFloat = 0.001
        var simple = true
    }

    /// One pass over the page's content: its pictures and its glyphs.
    fileprivate final class PageScan {
        let crop: CGRect
        var pictures: [Picture] = []
        var glyphs: [Glyph] = []

        private struct State {
            var ctm = CGAffineTransform.identity
            var font: Font?, fontKey: OpaquePointer?
            var size: CGFloat = 0, leading: CGFloat = 0, hscale: CGFloat = 1
            var charSpace: CGFloat = 0, wordSpace: CGFloat = 0, rise: CGFloat = 0, mode = 0
        }
        private var state = State()
        private var saved: [State] = []
        private var tm = CGAffineTransform.identity, tlm = CGAffineTransform.identity
        private var fonts: [OpaquePointer: Font] = [:]
        private var depth = 0

        init(crop: CGRect) { self.crop = crop }

        static func of(_ page: PDFPage) -> PageScan {
            let scan = PageScan(crop: page.bounds(for: .cropBox))
            guard let ref = page.pageRef else { return scan }
            let stream = CGPDFContentStreamCreateWithPage(ref)
            scan.run(stream)
            CGPDFContentStreamRelease(stream)
            scan.decode(page)
            return scan
        }

        /// A glyph whose font gives no Unicode for it — a ♯ drawn from a
        /// fallback font, say — asked of PDFKit, which reads more of a
        /// font than its ToUnicode map. One it cannot name either stays
        /// U+FFFD, and joins the word beside it (`words`), so that word is
        /// not trusted: an 「F♯m7」 whose ♯ was lost would read 「F」.
        private func decode(_ page: PDFPage) {
            for (k, glyph) in glyphs.enumerated() where glyph.text == "\u{FFFD}" {
                let rect = CGRect(x: glyph.x + glyph.advance * 0.3, y: glyph.y + glyph.size * 0.1,
                                  width: max(glyph.advance * 0.4, 0.5), height: glyph.size * 0.5)
                guard let found = page.selection(for: rect)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      found.count == 1, found != "\u{FFFD}" else { continue }
                glyphs[k] = Glyph(text: ScorePDF.spelled(found), font: glyph.font, size: glyph.size, x: glyph.x, y: glyph.y,
                                  advance: glyph.advance, accidental: ScorePDF.accidentals.contains(found))
            }
        }

        private func run(_ stream: CGPDFContentStreamRef) {
            let scanner = CGPDFScannerCreate(stream, PageScan.table, Unmanaged.passUnretained(self).toOpaque())
            CGPDFScannerScan(scanner)
            CGPDFScannerRelease(scanner)
        }

        private static func from(_ info: UnsafeMutableRawPointer?) -> PageScan {
            Unmanaged<PageScan>.fromOpaque(info!).takeUnretainedValue()
        }

        private static func numbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
            var values = [CGFloat](repeating: 0, count: count)
            for k in (0..<count).reversed() {
                var v: CGPDFReal = 0
                guard CGPDFScannerPopNumber(scanner, &v) else { return nil }
                values[k] = v
            }
            return values
        }

        private static func matrix(_ v: [CGFloat]) -> CGAffineTransform {
            CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        }

        /// Each callback a closure of its own: a C function pointer cannot
        /// carry the operator it was registered for.
        private static let table: CGPDFOperatorTableRef = {
            let table = CGPDFOperatorTableCreate()!
            CGPDFOperatorTableSetCallback(table, "q") { _, i in let scan = from(i); scan.saved.append(scan.state) }
            CGPDFOperatorTableSetCallback(table, "Q") { _, i in let scan = from(i); if let last = scan.saved.popLast() { scan.state = last } }
            CGPDFOperatorTableSetCallback(table, "cm") { s, i in
                let scan = from(i)
                if let v = numbers(s, 6) { scan.state.ctm = matrix(v).concatenating(scan.state.ctm) }
            }
            CGPDFOperatorTableSetCallback(table, "Do") { s, i in
                var name: UnsafePointer<CChar>?
                if CGPDFScannerPopName(s, &name), let name { from(i).draw(String(cString: name), s) }
            }
            CGPDFOperatorTableSetCallback(table, "BT") { _, i in let scan = from(i); scan.tm = .identity; scan.tlm = .identity }
            CGPDFOperatorTableSetCallback(table, "Tf") { s, i in
                var size: CGPDFReal = 0
                CGPDFScannerPopNumber(s, &size)
                var name: UnsafePointer<CChar>?
                guard CGPDFScannerPopName(s, &name), let name else { return }
                let scan = from(i)
                scan.state.size = size
                scan.setFont(String(cString: name), s)
            }
            CGPDFOperatorTableSetCallback(table, "Tc") { s, i in if let v = numbers(s, 1) { from(i).state.charSpace = v[0] } }
            CGPDFOperatorTableSetCallback(table, "Tw") { s, i in if let v = numbers(s, 1) { from(i).state.wordSpace = v[0] } }
            CGPDFOperatorTableSetCallback(table, "Tz") { s, i in if let v = numbers(s, 1) { from(i).state.hscale = v[0] / 100 } }
            CGPDFOperatorTableSetCallback(table, "TL") { s, i in if let v = numbers(s, 1) { from(i).state.leading = v[0] } }
            CGPDFOperatorTableSetCallback(table, "Ts") { s, i in if let v = numbers(s, 1) { from(i).state.rise = v[0] } }
            CGPDFOperatorTableSetCallback(table, "Tr") { s, i in
                if let v = numbers(s, 1), v[0].isFinite, abs(v[0]) < 100 { from(i).state.mode = Int(v[0]) }
            }
            CGPDFOperatorTableSetCallback(table, "Tm") { s, i in
                let scan = from(i)
                if let v = numbers(s, 6) { scan.tlm = matrix(v); scan.tm = scan.tlm }
            }
            CGPDFOperatorTableSetCallback(table, "Td") { s, i in
                let scan = from(i)
                if let v = numbers(s, 2) { scan.moveLine(v[0], v[1]) }
            }
            CGPDFOperatorTableSetCallback(table, "TD") { s, i in
                let scan = from(i)
                if let v = numbers(s, 2) { scan.state.leading = -v[1]; scan.moveLine(v[0], v[1]) }
            }
            CGPDFOperatorTableSetCallback(table, "T*") { _, i in from(i).nextLine() }
            CGPDFOperatorTableSetCallback(table, "Tj") { s, i in
                var string: CGPDFStringRef?
                if CGPDFScannerPopString(s, &string), let string { from(i).show(string) }
            }
            CGPDFOperatorTableSetCallback(table, "'") { s, i in
                var string: CGPDFStringRef?
                guard CGPDFScannerPopString(s, &string), let string else { return }
                let scan = from(i)
                scan.nextLine(); scan.show(string)
            }
            CGPDFOperatorTableSetCallback(table, "\"") { s, i in
                var string: CGPDFStringRef?
                guard CGPDFScannerPopString(s, &string), let string, let v = numbers(s, 2) else { return }
                let scan = from(i)
                scan.state.wordSpace = v[0]; scan.state.charSpace = v[1]
                scan.nextLine(); scan.show(string)
            }
            CGPDFOperatorTableSetCallback(table, "TJ") { s, i in
                var array: CGPDFArrayRef?
                guard CGPDFScannerPopArray(s, &array), let array else { return }
                let scan = from(i)
                for k in 0..<CGPDFArrayGetCount(array) {
                    var object: CGPDFObjectRef?
                    guard CGPDFArrayGetObject(array, k, &object), let object else { continue }
                    var string: CGPDFStringRef?
                    var number: CGPDFReal = 0
                    if CGPDFObjectGetValue(object, .string, &string), let string { scan.show(string) }
                    else if CGPDFObjectGetValue(object, .real, &number) {
                        scan.tm = CGAffineTransform(translationX: -number / 1000 * scan.state.size * scan.state.hscale, y: 0)
                            .concatenating(scan.tm)
                    }
                }
            }
            return table
        }()

        private func moveLine(_ x: CGFloat, _ y: CGFloat) {
            tlm = CGAffineTransform(translationX: x, y: y).concatenating(tlm); tm = tlm
        }

        private func nextLine() {
            tlm = CGAffineTransform(translationX: 0, y: -state.leading).concatenating(tlm); tm = tlm
        }

        // MARK: Pictures

        private func draw(_ name: String, _ scanner: CGPDFScannerRef) {
            let content = CGPDFScannerGetContentStream(scanner)
            guard let object = CGPDFContentStreamGetResource(content, "XObject", name) else { return }
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<CChar>?
            CGPDFDictionaryGetName(dictionary, "Subtype", &subtype)
            let ctm = state.ctm
            switch subtype.map({ String(cString: $0) }) {
            case "Image":
                var width: CGPDFInteger = 0, height: CGPDFInteger = 0
                guard CGPDFDictionaryGetInteger(dictionary, "Width", &width),
                      CGPDFDictionaryGetInteger(dictionary, "Height", &height), width > 0, height > 0 else { return }
                // The unit square, where the image is drawn.
                let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)]
                    .map { $0.applying(ctm) }
                let xs = corners.map(\.x), ys = corners.map(\.y)
                let drawn = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                let across = hypot(ctm.a, ctm.b), down = hypot(ctm.c, ctm.d)
                guard across > 0.5, down > 0.5 else { return }
                let shown = drawn.intersection(crop)
                guard !shown.isNull, shown.width > 0, shown.height > 0 else { return }
                pictures.append(Picture(
                    rect: CGRect(x: (shown.minX - crop.minX) / crop.width, y: (crop.maxY - shown.maxY) / crop.height,
                                 width: shown.width / crop.width, height: shown.height / crop.height),
                    pixelsPerPoint: min(CGFloat(width) / across, CGFloat(height) / down)))
            case "Form":
                guard depth < 8 else { return }
                var form = CGAffineTransform.identity
                var array: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(dictionary, "Matrix", &array), let array, CGPDFArrayGetCount(array) == 6 {
                    var v = [CGPDFReal](repeating: 0, count: 6)
                    for k in 0..<6 { CGPDFArrayGetNumber(array, k, &v[k]) }
                    form = PageScan.matrix(v)
                }
                var resources: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
                // A form without resources of its own takes its parent's: a
                // lookup its dictionary cannot answer goes on to `content`.
                let inner = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, content)
                let before = state, stack = saved, text = (tm, tlm)
                state.ctm = form.concatenating(ctm)
                depth += 1
                run(inner)
                depth -= 1
                state = before; saved = stack; (tm, tlm) = text
                CGPDFContentStreamRelease(inner)
            default:
                return
            }
        }

        // MARK: Text

        private func setFont(_ name: String, _ scanner: CGPDFScannerRef) {
            let content = CGPDFScannerGetContentStream(scanner)
            var dictionary: CGPDFDictionaryRef?
            guard let object = CGPDFContentStreamGetResource(content, "Font", name),
                  CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary else {
                state.font = nil; state.fontKey = nil; return
            }
            let key = dictionary.rawValue
            if fonts[key] == nil { fonts[key] = PageScan.load(dictionary) }
            state.font = fonts[key]; state.fontKey = key
        }

        private func show(_ string: CGPDFStringRef) {
            guard let font = state.font, let key = state.fontKey, let bytes = CGPDFStringGetBytePtr(string) else { return }
            let count = CGPDFStringGetLength(string)
            var codes: [Int] = []
            if font.twoByte {
                var i = 0
                while i + 1 < count { codes.append(Int(bytes[i]) << 8 | Int(bytes[i + 1])); i += 2 }
            } else {
                codes = (0..<count).map { Int(bytes[$0]) }
            }
            for code in codes {
                let trm = CGAffineTransform(a: state.size * state.hscale, b: 0, c: 0, d: state.size, tx: 0, ty: state.rise)
                    .concatenating(tm).concatenating(state.ctm)
                let width = (font.widths[code] ?? font.defaultWidth) * font.unit
                // Upright text only, and visible: render mode 3 is invisible
                // — a scanner's OCR layer — and 7 a clip.
                let size = hypot(trm.c, trm.d)
                if state.mode != 3, state.mode != 7, size >= 1, abs(trm.b) < 0.02 * abs(trm.a), abs(trm.c) < 0.02 * abs(trm.d), trm.d > 0 {
                    let raw = font.unicode[code] ?? (font.simple && (32..<127).contains(code) ? String(UnicodeScalar(UInt8(code))) : "\u{FFFD}")
                    let spelled = ScorePDF.spelled(raw)
                    if !spelled.isEmpty, !spelled.allSatisfy(\.isWhitespace) {
                        let origin = CGPoint.zero.applying(trm)
                        glyphs.append(Glyph(text: spelled, font: key, size: size, x: origin.x, y: origin.y,
                                            advance: width * trm.a,
                                            accidental: ScorePDF.accidentals.contains(raw)))
                    }
                }
                let space = code == 32 && !font.twoByte ? state.wordSpace : 0
                tm = CGAffineTransform(translationX: (width * state.size + state.charSpace + space) * state.hscale, y: 0)
                    .concatenating(tm)
            }
        }

        private static func load(_ dictionary: CGPDFDictionaryRef) -> Font {
            let font = Font()
            var subtype: UnsafePointer<CChar>?
            CGPDFDictionaryGetName(dictionary, "Subtype", &subtype)
            let kind = subtype.map { String(cString: $0) } ?? ""
            var toUnicode: CGPDFStreamRef?
            if CGPDFDictionaryGetStream(dictionary, "ToUnicode", &toUnicode), let toUnicode {
                var format = CGPDFDataFormat.raw
                if let data = CGPDFStreamCopyData(toUnicode, &format) as Data? {
                    PageScan.cmap(String(decoding: data, as: UTF8.self), into: font)
                }
            }
            if kind == "Type0" {
                font.twoByte = true; font.simple = false
                var descendants: CGPDFArrayRef?
                var cid: CGPDFDictionaryRef?
                if CGPDFDictionaryGetArray(dictionary, "DescendantFonts", &descendants), let descendants,
                   CGPDFArrayGetDictionary(descendants, 0, &cid), let cid {
                    var dw: CGPDFReal = 0
                    if CGPDFDictionaryGetNumber(cid, "DW", &dw) { font.defaultWidth = dw }
                    var w: CGPDFArrayRef?
                    if CGPDFDictionaryGetArray(cid, "W", &w), let w { PageScan.cidWidths(w, into: font) }
                }
            } else {
                var first: CGPDFInteger = 0
                CGPDFDictionaryGetInteger(dictionary, "FirstChar", &first)
                first = min(max(first, 0), 65535)
                var widths: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(dictionary, "Widths", &widths), let widths {
                    for k in 0..<CGPDFArrayGetCount(widths) {
                        var v: CGPDFReal = 0
                        if CGPDFArrayGetNumber(widths, k, &v) { font.widths[Int(first) + k] = v }
                    }
                }
                font.defaultWidth = 0
                if kind == "Type3" {
                    var matrix: CGPDFArrayRef?
                    var a: CGPDFReal = 0
                    if CGPDFDictionaryGetArray(dictionary, "FontMatrix", &matrix), let matrix, CGPDFArrayGetNumber(matrix, 0, &a) {
                        font.unit = a
                    }
                }
            }
            return font
        }

        private static func cidWidths(_ w: CGPDFArrayRef, into font: Font) {
            let n = CGPDFArrayGetCount(w)
            var i = 0
            while i < n {
                var first: CGPDFReal = 0
                // A file is not trusted to hold sane numbers: one NaN made
                // into an Int stops the app.
                guard CGPDFArrayGetNumber(w, i, &first), first.isFinite, first >= 0, first < 1_000_000 else { break }
                var list: CGPDFArrayRef?
                if CGPDFArrayGetArray(w, i + 1, &list), let list {
                    for k in 0..<CGPDFArrayGetCount(list) {
                        var v: CGPDFReal = 0
                        if CGPDFArrayGetNumber(list, k, &v) { font.widths[Int(first) + k] = v }
                    }
                    i += 2
                } else {
                    var last: CGPDFReal = 0, v: CGPDFReal = 0
                    guard CGPDFArrayGetNumber(w, i + 1, &last), CGPDFArrayGetNumber(w, i + 2, &v),
                          last.isFinite, last >= first, last - first < 65536 else { break }
                    for code in Int(first)...Int(last) { font.widths[code] = v }
                    i += 3
                }
            }
        }

        /// A ToUnicode CMap's bfchar and bfrange entries.
        private static func cmap(_ text: String, into font: Font) {
            func hexes(_ line: Substring) -> [Substring] {
                var out: [Substring] = []
                var rest = line[...]
                while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
                    out.append(rest[rest.index(after: open)..<close])
                    rest = rest[rest.index(after: close)...]
                }
                return out
            }
            func utf16(_ hex: Substring) -> [UInt16] {
                var units: [UInt16] = []
                var i = hex.startIndex
                while hex.distance(from: i, to: hex.endIndex) >= 4 {
                    let j = hex.index(i, offsetBy: 4)
                    units.append(UInt16(hex[i..<j], radix: 16) ?? 0)
                    i = j
                }
                return units
            }
            for part in text.components(separatedBy: "beginbfchar").dropFirst() {
                let block = part.components(separatedBy: "endbfchar")[0]
                let t = hexes(block[...])
                for k in stride(from: 0, to: t.count - 1, by: 2) {
                    if let code = Int(t[k], radix: 16) { font.unicode[code] = String(decoding: utf16(t[k + 1]), as: UTF16.self) }
                }
            }
            for part in text.components(separatedBy: "beginbfrange").dropFirst() {
                let block = part.components(separatedBy: "endbfrange")[0]
                for line in block.split(whereSeparator: \.isNewline) {
                    let t = hexes(line)
                    guard t.count >= 3, let lo = Int(t[0], radix: 16), let hi = Int(t[1], radix: 16),
                          hi >= lo, hi - lo < 65536 else { continue }
                    if line.contains("[") {
                        for (k, v) in t.dropFirst(2).enumerated() where lo + k <= hi {
                            font.unicode[lo + k] = String(decoding: utf16(v), as: UTF16.self)
                        }
                    } else {
                        let base = utf16(t[2])
                        guard let last = base.last else { continue }
                        for code in lo...hi {
                            var units = base
                            units[units.count - 1] = last &+ UInt16(truncatingIfNeeded: code - lo)
                            font.unicode[code] = String(decoding: units, as: UTF16.self)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Chords set as text

    private struct Word {
        var text: String
        /// Page space, origin bottom-left: the line's height, not the ink's.
        var box: CGRect
    }

    /// The chords of the chord fonts, outside `pictures` — boxes as the
    /// text sets them, normalised to the crop box from the top left. Nil
    /// when the text cannot be trusted for this page.
    fileprivate static func textChords(_ scan: PageScan, crop: CGRect, outside pictures: [CGRect]) -> [Found]? {
        func normalised(_ box: CGRect) -> CGRect {
            CGRect(x: (box.minX - crop.minX) / crop.width, y: (crop.maxY - box.maxY) / crop.height,
                   width: box.width / crop.width, height: box.height / crop.height)
        }
        let visible = scan.glyphs.filter { glyph in
            let at = CGPoint(x: (glyph.x - crop.minX) / crop.width, y: (crop.maxY - glyph.y) / crop.height)
            return (0...1).contains(at.x) && (0...1).contains(at.y) && !pictures.contains { $0.contains(at) }
        }
        var found: [Word] = []
        var others: [Word] = []
        for font in Set(visible.map(\.font)) {
            let own = visible.filter { $0.font == font }
            // A notation font — note heads, rests, clefs — sets its glyphs
            // in the private-use area.
            if own.filter({ $0.text.unicodeScalars.first.map(isPrivateUse) ?? false }).count * 2 > own.count { continue }
            let words = words(of: font, in: visible)
            let chords = words.filter { isChord($0.text) }
            guard chords.count >= 2, chords.count * 2 >= words.count else { others += words; continue }
            // A chord font: its chords, wherever they stand.
            if words.contains(where: garbled) { return nil }
            found += chords
        }
        // A chart typed in one font for chords and lyrics alike: its chord
        // lines are the lines with nothing but chords on them — 「(final:
        // Em)」 and 「x2」 allowed — and a lyric line has words.
        for line in lines(others) {
            let chords = line.filter { isChord($0.text) }
            guard !chords.isEmpty, line.allSatisfy({ chordLike($0.text) || isMarker($0.text) || garbled($0) }) else { continue }
            if line.contains(where: garbled) { return nil }
            found += chords
        }
        return found.map { Found(original: $0.text, box: normalised($0.box), confidence: 1) }.sorted { abs($0.box.minY - $1.box.minY) > 0.004 ? $0.box.minY < $1.box.minY : $0.box.minX < $1.box.minX }
    }

    /// Font by font, what the text holds — for the Tools/ probes.
    static func textReport(on page: PDFPage) -> String {
        let scan = PageScan.of(page)
        var lines = ["\(scan.glyphs.count) glyphs, \(Set(scan.glyphs.map(\.font)).count) fonts"]
        for font in Set(scan.glyphs.map(\.font)) {
            let own = scan.glyphs.filter { $0.font == font }
            let words = words(of: font, in: scan.glyphs)
            let chords = words.filter { isChord($0.text) }
            lines.append("  font \(own.count) glyphs size \(Int(own.map(\.size).max() ?? 0)): \(words.count) words, \(chords.count) chords, garbled \(words.filter(garbled).map(\.text).prefix(6)), unknown \(words.filter { chordLike($0.text) && !isChord($0.text) }.map(\.text).prefix(6)) | " + words.prefix(14).map(\.text).joined(separator: " "))
        }
        return lines.joined(separator: "\n")
    }

    /// Accidentals as the chord grammar spells them: Unicode's, and SMuFL's
    /// — MuseScore sets a chord's ♯ and ♭ from its music font.
    fileprivate static let accidentals: Set<String> = ["♯", "♭", "\u{E262}", "\u{E260}", "\u{ED62}", "\u{ED60}", "#"]

    fileprivate static func spelled(_ character: String) -> String {
        switch character {
        case "♯", "\u{E262}", "\u{ED62}": return "#"
        case "♭", "\u{E260}", "\u{ED60}": return "b"
        case "♮", "\u{E261}", "\u{ED61}": return ""
        default: return character
        }
    }

    /// How jazz charts write a quality, as the grammar spells it: a minor
    /// as a dash — 「E-7」, as one band sets every chart — and a major
    /// seventh as a triangle, 「CΔ7」. Read from pixels, the dash was lost
    /// and 「E-7」 became 「E7」.
    static func spelledChord(_ text: String) -> String {
        var word = text
        if let dash = word.range(of: #"^\(?[A-G][#b]?[-–−](?=$|[0-9/)(]|add|sus|maj)"#, options: .regularExpression) {
            word.replaceSubrange(word.index(before: dash.upperBound)..<dash.upperBound, with: "m")
        }
        if let triangle = word.range(of: #"^\(?[A-G][#b]?[Δ△]7?"#, options: .regularExpression) {
            let root = word[triangle].prefix { $0 != "Δ" && $0 != "△" }
            word.replaceSubrange(triangle, with: root + "maj7")
        }
        return word
    }

    private static func isPrivateUse(_ scalar: Unicode.Scalar) -> Bool { (0xE000..<0xF900).contains(scalar.value) }

    private static func isChord(_ text: String) -> Bool {
        ScoreChordText.parse(text) != nil || ScoreChordText.bassOnly(text) != nil
    }

    /// Words on one baseline in one column, left to right. A page set in
    /// two columns puts a chord line of one beside a lyric line of the
    /// other; the columns are told apart by the gutter no word crosses.
    private static func lines(_ words: [Word]) -> [[Word]] {
        let gutters = gutters(words)
        var lines: [[Word]] = []
        for word in words.sorted(by: { $0.box.minY > $1.box.minY }) {
            if let last = lines.last?.last, abs(last.box.minY - word.box.minY) <= 0.25 * min(last.box.height, word.box.height) {
                lines[lines.count - 1].append(word)
            } else {
                lines.append([word])
            }
        }
        return lines.flatMap { line -> [[Word]] in
            let columns = Dictionary(grouping: line) { word in gutters.filter { $0 < word.box.midX }.count }
            return columns.keys.sorted().map { key in columns[key]!.sorted { $0.box.minX < $1.box.minX } }
        }
    }

    /// Where the page's text leaves a gap down its whole height — a column
    /// gutter — at least two ems wide, between text on both sides.
    private static func gutters(_ words: [Word]) -> [CGFloat] {
        guard words.count > 1 else { return [] }
        let em = words.map(\.box.height).sorted()[words.count / 2]
        let spans = words.map { ($0.box.minX, $0.box.maxX) }.sorted { $0.0 < $1.0 }
        var out: [CGFloat] = []
        var reach = spans[0].1
        for span in spans.dropFirst() {
            if span.0 - reach >= 2 * em { out.append((span.0 + reach) / 2) }
            reach = max(reach, span.1)
        }
        return out
    }

    /// What a chord line holds besides chords: a label ending in a colon,
    /// a repeat count, a bar or a bracket.
    private static func isMarker(_ text: String) -> Bool {
        if text.hasSuffix(":") || text.hasSuffix(":)") { return true }
        if text.range(of: #"^\(?[xX×]?\d+[xX×]?\)?$"#, options: .regularExpression) != nil { return true }
        return text.allSatisfy { "|/-–—()[]%.:".contains($0) }
    }

    /// Starts like a chord, and what follows the letter is not text a
    /// chord is written in: a notation font's own glyphs, 「D¨(„ˆˆ2)」 for
    /// D(add2), 「F‗7」 for Fm7. A chord read from that font could be
    /// silently wrong.
    private static func garbled(_ word: Word) -> Bool {
        let bare = word.text.drop { "([".contains($0) }
        guard let first = bare.first, "ABCDEFG".contains(first) else { return false }
        let hangul = { (c: Character) in c.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) || (0x3130...0x318F).contains($0.value) } }
        return bare.dropFirst().contains { $0 == "\u{FFFD}" || (!$0.isASCII && !hangul($0)) }
    }

    /// A chord in plain text that the grammar does not know — 「C♯m7(9)」,
    /// 「E♭7(sus4)」: on a chord line it is a chord, not a lyric, but it is
    /// left out, as a read the grammar refuses is.
    private static func chordLike(_ text: String) -> Bool {
        if isChord(text) { return true }
        let bare = text.drop { "([".contains($0) }
        guard let first = bare.first, "ABCDEFG".contains(first) else { return false }
        let suffix = Set("0123456789mMajdinsugx+°ø△Δ-()/#b,")
        return bare.dropFirst().allSatisfy(suffix.contains)
    }

    /// One font's glyphs, with any accidental touching them on their line,
    /// joined into words by where they stand. A chord already whole does
    /// not take the letter after it — that is the next chord, however
    /// close.
    private static func words(of font: OpaquePointer, in glyphs: [Glyph]) -> [Word] {
        let pool = glyphs.filter { $0.font == font || $0.accidental || $0.text == "\u{FFFD}" }.sorted { $0.x < $1.x }
        var used = [Bool](repeating: false, count: pool.count)
        var out: [Word] = []
        func text(_ members: [Glyph]) -> String { members.sorted { $0.x < $1.x }.map(\.text).joined() }
        for start in pool.indices where !used[start] && pool[start].font == font && !pool[start].accidental
            && pool[start].text != "\u{FFFD}" {
            used[start] = true
            var members = [pool[start]]
            var right = pool[start].x + pool[start].advance
            while true {
                // Measured against the letter the word starts with: a raised
                // 7 or a small ♯ sits off its baseline, and smaller.
                let size = members.map(\.size).max() ?? 1
                let base = members[0].y
                let sofar = text(members)
                var best: (gap: CGFloat, index: Int)?
                var k = lowerBound(pool, right - 0.05 * size)
                while k < pool.count, pool[k].x <= right + 0.6 * size {
                    defer { k += 1 }
                    guard !used[k] else { continue }
                    let next = pool[k]
                    let gap = next.x - right
                    guard gap >= -0.05 * size, abs(next.y - base) <= 0.7 * size else { continue }
                    let limit: CGFloat = next.text.first.map { "/)".contains($0) } == true
                        || sofar.last.map { "/(".contains($0) } == true ? 0.6
                        : next.accidental || next.text == "\u{FFFD}" ? 0.25 : 0.12
                    guard gap <= limit * size else { continue }
                    if let first = next.text.first, "ABCDEFG".contains(first), isChord(sofar),
                       sofar.last.map({ "/(".contains($0) }) != true { continue }
                    if best == nil || gap < best!.gap { best = (gap, k) }
                }
                guard let pick = best else { break }
                used[pick.index] = true
                members.append(pool[pick.index])
                right = max(right, pool[pick.index].x + pool[pick.index].advance)
            }
            // The line the word stands on: from a third of an em below its
            // baseline to 0.85 above, in the size of the letter it starts
            // with — the ink is found inside it (`fit`).
            let size = members[0].size
            let left = members.map(\.x).min() ?? 0
            let base = members[0].y
            out.append(Word(text: spelledChord(text(members)),
                            box: CGRect(x: left, y: base - 0.3 * size, width: right - left, height: 1.15 * size)))
        }
        return out
    }

    private static func lowerBound(_ pool: [Glyph], _ x: CGFloat) -> Int {
        var lo = 0, hi = pool.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if pool[mid].x < x { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    // MARK: - Boxes to the ink

    /// A chord taken from the text, in the box a chord read from the
    /// pixels would have: as wide as its ink, an em high — from a fifth of
    /// an em below its baseline. The stand sizes a new chord by the box's
    /// height as by an em (ScoreLayout), so a box only as tall as the ink
    /// of 「G」 drew every transposed chord at seven tenths of the size.
    ///
    /// Comes in as the line the word stands on (`words`): from a third of
    /// an em below the baseline to 0.85 above it, as wide as its advances.
    /// The ink is looked for between the baseline and the capitals only,
    /// clear of a lyric below or a stem above.
    private static func fit(_ item: Found, to image: CGImage?) -> Found {
        let em = item.box.height / 1.15
        let line = item.box
        var left = line.minX, right = line.maxX
        if let image {
            // An em is a share of the page's height; across, the same
            // points are this share of its width.
            let across = 0.08 * em * CGFloat(image.height) / CGFloat(max(image.width, 1))
            let zone = CGRect(x: line.minX - across, y: line.minY + 0.10 * em, width: line.width + 2 * across, height: 0.70 * em)
            if let ink = inkColumns(in: zone, of: image) { left = ink.lowerBound; right = ink.upperBound }
        }
        return Found(id: item.id, original: item.original,
                     box: CGRect(x: left, y: line.minY + 0.05 * em, width: max(right - left, 0.001), height: em),
                     confidence: item.confidence)
    }

    /// The first and last columns with ink in `zone` (normalised, from the
    /// top left), normalised.
    private static func inkColumns(in zone: CGRect, of image: CGImage) -> ClosedRange<CGFloat>? {
        let width = image.width, height = image.height
        let region = CGRect(x: zone.minX * CGFloat(width), y: zone.minY * CGFloat(height),
                            width: zone.width * CGFloat(width), height: zone.height * CGFloat(height))
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !region.isNull, region.width >= 2, region.height >= 1, let crop = image.cropping(to: region) else { return nil }
        let w = crop.width, h = crop.height
        var gray = [UInt8](repeating: 255, count: w * h)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var minX = w, maxX = -1
        for y in 0..<h {
            for x in 0..<w where gray[y * w + x] < 150 { minX = min(minX, x); maxX = max(maxX, x) }
        }
        guard maxX >= minX else { return nil }
        return (region.minX + CGFloat(minX)) / CGFloat(width)...(region.minX + CGFloat(maxX + 1)) / CGFloat(width)
    }
}
