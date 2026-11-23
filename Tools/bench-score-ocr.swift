//
//  bench-score-ocr.swift
//  SolaPraise
//
//  Scores the chord recogniser against real charts with hand-written
//  ground truth — the team's own uploads, kept outside the repository.
//
//  WHY THIS EXISTS: check-score-ocr.swift draws its own pages, and the
//  recogniser passed every one of them while reading 「F♯m」 as 「Fm」 and
//  「C9」 as 「C°」 on charts the team actually uses. Synthetic pages test
//  what we thought of; real ones test what printers, scanners and fonts
//  do. A change to recognition is judged here — found, wrong, missing —
//  before and after, on every chart, not on the one it was written for.
//
//  Layout of the directory (nothing from it is ever committed):
//      <dir>/<name>.jpg|png|pdf        the chart (a PDF: its first page)
//      <dir>/gt/<name>.txt             the chords as printed, one line per
//                                      chord row, top to bottom, left to
//                                      right: 「C G/B Am7 F」. 「?」 is a
//                                      chord printed but unreadable — not
//                                      scored. 「#」 starts a comment.
//      <dir>/boxes/<name>.json         optional: every chord with its box,
//                                      {"chords": [{"text", "box": [x, y, w,
//                                      h] normalised from the top left,
//                                      "alt"}], "reviewed"} — written by the
//                                      labelling page beside the bench.
//
//  The truth is a sequence, not positions: it is quick to write and to
//  check against the page, and what matters is the chords and their
//  order. The page's reads, row by row, are aligned to it by edit
//  distance — a substitution is a chord read wrong, a deletion one
//  missed, an insertion one read where nothing is printed.
//
//  Where a chart has boxes, it is also scored by place: a printed chord is
//  right only when a read with the same chord covers it (IoU ≥ 0.5) — the
//  stand redraws a transposed chord where the old one was, so a chord read
//  in the wrong place is wrong there. Alternates — a second chord stacked
//  above another — are counted apart.
//
//  Chords are compared by meaning where the spelling is a matter of
//  house style: 「Cmaj7」 = 「CM7」, 「C°」 = 「Cdim」, 「G(add9)」 = 「Gadd9」.
//  ♯ and ♭ are not: 「A#」 for a printed 「Bb」 is wrong.
//
//  Run:
//      swiftc -O -o /tmp/benchocr \
//          Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift \
//          Packages/ScoreKit/Sources/ScoreKitReader/ScorePDF.swift Tools/bench-score-ocr.swift
//      /tmp/benchocr <dir> [name …] [-v] [--sizes 1000,1500,2000] [--app]
//
//  -v lists every miss. --sizes reads each chart again scaled so its
//  long side is each of those sizes: the app reads at a scale of its
//  own, and misses have shown at some sizes and not others. --dump writes
//  every read with its box (chart, text, x, y, w, h — normalised), to
//  compare where two readers put the same chord. --app reads an image as
//  the stand does (ScoreTransposer.read): one under 1400 px across
//  enlarged to 1600 first, and the reader told by how much — a small
//  hymnal page is never read at its own size in the app.
//
//  --pdf plain|app reads each chart from its PDF page (see main): the
//  stand's way before v27, or ScorePDF's.
//
//  It reads with the learned reader (ChordReader) — the repository's
//  model, or CHORDREADER_MODEL=<a compiled .mlmodelc> to judge another;
//  CHORDREADER_OFF=1 reads with the shape rules it replaced.
//

import Foundation
import AppKit
import PDFKit

