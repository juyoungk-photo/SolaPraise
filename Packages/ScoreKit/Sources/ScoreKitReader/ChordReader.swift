//
//  ChordReader.swift
//  SolaPraise
//
//  Reads the chords in the strip above a staff with a learned model.
//
//  WHY THIS EXISTS: the reader before it (ChordGlyphs) cut a strip into
//  symbols and told ♭ from ♯ from a letter by hand-written pixel rules —
//  「ink in the top 15% of the right upright」. Tuned on the few charts it
//  had seen, it broke on the next font: a bold 「b」-shaped ♭ came out as
//  a ♯ (2026-11-08), and redrawing a chart at the same size moved its score
//  from 50 to 44 of 50. The model has learned the shapes from strips drawn
//  in hundreds of faces and printings (Tools/ml/chordgen.py, train.py).
//
//  The model reads the strip whole, and for every two pixels across gives
//  how likely each character is there. Two things are made of that here:
//
//  1. WHAT IT SAYS — decoded only into what chords can be: a root, an
//     accidental, a quality ScoreChordText knows, a bass. A row of glyphs
//     that would read 「Gm7)F」 cannot come out. Once the page's key is
//     known, a chord that fits it is preferred where the glyphs leave a
//     real doubt — a smudged ♭ in F major is B♭ before it is B — but never
//     over a clearly printed one: a sure glyph outweighs any preference.
//  2. WHERE IT IS — each character comes out at the columns it was printed
//     in; a chord's box is its characters' columns, fitted to the ink.
//
//  Judged on real charts by Tools/bench-score-ocr.swift; never trained on
//  them.
//

import Foundation
import CoreML
import CoreGraphics
import ImageIO

enum ChordReader {

    /// What the model's outputs mean, after CTC's blank at 0. The same
    /// string as Tools/ml/train.py.
    static let alphabet: [Character] = Array(" #()+/0123456789ABCDEFGMabdgijmnsuø°")
    /// The strip's height as the model sees it.
    static let height = 64

    struct Reading {
        let text: String
        /// In the strip's pixels, origin top-left.
        let box: CGRect
        let confidence: Float
    }

    /// What the model said about one strip, kept so the strip can be
    /// decoded again once the whole page's key is known.
    struct Columns {
        /// Per column (two model pixels), log-probabilities over blank +
        /// alphabet.
        let logProbs: [[Float]]
        /// Strip pixels per column.
        let scale: CGFloat
        let width: Int
        let height: Int
        let gray: [UInt8]
        /// The first row of the staff under the strip (its top line), or
        /// the strip's height when none is in it. Chords stand above it.
        let staffTop: Int
    }

    /// Where the compiled model is: the package's own resource bundle when
    /// built as ScoreKit; the main bundle when these sources are compiled
    /// on their own (the Tools/ checks), where it is not found.
    private static var bundle: Bundle {
        #if SWIFT_PACKAGE
        return Bundle.module
        #else
        return Bundle.main
        #endif
    }

    /// The compiled model: the app's own; for the tools on the Mac, the one
    /// named by CHORDREADER_MODEL, else the repository's. CHORDREADER_OFF
    /// turns it off, to compare with the reader it replaced.
    private static let model: MLModel? = {
        let env = ProcessInfo.processInfo.environment
        if env["CHORDREADER_OFF"] != nil { return nil }
        let configuration = MLModelConfiguration()
        #if targetEnvironment(simulator)
        // The simulator has no GPU engine for it; asked for one, the model
        // ran and gave back a constant (2026-11-09).
        configuration.computeUnits = .cpuOnly
        #else
        configuration.computeUnits = .all
        #endif
        var url = env["CHORDREADER_MODEL"].map { URL(fileURLWithPath: $0) }
            ?? bundle.url(forResource: "ChordStripModel", withExtension: "mlmodelc")
        #if os(macOS)
        // The checks and benches on the Mac have no app bundle: they read
        // with the repository's own model, so they test what the app runs.
        // Run from the repository root.
        let package = URL(fileURLWithPath: "Packages/ScoreKit/Sources/ScoreKitReader/Resources/ChordStripModel.mlpackage")
        if url == nil, FileManager.default.fileExists(atPath: package.path) {
            url = try? MLModel.compileModel(at: package)
        }
        #endif
        return url.flatMap { try? MLModel(contentsOf: $0, configuration: configuration) }
    }()

