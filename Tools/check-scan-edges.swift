//
//  check-scan-edges.swift
//  SolaPraise
//
//  Checks that ScanEdges finds a scanner's black frame — one row along
//  the top, two columns down the right, a broken line down the left —
//  and leaves alone a clean page, a printed border a margin in, and a
//  staff line that reaches the edge on one row only.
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
        let frame = ScanEdges.frame(gray: gray, width: width, height: height)
        expect(frame == ScanEdges.Frame(top: 1, bottom: 0, left: 1, right: 2), "the frame as drawn, got \(frame)")

        let erased = ScanEdges.erased(gray, width: width, height: height, frame: frame)
        expect(erased[0] == 255 && erased[5 * width + width - 2] == 255, "the frame erased to paper")
        expect(erased[20 * width + 100] == 0 && erased[400 * width + 300] == 0, "the border and the line kept")
        var count = 0
        ScanEdges.forEachPixel(of: frame, width: width, height: height) { _ in count += 1 }
        expect(count == width + (height - 1) * 3, "every frame pixel visited once, got \(count)")

        if failures == 0 { print("all scan edge checks passed") } else { print("\(failures) scan edge check(s) failed"); exit(1) }
    }
}
