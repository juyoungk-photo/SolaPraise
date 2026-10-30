//
//  check-scan-edges.swift
//  SolaPraise
//
//  Checks that ScanEdges finds a scanner's black frame — one row along
//  the top, two columns down the right, a broken line down the left —
//  and a thick black padding with a grey seam, each taken a safe margin
//  further in; and leaves alone a clean page, a printed border well in,
//  and a staff line that reaches the edge on one row only.
//
//  WHY THIS EXISTS: the frame inverted is a white line round the dark
//  page, which the user saw on a scanned chart; a rule too eager would
//  eat a page's own edge instead.
//
//  Run:
//      swiftc -O -o /tmp/scan-edges \
//          Sources/Chords/ScanEdges.swift Tools/check-scan-edges.swift
//      /tmp/scan-edges
//

import Foundation

@main
struct CheckScanEdges {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ message: String) {
            if !ok { failures += 1; print("FAIL: \(message)") }
        }
        let width = 600, height = 800
        var gray = [UInt8](repeating: 252, count: width * height)

        expect(ScanEdges.frame(gray: gray, width: width, height: height).isEmpty, "a clean page has no frame")

        // A printed border twenty pixels in, on every side.
        for x in 20..<(width - 20) { gray[20 * width + x] = 0; gray[(height - 21) * width + x] = 0 }
        for y in 20..<(height - 20) { gray[y * width + 20] = 0; gray[y * width + width - 21] = 0 }
        expect(ScanEdges.frame(gray: gray, width: width, height: height).isEmpty, "a printed border is not a frame")

        // A staff line out to the right edge on one row.
        for x in 0..<width { gray[400 * width + x] = 0 }
        expect(ScanEdges.frame(gray: gray, width: width, height: height).isEmpty, "a line reaching the edge is not a frame")

        // The scanner's frame: one black row on top, two columns on the
        // right, and a broken column on the left — dark on 70% of it.
        for x in 0..<width { gray[x] = 3 }
        for y in 0..<height { gray[y * width + width - 1] = 2; gray[y * width + width - 2] = 40 }
        for y in 0..<height where y % 10 < 7 { gray[y * width] = 5 }
        let m = ScanEdges.margin
        let frame = ScanEdges.frame(gray: gray, width: width, height: height)
        expect(frame == ScanEdges.Frame(top: 1 + m, bottom: 0, left: 1 + m, right: 2 + m), "the frame as drawn, a margin in, got \(frame)")

        let erased = ScanEdges.erased(gray, width: width, height: height, frame: frame)
        expect(erased[0] == 255 && erased[5 * width + width - 2] == 255, "the frame erased to paper")
        expect(erased[20 * width + 100] == 0 && erased[400 * width + 300] == 0, "the border and the line kept")
        var count = 0
        ScanEdges.forEachPixel(of: frame, width: width, height: height) { _ in count += 1 }
        let (t, l, r) = (frame.top, frame.left, frame.right)
        expect(count == width * t + (height - t) * (l + r), "every frame pixel visited once, got \(count)")

        // A photo's thick black padding — forty pixels each side — with the
        // seam a JPEG leaves: two rows of grey, 120 then 200, between it
        // and the paper. The 120 row counts as frame, the 200 row is the
        // seam the margin takes.
        var padded = [UInt8](repeating: 250, count: width * height)
        for y in 0..<height { for x in 0..<width where y < 40 || y >= height - 40 || x < 40 || x >= width - 40 { padded[y * width + x] = 8 } }
        for x in 40..<(width - 40) { padded[40 * width + x] = 120; padded[41 * width + x] = 200 }
        for y in 120..<130 { for x in 60..<300 { padded[y * width + x] = 0 } }   // a word near the top
        let thick = ScanEdges.frame(gray: padded, width: width, height: height)
        expect(thick == ScanEdges.Frame(top: 41 + m, bottom: 40 + m, left: 40 + m, right: 40 + m), "a thick padding and its seam, got \(thick)")
        expect(41 < thick.top && thick.top < 120, "the seam taken, the word below it not")

        // No deeper than an eighth of the page: a page that is mostly dark
        // is not all frame.
        let dark = [UInt8](repeating: 10, count: width * height)
        let all = ScanEdges.frame(gray: dark, width: width, height: height)
        expect(all.top <= width / 8 + m && all.left <= width / 8 + m, "a dark page taken an eighth deep at most, got \(all)")

        if failures == 0 { print("all scan edge checks passed") } else { print("\(failures) scan edge check(s) failed"); exit(1) }
    }
}