    static var isAvailable: Bool { model != nil }

    nonisolated(unsafe) private static var dumped = 0

    // MARK: - Running the model

    /// blank: how many of the strip's columns, from the left, to paint out
    /// first — what stands left of its staff, which is no chord. Painted,
    /// not cropped: the model reads a strip moved by a pixel a little
    /// differently, and a crop moved 「E♭/B♭」 into 「E♭」 「/B♭」.
    static func columns(strip: CGImage, blank: Int = 0) -> Columns? {
        guard let model, strip.width >= 8, strip.height >= 4,
              var gray = grayscale(strip) else { return nil }
        let blank = min(max(0, blank), strip.width)
        for y in 0..<strip.height {
            for x in 0..<blank { gray[y * strip.width + x] = 255 }
        }
        var w = max(32, Int((CGFloat(strip.width) * CGFloat(height) / CGFloat(strip.height)).rounded()))
        w = min(w + w % 2, 4096)
        var pixels = [UInt8](repeating: 255, count: w * height)
        guard let context = CGContext(data: &pixels, width: w, height: height, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(strip, in: CGRect(x: 0, y: 0, width: w, height: height))
        if blank > 0 {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(blank) * CGFloat(w) / CGFloat(strip.width),
                                height: CGFloat(height)))
        }
        // CHORDREADER_DUMP=<dir>: each strip as the model sees it, to look at.
        if let dir = ProcessInfo.processInfo.environment["CHORDREADER_DUMP"], let seen = context.makeImage() {
            dumped += 1
            let url = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "strip-%03d.png", dumped))
            if let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(file, seen, nil)
                CGImageDestinationFinalize(file)
            }
        }
        guard let input = try? MLMultiArray(shape: [1, 1, NSNumber(value: height), NSNumber(value: w)],
                                            dataType: .float32) else { return nil }
        let pointer = input.dataPointer.bindMemory(to: Float.self, capacity: pixels.count)
        for i in 0..<pixels.count { pointer[i] = (255 - Float(pixels[i])) / 255 }
        guard let features = try? MLDictionaryFeatureProvider(dictionary: ["strip": input]),
              let output = try? model.prediction(from: features),
              let logits = output.featureValue(for: "logits")?.multiArrayValue,
              logits.shape.count == 3 else { return nil }
        let frames = logits.shape[1].intValue, classes = logits.shape[2].intValue
        guard classes == alphabet.count + 1, frames > 0 else { return nil }
        // Read by the array's own strides: on a device a row can be padded
        // past its last class (the simulator's were 48 for 37), and reading
        // it as packed ran off the end.
        let s1 = logits.strides[1].intValue, s2 = logits.strides[2].intValue
        let value: (Int) -> Float
        switch logits.dataType {
        case .float16:
            let p = logits.dataPointer.bindMemory(to: Float16.self, capacity: (frames - 1) * s1 + (classes - 1) * s2 + 1)
            value = { Float(p[$0]) }
        case .float32:
            let p = logits.dataPointer.bindMemory(to: Float.self, capacity: (frames - 1) * s1 + (classes - 1) * s2 + 1)
            value = { p[$0] }
        default:
            return nil
        }
        // A model that did not run gives back nothing usable — NaN, or the
        // same number everywhere — and decoded, that is a strip with no
        // chords. Better the reader it replaced than a blank page.
        let probe = (0..<min(frames, 64)).flatMap { t in (0..<classes).map { value(t * s1 + $0 * s2) } }
        guard probe.allSatisfy(\.isFinite), let low = probe.min(), let high = probe.max(), high - low > 1e-3 else {
            return nil
        }
        var logProbs: [[Float]] = []
        logProbs.reserveCapacity(frames)
        for t in 0..<frames {
            var row = (0..<classes).map { value(t * s1 + $0 * s2) }
            let top = row.max() ?? 0
            let sum = row.reduce(0) { $0 + exp($1 - top) }
            let norm = top + log(sum)
            for k in row.indices { row[k] -= norm }
            logProbs.append(row)
        }
        return Columns(logProbs: logProbs, scale: CGFloat(strip.width) / CGFloat(frames),
                       width: strip.width, height: strip.height, gray: gray,
                       staffTop: staffTop(gray, width: strip.width, height: strip.height))
    }

    /// The topmost row in the lower half inked across most of the strip:
    /// the staff's top line, which the strip reaches down past.
    private static func staffTop(_ gray: [UInt8], width: Int, height: Int) -> Int {
        for y in (height / 2)..<height {
            var n = 0
            for x in 0..<width where gray[y * width + x] < 160 { n += 1 }
            if n > width / 2 { return y }
        }
        return height
    }

    private static func grayscale(_ image: CGImage) -> [UInt8]? {
        var gray = [UInt8](repeating: 255, count: image.width * image.height)
        guard let context = CGContext(data: &gray, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return gray
    }

    // MARK: - Decoding

    /// The chords in a strip. key: the page's major key (0 = C) when known,
    /// and whether its chords are spelled in flats.
    ///
    /// Decoded a piece at a time, not the strip whole: the model's own best
    /// reading is cut at the spaces it put between chords, and each piece
    /// is decoded on its own columns. A whole row decoded at once let one
    /// piece that was no chord — 「D1」, the ink of an 「Intro」 box — cost
    /// the row: the search found no way through and the row came out empty.
    /// A piece is still decoded as a row of chords, so two chords the model
    /// ran together can come apart.
    static func read(_ columns: Columns, key: Int? = nil, flats: Bool? = nil) -> [Reading] {
        let lp = columns.logProbs
        let trace = ProcessInfo.processInfo.environment["CHORDREADER_DEBUG"] != nil
        var out: [Reading] = []
        var said: [String] = []
        for piece in pieces(lp) {
            var path = decode(Array(lp[piece.frames]), key: key, flats: flats)
            guard !path.text.isEmpty else { continue }
            // What the model read was no chord, and making one of it means
            // overruling glyphs it was sure of: it is not a chord — a box's
            // word, a bar number, a tempo. Two chords run together, or one
            // glyph in doubt, cost far less.
            if !ChordGrammar.isComplete(Array(piece.text)), logAdd(path.blank, path.char) < piece.logp - 4 {
                if trace { said.append("✗\(piece.text)") }
                continue
            }
            path.first = path.first.map { $0 + piece.frames.lowerBound }
            path.last = path.last.map { $0 + piece.frames.lowerBound }
            out += chords(path, columns: columns)
            if trace { said.append(piece.text == String(path.text) ? piece.text : "\(piece.text)→\(String(path.text))") }
        }
        if trace {
            print("  strip \(columns.width)×\(columns.height)\(key.map { " key \($0)" } ?? ""): \(said.joined(separator: "  "))")
        }
        // Each box fitted to its ink, no further than halfway to the next
        // chord either side.
        out.sort { $0.box.minX < $1.box.minX }
        func fit(prefer: ClosedRange<CGFloat>?) -> [Reading] {
            out.indices.map { i in
                let lo = i > 0 ? (out[i - 1].box.maxX + out[i].box.minX) / 2 : 0
                let hi = i + 1 < out.count ? (out[i].box.maxX + out[i + 1].box.minX) / 2 : CGFloat(columns.width)
                return Reading(text: out[i].text,
                               box: fitted(out[i].box, within: lo...max(lo, hi), columns, prefer: prefer),
                               confidence: out[i].confidence)
            }
        }
        // Twice: a row of chords stands at one height, so where a chord's
        // columns hold more ink lower down — a beam under 「F7」 — it is
        // fitted again to the ink at its row's height.
        let first = fit(prefer: nil)
        guard first.count >= 3 else { return first }
        let tops = first.map(\.box.minY).sorted(), bottoms = first.map(\.box.maxY).sorted()
        let row = tops[tops.count / 2]...max(tops[tops.count / 2], bottoms[bottoms.count / 2])
        return fit(prefer: row)
    }

    /// The model's best reading cut at its spaces: each piece's text, the
    /// columns from just after one space to just before the next, and how
    /// likely the best path was over them.
    ///
    /// Also cut where a long run of blanks stands between two characters.
    /// The model can put no space across a box: 「C/G G [Verse] G」 came out
    /// 「GG」, one piece, and a model sure enough of the blank there made
    /// the space too costly to add — the piece was dropped as no chord.
    /// Inside one chord the model leaves at most some 20 blank columns
    /// between characters; between two chords run together, 74 or more.
    private static func pieces(_ lp: [[Float]]) -> [(text: String, frames: Range<Int>, logp: Float)] {
        let space = alphabet.firstIndex(of: " ")! + 1
        let apart = 48      // blank columns: 96 pixels of the 64-pixel strip
        let best = lp.map { frame in frame.indices.max { frame[$0] < frame[$1] } ?? 0 }
        var out: [(text: String, frames: Range<Int>, logp: Float)] = []
        func piece(_ frames: Range<Int>) {
            var text = "", logp: Float = 0, previous = 0
            for t in frames {
                let k = best[t]
                logp += lp[t][k]
                if k != previous, k != 0 { text.append(alphabet[k - 1]) }
                previous = k
            }
            if !text.isEmpty { out.append((text, frames, logp)) }
        }
        var start = 0, lastCharacter: Int?
        for (t, k) in best.enumerated() where k != 0 {
            if k == space {
                piece(start..<t)
                start = t + 1; lastCharacter = nil
            } else {
                if let last = lastCharacter, t - last - 1 >= apart {
                    let middle = (last + 1 + t) / 2
                    piece(start..<middle)
                    start = middle
                }
                lastCharacter = t
            }
        }
        piece(start..<lp.count)
        return out
    }

    /// One hypothesis of the beam: the text so far, and where each of its
    /// characters was first and last seen.
    private struct Hypothesis {
        var text: [Character] = []
        var first: [Int] = []
        var last: [Int] = []
        var blank: Float = 0            // log P(text, ending in a blank)
        var char: Float = -.infinity    // log P(text, ending in its last character)
        var prior: Float = 0            // what the finished chords' fit to the key adds
        var total: Float { logAdd(blank, char) + prior }
    }

    /// CTC prefix beam search, kept to what chords can be.
    private static func decode(_ lp: [[Float]], key: Int?, flats: Bool?) -> Hypothesis {
        let beamWidth = 12
        var beam: [String: Hypothesis] = ["": Hypothesis()]
        let indices = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, $0 + 1) })
        for t in lp.indices {
            let frame = lp[t]
            // Characters worth trying here: likely enough to matter.
            let candidates = (1..<frame.count).filter { frame[$0] > -9 }
            var next: [String: Hypothesis] = [:]
            func add(_ h: Hypothesis, blank: Float = -.infinity, char: Float = -.infinity) {
                let k = String(h.text)
                if var old = next[k] {
                    // The likelier way here keeps its positions.
                    if logAdd(blank, char) > logAdd(old.blank, old.char) {
                        old.first = h.first; old.last = h.last
                    }
                    old.blank = logAdd(old.blank, blank)
                    old.char = logAdd(old.char, char)
                    next[k] = old
                } else {
                    var n = h
                    n.blank = blank; n.char = char
                    next[k] = n
                }
            }
            for h in beam.values {
                let both = logAdd(h.blank, h.char)
                // A blank: the text stays.
                add(h, blank: both + frame[0])
                // The last character again, with no blank between: stays.
                if let lastChar = h.text.last, let k = indices[lastChar] {
                    var stay = h
                    stay.last[stay.last.count - 1] = t
                    add(stay, char: h.char + frame[k])
                }
                for k in candidates {
                    let c = alphabet[k - 1]
                    // A lone bass 「/D」 is a chord of its own beat, printed
                    // clear of the one before. Where the model's best path
                    // saw no space, one is not split off: a ♭ standing wide
                    // of 「B」 and 「/D」 left a gap whose columns each held a
                    // little space, and summed, split 「B♭/D」 in two.
                    if c == "/", h.text.last == " " { continue }
                    var text = h.text
                    text.append(c)
                    guard ChordGrammar.allows(text) else { continue }
                    // The same character twice needs a blank between.
                    let p = (c == h.text.last) ? h.blank + frame[k] : both + frame[k]
                    var n = h
                    n.text = text
                    n.first.append(t)
                    n.last.append(t)
                    if c == " " { n.prior += prior(of: h.text, key: key, flats: flats) }
                    add(n, char: p)
                }
            }
            beam = Dictionary(uniqueKeysWithValues: next.sorted { $0.value.total > $1.value.total }
                .prefix(beamWidth).map { ($0.key, $0.value) })
        }
        // Only a row that ends on a whole chord.
        let finished = beam.values.compactMap { h -> Hypothesis? in
            guard ChordGrammar.isComplete(h.text) else { return nil }
            var f = h
            f.prior += prior(of: h.text, key: key, flats: flats)
            return f
        }
        return finished.max { $0.total < $1.total } ?? Hypothesis()
    }

    /// How well the last chord of a row fits — log units, at most a few:
    /// enough to settle a doubtful glyph, never to overrule a clear one.
    private static func prior(of text: [Character], key: Int?, flats: Bool?) -> Float {
        let chord = String(String(text).split(separator: " ").last ?? "")
        let bare = ScoreChordText.optionalMarks(chord).bare
        if bare.hasPrefix("/") { return 0 }
        guard let parsed = ScoreChordText.parse(bare) else { return 0 }
        var score: Float = 0
        if let bass = parsed.bass {
            // A bass that is a chord tone, or a step of a walking line; not
            // a semitone off the root — 「C/C#」 is a misread 「C/Bb」.
            switch ((bass - parsed.root) % 12 + 12) % 12 {
            case 0, 3, 4, 7, 10, 11: break
            case 2, 5, 9: score -= 0.7
            default: score -= 2.5
            }
        }
        guard let key else { return score }
        let degree = ((parsed.root - key) % 12 + 12) % 12
        switch degree {
        case 0, 2, 4, 5, 7, 9, 11: break
        case 10, 8, 3: score -= 1.0     // ♭VII, ♭VI, ♭III: borrowed, common
        default: score -= 2.0
        }
        // A diminished chord where none is usual — not the leading note,
        // nor a passing ♯i, ♯ii, ♯iv, ♯v: a raised 9 read as a 「°」,
        // 「C9」 in G as 「C°」.
        if ["dim", "dim7", "°"].contains(parsed.suffix), ![11, 1, 3, 6, 8].contains(degree) { score -= 1.0 }
        // Spelled as the page spells: 「A#」 on a page of flats is a 「B♭」.
        if let flats, bare.count > 1 {
            let accidental = bare[bare.index(after: bare.startIndex)]
            if (accidental == "#" && flats) || (accidental == "b" && !flats) { score -= 0.8 }
        }
        return score
    }

    // MARK: - Boxes

    /// Each chord of the decoded row, with the columns its characters came
    /// out at — a rough box, the strip's height, fitted once every chord of
    /// the strip is known.
    private static func chords(_ path: Hypothesis, columns: Columns) -> [Reading] {
        var out: [Reading] = []
        var start = 0
        let text = path.text
        let confidence = Float(exp(Double(max(-20, path.total / Float(max(1, text.count))))))
        func flush(_ end: Int) {
            guard end > start else { return }
            let x0 = CGFloat(path.first[start]) * columns.scale
            let x1 = CGFloat(path.last[end - 1] + 1) * columns.scale
            out.append(Reading(text: String(text[start..<end]),
                               box: CGRect(x: x0, y: 0, width: x1 - x0, height: CGFloat(columns.height)),
                               confidence: confidence))
        }
        for (i, c) in text.enumerated() where c == " " {
            flush(i)
            start = i + 1
        }
        flush(text.count)
        return out.filter {
            let bare = ScoreChordText.optionalMarks($0.text).bare
            return ScoreChordText.parse(bare) != nil || ScoreChordText.bassOnly(bare) != nil
        }
    }

    /// A chord's box from the columns the model put it at: the run of ink
    /// rows it stands in (the largest above the staff's top line — lyrics
    /// above and notes rising from the staff can have ink in the same
    /// columns), then across, as far as its ink goes. The model puts a
    /// character at a column or two of it, not its width: a lone 「G」 came
    /// back a sliver, and a transposed chord painted over a sliver leaves
    /// the old one showing.
    private static func fitted(_ rough: CGRect, within limits: ClosedRange<CGFloat>, _ columns: Columns,
                               prefer: ClosedRange<CGFloat>? = nil) -> CGRect {
        let w = columns.width, h = max(1, columns.staffTop - 1)
        let lo = max(0, Int(limits.lowerBound)), hi = min(w - 1, Int(limits.upperBound))
        let pad = columns.scale * 1.5
        let x0 = max(lo, Int(rough.minX - pad)), x1 = min(hi + 1, Int(rough.maxX + pad))
        guard x1 > x0, hi > lo else { return rough }
        let threshold: UInt8 = 160
        func inked(_ x: Int, _ y: Int) -> Bool { columns.gray[y * w + x] < threshold }

        /// Runs of inked rows over some columns; a gap of a row or two is
        /// the same run.
        func runs(_ xs: Range<Int>) -> [(top: Int, bottom: Int, ink: Int)] {
            var rows = [Int](repeating: 0, count: h)
            for y in 0..<h { rows[y] = xs.reduce(0) { $0 + (inked($1, y) ? 1 : 0) } }
            var out: [(top: Int, bottom: Int, ink: Int)] = []
            var y = 0
            while y < h {
                guard rows[y] > 0 else { y += 1; continue }
                var end = y, ink = 0, gap = 0, k = y
                while k < h, gap <= max(1, h / 40) {
                    if rows[k] > 0 { end = k; ink += rows[k]; gap = 0 } else { gap += 1 }
                    k += 1
                }
                out.append((y, end, ink))
                y = end + 1
            }
            return out
        }
        // The run with the most ink — or, given the row's height, the one
        // that overlaps it most.
        func overlap(_ r: (top: Int, bottom: Int, ink: Int)) -> CGFloat {
            guard let prefer else { return 0 }
            return max(0, min(CGFloat(r.bottom), prefer.upperBound) - max(CGFloat(r.top), prefer.lowerBound))
        }
        guard let run = runs(x0..<x1).max(by: { (overlap($0), $0.ink) < (overlap($1), $1.ink) }) else { return rough }

        // The row's own ink: pieces of ink that stay within the row's
        // height. A beam or a stem rising into the row from the notes
        // below runs on past it and is no part of the chord: boxes grown
        // along a beam came out two and three times a chord's width on
        // blog prints, and a chord in the wrong box is no chord read
        // there (2026-11-15).
        let rowHeight = run.bottom - run.top + 1
        let reach = max(1, rowHeight / 4)
        let span = hi - lo + 1
        var own = [Bool](repeating: false, count: span * h)
        var seen = [Bool](repeating: false, count: span * h)
        var stack: [Int] = [], piece: [Int] = []
        for start in 0..<(span * h) where !seen[start] && inked(lo + start % span, start / span) {
            stack = [start]; piece = []; seen[start] = true
            var top = h, bottom = -1
            while let i = stack.popLast() {
                piece.append(i)
                let px = i % span, py = i / span
                top = min(top, py); bottom = max(bottom, py)
                for dy in -1...1 { for dx in -1...1 {
                    let nx = px + dx, ny = py + dy
                    guard nx >= 0, nx < span, ny >= 0, ny < h else { continue }
                    let j = ny * span + nx
                    if !seen[j], inked(lo + nx, ny) { seen[j] = true; stack.append(j) }
                } }
            }
            if top >= run.top - reach && bottom <= run.bottom + reach { for i in piece { own[i] = true } }
        }
        // Across: from the ink in the rough columns, outwards while the ink
        // goes on — a gap wider than a letter's spacing ends it. Past the
        // rough columns, only the row's own ink, or any ink within a
        // letter of them: a letter that touches a beam is still all boxed.
        let letter = max(2, rowHeight * 3 / 5)
        let roughLo = Int(rough.minX), roughHi = Int(rough.maxX)
        func column(_ x: Int) -> Bool {
            if (run.top...run.bottom).contains(where: { own[$0 * span + x - lo] }) { return true }
            let near = x < roughLo ? roughLo - x <= letter : x > roughHi ? x - roughHi <= letter : true
            return near && (run.top...run.bottom).contains { inked(x, $0) }
        }
        guard var left = (x0..<x1).first(where: column), var right = (x0..<x1).last(where: column) else { return rough }
        let gapLimit = max(2, (run.bottom - run.top + 1) * 2 / 5)
        var gap = 0, x = left - 1
        while x >= lo, gap <= gapLimit {
            if column(x) { left = x; gap = 0 } else { gap += 1 }
            x -= 1
        }
        gap = 0; x = right + 1
        while x <= hi, gap <= gapLimit {
            if column(x) { right = x; gap = 0 } else { gap += 1 }
            x += 1
        }
        // And down again over the full width: a raised 7 or a slash's foot
        // can reach past the rows the first columns showed.
        let rows = runs(left..<(right + 1)).filter { $0.bottom >= run.top && $0.top <= run.bottom }
        let top = rows.map(\.top).min() ?? run.top, bottom = rows.map(\.bottom).max() ?? run.bottom
        return CGRect(x: CGFloat(left), y: CGFloat(top), width: CGFloat(right - left + 1),
                      height: CGFloat(bottom - top + 1))
    }
}