@main
struct BenchScoreOCR {
    struct Read { let text: String; let row: Int; let box: CGRect }
    struct Tally { var printed = 0, right = 0, wrong = 0, missing = 0, extra = 0 }

    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        let verbose = args.contains("-v")
        args.removeAll { $0 == "-v" }
        let app = args.contains("--app")
        args.removeAll { $0 == "--app" }
        var sizes: [CGFloat?] = [nil]
        if let i = args.firstIndex(of: "--sizes"), i + 1 < args.count {
            sizes = args[i + 1].split(separator: ",").compactMap { Double($0).map { CGFloat($0) } }
            args.removeSubrange(i...(i + 1))
        }
        // --pdf plain|app: read each chart from its PDF, as the stand reads
        // a PDF page — `plain` drawn at 2× and read, as it was until v27;
        // `app` by ScorePDF (the text where it sets chords, each picture
        // read alone). The PDFs are listed in <dir>/pages.tsv (name,
        // file, kind), and a chart <name>-p<n> is page n of <name>'s file.
        var pdfMode: String?
        if let i = args.firstIndex(of: "--pdf"), i + 1 < args.count {
            pdfMode = args[i + 1]
            args.removeSubrange(i...(i + 1))
        }
        var dump: FileHandle?
        if let i = args.firstIndex(of: "--dump"), i + 1 < args.count {
            FileManager.default.createFile(atPath: args[i + 1], contents: nil)
            dump = FileHandle(forWritingAtPath: args[i + 1])
            args.removeSubrange(i...(i + 1))
        }
        guard let dir = args.first else { print("usage: benchocr <dir> [name …] [-v] [--sizes a,b,…] [--app] [--dump file]"); exit(2) }
        let only = Set(args.dropFirst())
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir + "/gt")) ?? [])
            .filter { $0.hasSuffix(".txt") }.map { String($0.dropLast(4)) }.sorted()
            .filter { only.isEmpty || only.contains($0) }
        guard !names.isEmpty else { print("no gt/*.txt in \(dir)"); exit(2) }

        var total = Tally()
        var placed = PlaceTally(), anyPlaced = false
        let started = Date()
        var pdfs: [String: String] = [:], sources: [String: Int] = [:]
        if pdfMode != nil {
            for line in ((try? String(contentsOfFile: dir + "/pages.tsv", encoding: .utf8)) ?? "").split(separator: "\n") {
                let f = line.split(separator: "\t").map(String.init)
                if f.count >= 2 { pdfs[f[0]] = f[1] }
            }
        }
        for name in names where pdfMode != nil {
            guard let truth = loadTruth("\(dir)/gt/\(name).txt"),
                  let match = name.range(of: #"-p(\d+)$"#, options: .regularExpression),
                  let file = pdfs[String(name[..<match.lowerBound])], file.lowercased().hasSuffix(".pdf"),
                  let number = Int(name[match].dropFirst(2)),
                  let doc = PDFDocument(url: URL(fileURLWithPath: file)), let page = doc.page(at: number - 1) else {
                print("\(name): not a PDF page"); continue
            }
            let t0 = Date()
            let shown = ScorePDF.render(page, scale: 2)
            var found: [ScoreRecognition.Found] = []
            var how = "plain"
            if pdfMode == "app" {
                let read = ScorePDF.chords(on: page, shown: shown)
                found = read.found
                how = read.source.rawValue + (read.readScale.map { String(format: "@%.2f", $0) } ?? "")
                sources[read.source.rawValue, default: 0] += 1
            } else if let shown {
                found = ScoreRecognition.chords(in: shown)
            }
            let reads = rows(found)
            let seconds = Date().timeIntervalSince(t0)
            for r in reads {
                let line = String(format: "%@\t%@\t%.4f\t%.4f\t%.4f\t%.4f\n", name, r.text,
                                  r.box.minX, r.box.minY, r.box.width, r.box.height)
                dump?.write(line.data(using: .utf8)!)
            }
            let (tally, misses) = score(truth: truth, reads: reads)
            print(String(format: "%-16@ %3d printed  %3d right  %2d wrong  %2d missing  %2d extra   %.1fs  %@",
                         name as NSString, tally.printed, tally.right, tally.wrong, tally.missing, tally.extra, seconds, how as NSString))
            if verbose { for line in misses { print("           \(line)") } }
            if let boxes = loadBoxes("\(dir)/boxes/\(name).json") {
                let (place, notes) = scorePlaces(truth: boxes.chords, reads: reads)
                print(String(format: "%-16@ %3d boxed    %3d right  %2d wrong  %2d missing  %2d extra%@",
                             "  by place" as NSString, place.printed, place.right, place.wrong, place.missing, place.extra,
                             boxes.reviewed ? "" : "   (draft)"))
                if verbose { for line in notes { print("           \(line)") } }
                placed.add(place); anyPlaced = true
            }
            total.printed += tally.printed; total.right += tally.right; total.wrong += tally.wrong
            total.missing += tally.missing; total.extra += tally.extra
        }
        if !sources.isEmpty { print("pages read from: " + sources.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) }
        for name in names where pdfMode == nil {
            guard let truth = loadTruth("\(dir)/gt/\(name).txt"),
                  let original = loadImage(dir, name) else { print("\(name): cannot load"); continue }
            for size in sizes {
                var image = size.flatMap { scaled(original, longSide: $0) } ?? original
                var factor: CGFloat = 1
                if app, image.width < 1400 {
                    factor = 1600 / CGFloat(image.width)
                    image = scaled(image, longSide: CGFloat(max(image.width, image.height)) * factor) ?? image
                }
                let label = size.map { "\(name)@\(Int($0))" } ?? name
                let t0 = Date()
                let reads = rows(ScoreRecognition.chords(in: image, enlargedBy: factor))
                let seconds = Date().timeIntervalSince(t0)
                for r in reads {
                    let line = String(format: "%@\t%@\t%.4f\t%.4f\t%.4f\t%.4f\n", label, r.text,
                                      r.box.minX, r.box.minY, r.box.width, r.box.height)
                    dump?.write(line.data(using: .utf8)!)
                }
                let (tally, misses) = score(truth: truth, reads: reads)
                print(String(format: "%-16@ %3d printed  %3d right  %2d wrong  %2d missing  %2d extra   %.1fs",
                             label as NSString, tally.printed, tally.right, tally.wrong, tally.missing, tally.extra, seconds))
                if verbose { for line in misses { print("           \(line)") } }
                if let boxes = loadBoxes("\(dir)/boxes/\(name).json") {
                    let (place, notes) = scorePlaces(truth: boxes.chords, reads: reads)
                    print(String(format: "%-16@ %3d boxed    %3d right  %2d wrong  %2d missing  %2d extra%@%@",
                                 "  by place" as NSString, place.printed, place.right, place.wrong, place.missing, place.extra,
                                 place.alts > 0 ? String(format: "   alt %d/%d", place.altRight, place.alts) : "",
                                 boxes.reviewed ? "" : "   (draft)"))
                    if verbose { for line in notes { print("           \(line)") } }
                    placed.add(place); anyPlaced = true
                }
                total.printed += tally.printed; total.right += tally.right; total.wrong += tally.wrong
                total.missing += tally.missing; total.extra += tally.extra
            }
        }
        print(String(format: "\ntotal            %3d printed  %3d right  %2d wrong  %2d missing  %2d extra   %.1f%% right   %.0fs",
                     total.printed, total.right, total.wrong, total.missing, total.extra,
                     total.printed > 0 ? Double(total.right) * 100 / Double(total.printed) : 0,
                     Date().timeIntervalSince(started)))
        if anyPlaced {
            print(String(format: "by place         %3d boxed    %3d right  %2d wrong  %2d missing  %2d extra   %.1f%% right%@",
                         placed.printed, placed.right, placed.wrong, placed.missing, placed.extra,
                         placed.printed > 0 ? Double(placed.right) * 100 / Double(placed.printed) : 0,
                         placed.alts > 0 ? String(format: "   alt %d/%d", placed.altRight, placed.alts) : ""))
        }
    }

    // MARK: - Scored by place

    struct Boxed: Decodable {
        struct Chord: Decodable { let text: String; let box: [Double]; let alt: Bool? }
        let chords: [Chord]
        let reviewed: Bool?
    }

    struct PlaceTally {
        var printed = 0, right = 0, wrong = 0, missing = 0, extra = 0, alts = 0, altRight = 0
        mutating func add(_ o: PlaceTally) {
            printed += o.printed; right += o.right; wrong += o.wrong; missing += o.missing; extra += o.extra
            alts += o.alts; altRight += o.altRight
        }
    }

    static func loadBoxes(_ path: String) -> (chords: [(text: String, box: CGRect, alt: Bool)], reviewed: Bool)? {
        guard let data = FileManager.default.contents(atPath: path),
              let file = try? JSONDecoder().decode(Boxed.self, from: data) else { return nil }
        let chords = file.chords.compactMap { c -> (text: String, box: CGRect, alt: Bool)? in
            guard c.box.count == 4 else { return nil }
            return (c.text, CGRect(x: c.box[0], y: c.box[1], width: c.box[2], height: c.box[3]), c.alt ?? false)
        }
        return (chords, file.reviewed ?? false)
    }

    /// Each printed chord paired with the read that covers it most, the
    /// likeliest pairs first: a read the same chord as a box it covers
    /// goes to that box before one that only overlaps more.
    static func scorePlaces(truth: [(text: String, box: CGRect, alt: Bool)], reads: [Read]) -> (PlaceTally, [String]) {
        func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
            let i = a.intersection(b)
            guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
            let inter = i.width * i.height
            return inter / (a.width * a.height + b.width * b.height - inter)
        }
        var pairs: [(t: Int, r: Int, iou: CGFloat, same: Bool)] = []
        for (t, want) in truth.enumerated() where want.text != "?" {
            for (r, read) in reads.enumerated() {
                let o = iou(want.box, read.box)
                if o >= 0.5 { pairs.append((t, r, o, same(want.text, read.text))) }
            }
        }
        pairs.sort { $0.same != $1.same ? $0.same : $0.iou > $1.iou }
        var takenT = Set<Int>(), takenR = Set<Int>(), tally = PlaceTally(), notes: [String] = []
        for p in pairs where !takenT.contains(p.t) && !takenR.contains(p.r) {
            takenT.insert(p.t); takenR.insert(p.r)
            let want = truth[p.t]
            if p.same {
                tally.right += 1
                if want.alt { tally.altRight += 1 }
            } else {
                tally.wrong += 1
                notes.append("\(want.alt ? "alt " : "")\(want.text) read as \(reads[p.r].text)  at \(at(want.box))")
            }
        }
        for (t, want) in truth.enumerated() where want.text != "?" {
            tally.printed += 1
            if want.alt { tally.alts += 1 }
            if !takenT.contains(t) {
                tally.missing += 1
                notes.append("\(want.alt ? "alt " : "")\(want.text) missing  at \(at(want.box))")
            }
        }
        // A read over a box marked 「?」 — printed, not legible — is no extra.
        let unreadable = truth.filter { $0.text == "?" }.map(\.box)
        for (r, read) in reads.enumerated() where !takenR.contains(r) && !unreadable.contains(where: { iou($0, read.box) >= 0.5 }) {
            tally.extra += 1
            notes.append("extra \(read.text)  at \(at(read.box))")
        }
        return (tally, notes)
    }

    /// The page's reads in reading order: rows by height, each left to right.
    /// A read starts a new row when its middle is lower than the current
    /// row's by more than half a chord's height.
    static func rows(_ found: [ScoreRecognition.Found]) -> [Read] {
        let sorted = found.sorted { $0.box.midY < $1.box.midY }
        let heights = sorted.map(\.box.height).sorted()
        let gap = (heights.isEmpty ? 0.01 : heights[heights.count / 2]) * 0.6
        var rows: [[ScoreRecognition.Found]] = []
        for f in sorted {
            if let last = rows.last, let y = last.first?.box.midY,
               f.box.midY - (last.map(\.box.midY).reduce(0, +) / CGFloat(last.count)) < gap, abs(f.box.midY - y) < gap * 2 {
                rows[rows.count - 1].append(f)
            } else {
                rows.append([f])
            }
        }
        return rows.enumerated().flatMap { index, row in
            row.sorted { $0.box.minX < $1.box.minX }.map { Read(text: $0.original, row: index + 1, box: $0.box) }
        }
    }

    /// Edit-distance alignment of the printed chords against the reads.
    static func score(truth: [(text: String, row: Int)], reads: [Read]) -> (Tally, [String]) {
        let n = truth.count, m = reads.count
        func subCost(_ i: Int, _ j: Int) -> Int {
            truth[i].text == "?" || same(truth[i].text, reads[j].text) ? 0 : 1
        }
        func delCost(_ i: Int) -> Int { truth[i].text == "?" ? 0 : 1 }
        var d = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { for j in 0...m {
            if i == 0 && j == 0 { continue }
            var best = Int.max
            if i > 0 && j > 0 { best = min(best, d[i - 1][j - 1] + subCost(i - 1, j - 1)) }
            if i > 0 { best = min(best, d[i - 1][j] + delCost(i - 1)) }
            if j > 0 { best = min(best, d[i][j - 1] + 1) }
            d[i][j] = best
        } }
        var tally = Tally()
        tally.printed = truth.filter { $0.text != "?" }.count
        var misses: [String] = []
        var i = n, j = m
        while i > 0 || j > 0 {
            if i > 0 && j > 0 && d[i][j] == d[i - 1][j - 1] + subCost(i - 1, j - 1) {
                let want = truth[i - 1]
                if want.text != "?" {
                    if subCost(i - 1, j - 1) == 0 { tally.right += 1 } else {
                        tally.wrong += 1
                        misses.append("row \(want.row): \(want.text) read as \(reads[j - 1].text)  at \(at(reads[j - 1].box))")
                    }
                }
                i -= 1; j -= 1
            } else if i > 0 && d[i][j] == d[i - 1][j] + delCost(i - 1) {
                let want = truth[i - 1]
                if want.text != "?" { tally.missing += 1; misses.append("row \(want.row): \(want.text) missing") }
                i -= 1
            } else {
                tally.extra += 1
                misses.append("read row \(reads[j - 1].row): extra \(reads[j - 1].text)  at \(at(reads[j - 1].box))")
                j -= 1
            }
        }
        return (tally, misses.reversed())
    }

    /// Where a read is on the page, to crop and look: x, y of its middle.
    static func at(_ box: CGRect) -> String { String(format: "%.2f,%.2f", box.midX, box.midY) }

    /// Two spellings of one chord. House style is forgiven — 「maj」, 「M」,
    /// 「△」; 「°」 and 「dim」; brackets around a raised quality or an
    /// optional chord — but the letter, the accidental and the bass are not.
    static func same(_ a: String, _ b: String) -> Bool { norm(a) == norm(b) }

    static func norm(_ s: String) -> String {
        var t = s.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
            .replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: "°", with: "dim").replacingOccurrences(of: "ø", with: "m7b5")
            .replacingOccurrences(of: "△", with: "M").replacingOccurrences(of: "Δ", with: "M")
            .replacingOccurrences(of: "+", with: "aug")
        for word in ["maj", "Maj", "MAJ"] { t = t.replacingOccurrences(of: word, with: "M") }
        for word in ["sus", "add", "dim", "aug"] {
            t = t.replacingOccurrences(of: word, with: word, options: .caseInsensitive)
        }
        t = t.replacingOccurrences(of: "min", with: "m")
        return t
    }

    static func loadTruth(_ path: String) -> [(text: String, row: Int)]? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var out: [(text: String, row: Int)] = []
        var row = 0
        for line in text.split(separator: "\n") {
            // 「#」 in a chord (「F#m」) is not a comment: only a 「#」 at the
            // start of the line or after a space starts one.
            let content = line.hasPrefix("#") ? "" : (line.range(of: " #").map { String(line[..<$0.lowerBound]) } ?? String(line))
            let tokens = content.split(separator: " ").map(String.init)
            guard !tokens.isEmpty else { continue }
            row += 1
            out += tokens.map { ($0, row) }
        }
        return out
    }

    static func scaled(_ image: CGImage, longSide: CGFloat) -> CGImage? {
        let s = longSide / CGFloat(max(image.width, image.height))
        let w = Int(CGFloat(image.width) * s), h = Int(CGFloat(image.height) * s)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    static func loadImage(_ dir: String, _ name: String) -> CGImage? {
        for ext in ["jpg", "jpeg", "png", "pdf"] {
            let path = "\(dir)/\(name).\(ext)"
            guard FileManager.default.fileExists(atPath: path) else { continue }
            if ext == "pdf" {
                guard let doc = PDFDocument(url: URL(fileURLWithPath: path)), let page = doc.page(at: 0) else { return nil }
                let bounds = page.bounds(for: .mediaBox)
                let scale = 2000 / max(bounds.width, bounds.height)
                let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
                let image = NSImage(size: size)
                image.lockFocus()
                NSColor.white.setFill(); NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
                let ctx = NSGraphicsContext.current!.cgContext
                ctx.scaleBy(x: scale, y: scale)
                page.draw(with: .mediaBox, to: ctx)
                image.unlockFocus()
                return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            return NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return nil
    }
}
