//
//  ScanEdges.swift
//  SolaPraise
//
//  A scanner's frame: the row or column of black a scan carries along an
//  edge where the glass ended before the paper did. On the light page a
//  hairline at the very edge, unseen; inverted for 어둡게 보기 it is a
//  white line drawn round the page, and the user saw it on a 헌신찬양 scan
//  (top, left and right edges, one pixel each).
//
//  Found from the edge inward: a row or column counts as frame while at
//  least half its pixels are dark, up to a few pixels deep. A printed
//  border stands a margin in from the edge and is never reached.
//
//  CoreGraphics only, so Tools/check-scan-edges.swift runs it on a Mac.
//

import Foundation

enum ScanEdges {
    /// How deep a frame is looked for, in pixels from each edge.
    static let depth = 12

    /// How many rows and columns of frame each edge carries: 0 where none.
    struct Frame: Equatable, Codable {
        var top = 0, bottom = 0, left = 0, right = 0
        var isEmpty: Bool { top == 0 && bottom == 0 && left == 0 && right == 0 }
    }

    /// The frame on a page's grey pixels, `width` to a row.
    static func frame(gray: [UInt8], width: Int, height: Int) -> Frame {
        var frame = Frame()
        guard width > depth * 4, height > depth * 4, gray.count >= width * height else { return frame }
        func darkRow(_ y: Int) -> Bool {
            var dark = 0
            for x in 0..<width where gray[y * width + x] < 128 { dark += 1 }
            return dark * 2 >= width
        }
        func darkColumn(_ x: Int) -> Bool {
            var dark = 0
            for y in 0..<height where gray[y * width + x] < 128 { dark += 1 }
            return dark * 2 >= height
        }
        while frame.top < depth, darkRow(frame.top) { frame.top += 1 }
        while frame.bottom < depth, darkRow(height - 1 - frame.bottom) { frame.bottom += 1 }
        while frame.left < depth, darkColumn(frame.left) { frame.left += 1 }
        while frame.right < depth, darkColumn(width - 1 - frame.right) { frame.right += 1 }
        return frame
    }

    /// Calls `body` with the index of every pixel the frame covers.
    static func forEachPixel(of frame: Frame, width: Int, height: Int, _ body: (Int) -> Void) {
        guard !frame.isEmpty else { return }
        for y in 0..<height {
            let edgeRow = y < frame.top || y >= height - frame.bottom
            for x in 0..<width where edgeRow || x < frame.left || x >= width - frame.right {
                body(y * width + x)
            }
        }
    }

    /// The page's grey with its frame made paper, so nothing judged from
    /// the grey — a staff, a word, the shade — takes the frame for ink.
    static func erased(_ gray: [UInt8], width: Int, height: Int, frame: Frame) -> [UInt8] {
        guard !frame.isEmpty else { return gray }
        var out = gray
        forEachPixel(of: frame, width: width, height: height) { out[$0] = 255 }
        return out
    }
}
