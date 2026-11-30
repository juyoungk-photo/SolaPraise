//
//  catalog-page-heads.swift
//  SolaPraise
//
//  The text at the head of each chart page — title, English title,
//  credits, a scripture line — as Vision reads it, with where each line
//  stands, so Tools/build-song-catalog.py can tell a title (large, centred)
//  from a composer (small, to the right) from a lyric (low, in the staff).
//
//  WHY: the pages collected for the chord reader carry their own titles
//  and credits, and a songbook page has nothing else to name it by. Read
//  once, kept outside the repository with the pages themselves.
//
//  Input: a TSV of `name<TAB>path`. Output: one JSON line a page,
//  {"name", "lines": [{"text", "x", "w", "y", "h"}]} — x, w and y as
//  fractions of the page, h in pixels with the page drawn 1600 wide —
//  every line in the top quarter, top first.
//
//  With --whole, every line of the page: its lyrics too, for
//  Tools/judge-song-themes.py, which reads them from this tool's output as
//  it comes and keeps none of it — do not send that to a file.
//
//  Run:
//      swiftc -O -o /tmp/catalog-heads Tools/catalog-page-heads.swift
//      /tmp/catalog-heads pages.tsv > heads.jsonl
//
//  Not a check: it reads files that are not in the repository.
//

import Foundation
import Vision
import CoreGraphics
import ImageIO

let whole = CommandLine.arguments.contains("--whole")
let listing = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
for row in listing.split(separator: "\n") {
    let fields = row.split(separator: "\t").map(String.init)
    guard fields.count >= 2,
          let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: fields[1]) as CFURL, nil),
          let raw = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        FileHandle.standardError.write("skip \(fields.first ?? "")\n".data(using: .utf8)!)
        continue
    }
    // Drawn 1600 wide on white: small pages read better enlarged, and a
    // transparent PNG reads as black without the white under it.
    let width = 1600, height = Int(CGFloat(raw.height) * 1600 / CGFloat(raw.width))
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    context.draw(raw, in: CGRect(x: 0, y: 0, width: width, height: height))
    let quarter = whole ? height : height / 4
    guard let page = context.makeImage(), let top = page.cropping(to: CGRect(x: 0, y: 0, width: width, height: quarter)) else { continue }

    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["ko-KR", "en-US"]
    request.usesLanguageCorrection = false
    request.recognitionLevel = .accurate
    try VNImageRequestHandler(cgImage: top).perform([request])

    let lines: [[String: Any]] = (request.results ?? []).compactMap { observation in
        guard let text = observation.topCandidates(1).first?.string else { return nil }
        let box = observation.boundingBox
        return ["text": text,
                "x": Double(box.minX), "w": Double(box.width),
                "y": Double(1 - box.maxY) * Double(quarter) / Double(height),
                "h": Double(box.height) * Double(quarter)]
    }.sorted { ($0["y"] as! Double) < ($1["y"] as! Double) }
    let record: [String: Any] = ["name": fields[0], "lines": lines]
    let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)
}