private func logAdd(_ a: Float, _ b: Float) -> Float {
    if a == -.infinity { return b }
    if b == -.infinity { return a }
    let m = max(a, b)
    return m + log(exp(a - m) + exp(b - m))
}

/// What a row of chords may spell, as the decoder grows it a character at
/// a time: chords one space apart, each 「(」? (root accidental? quality
/// (/bass)? | /bass) 「)」? — the quality one ScoreChordText knows, bare
/// or raised in brackets.
enum ChordGrammar {
    private static let qualities: [String] = {
        let bare = ScoreChordText.suffixes
        return bare + bare.filter { !$0.isEmpty }.map { "(" + $0 + ")" }
            + ["m(add9)", "m(maj7)", "m(M7)"]
    }()

    /// Whether text can still become a row of chords.
    static func allows(_ text: [Character]) -> Bool {
        guard text.first != " ", !containsDoubleSpace(text) else { return false }
        let chord = Array(text.split(separator: " ", omittingEmptySubsequences: false).last ?? [])
        return state(chord) != nil
    }

    /// Whether text is a row of whole chords (or nothing).
    static func isComplete(_ text: [Character]) -> Bool {
        if text.isEmpty { return true }
        guard text.first != " ", text.last != " ", !containsDoubleSpace(text) else { return false }
        return text.split(separator: " ").allSatisfy { state(Array($0)) == .complete }
    }

