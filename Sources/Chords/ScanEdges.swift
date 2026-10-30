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
//  least half its pixels are darker than paper, as deep as an eighth of
//  the page — a photo or a PDF can carry a thick black padding, not just
//  a hairline. Then a safe margin further in: where black meets paper a
//  scan, a JPEG or a page drawn at another size leaves a row or two of
//  grey, too light to count as frame, which inverted is still a pale line
//  round the page. A printed border stands well in from the edge and is
//  never reached.
//
//  CoreGraphics only, so Tools/check-scan-edges.swift runs it on a Mac.
//

import Foundation

enum ScanEdges {
    /// How far past the frame's last dark row the page is still taken as
    /// frame, in pixels: the grey seam between black and paper.
    static let margin = 5
    /// Darker than this is not paper.
    static let darkLevel: UInt8 = 180

    /// How many rows and columns of frame each edge carries: 0 where none.
    struct Frame: Equatable, Codable {
        var top = 0, bottom = 0, left = 0, right = 0
        var isEmpty: Bool { top == 0 && bottom == 0 && left == 0 && right == 0 }
    }

    /// The frame on a page's grey pixels, `width` to a row.
    static func frame(gray: [UInt8], width: Int, height: Int) -> Frame {
        var frame = Frame()
        guard width >= 64, height >= 64, gray.count >= width * height else { return frame }
        let deepest = min(width, height) / 8
        func darkRow(_ y: Int) -> Bool {
            var dark = 0
            for x in 0..<width where gray[y * width + x] < darkLevel { dark += 1 }
            return dark * 2 >= width
        }
        func darkColumn(_ x: Int) -> Bool {
            var dark = 0
            for y in 0..<height where gray[y * width + x] < darkLevel { dark += 1 }
            return dark * 2 >= height
        }
        while frame.top < deepest, darkRow(frame.top) { frame.top += 1 }
        while frame.bottom < deepest, darkRow(height - 1 - frame.bottom) { frame.bottom += 1 }
        while frame.left < deepest, darkColumn(frame.left) { frame.left += 1 }
        while frame.right < deepest, darkColumn(width - 1 - frame.right) { frame.right += 1 }
        // The seam: a safe margin past each edge that has a frame.
        if frame.top > 0 { frame.top += margin }
        if frame.bottom > 0 { frame.bottom += margin }
        if frame.left > 0 { frame.left += margin }
        if frame.right > 0 { frame.right += margin }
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