    private static func containsDoubleSpace(_ text: [Character]) -> Bool {
        zip(text, text.dropFirst()).contains { $0 == " " && $1 == " " }
    }

    private enum State { case partial, complete }

    /// .complete: a whole chord; .partial: the start of one; nil: neither.
    private static func state(_ chord: [Character]) -> State? {
        var s = chord[...]
        if s.isEmpty { return .partial }
        if s.first == "(" { s = s.dropFirst() }
        if s.isEmpty { return .partial }
        // A closing bracket at the end closes the optional chord — unless
        // the quality's own brackets want it.
        if s.last == ")", core(s.dropLast()) == .complete { return .complete }
        return core(s)
    }

    private static func note(_ s: ArraySlice<Character>) -> (state: State, rest: ArraySlice<Character>)? {
        guard let first = s.first else { return (.partial, s) }
        guard "ABCDEFG".contains(first) else { return nil }
        var rest = s.dropFirst()
        if let a = rest.first, a == "#" || a == "b" { rest = rest.dropFirst() }
        return (.complete, rest)
    }

    private static func core(_ s: ArraySlice<Character>) -> State? {
        if s.isEmpty { return .partial }
        if s.first == "/" {
            guard let (st, rest) = note(s.dropFirst()) else { return nil }
            if st == .partial { return .partial }
            return rest.isEmpty ? .complete : nil
        }
        guard let (st, afterRoot) = note(s) else { return nil }
        if st == .partial { return .partial }
        // The quality, up to a slash that starts a bass (not the one in 「6/9」).
        let text = String(afterRoot)
        if let slash = bassSlash(in: text) {
            let quality = String(text[..<slash])
            guard qualities.contains(quality) else { return nil }
            let bass = Array(text[text.index(after: slash)...])[...]
            guard let (bst, rest) = note(bass) else { return nil }
            if bst == .partial { return .partial }
            return rest.isEmpty ? .complete : nil
        }
        if qualities.contains(text) { return .complete }
        // 「6/」 may yet be 「6/9」 or 「6/E」.
        if qualities.contains(where: { $0.hasPrefix(text) }) || text.hasSuffix("/") { return .partial }
        return nil
    }

    /// The slash before a bass: the last one followed by a note letter, or
    /// a trailing one after a whole quality, with nothing after it yet.
    private static func bassSlash(in text: String) -> String.Index? {
        guard let slash = text.lastIndex(of: "/") else { return nil }
        let after = text[text.index(after: slash)...]
        if after.isEmpty {
            return qualities.contains(String(text[..<slash])) ? slash : nil
        }
        return "ABCDEFG".contains(after.first!) ? slash : nil
    }
}
