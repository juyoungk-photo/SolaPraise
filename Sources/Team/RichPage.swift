//
//  RichPage.swift
//  SolaPraise
//
//  One page of a member's drawing as PencilKit keeps it — split from
//  ScoreInk.swift so the room's Message (which carries it) compiles on its
//  own, without UIKit, for Tools/check-firebase-relay.swift.
//

import Foundation
import CoreGraphics
import PencilKit
import CryptoKit

/// A page as PencilKit drew it, and the size it was drawn at — so it is
/// laid on a page of another size, on another device, at its place.
struct RichPage: Codable, Equatable {
    var data: Data
    var width: CGFloat
    var height: CGFloat

    /// Which drawing this is, to tell a new one from the one shown.
    var key: String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The drawing, scaled to a page `size` points across.
    func drawing(for size: CGSize) -> PKDrawing? {
        guard let drawing = try? PKDrawing(data: data), width > 0 else { return nil }
        let scale = size.width / width
        return abs(scale - 1) < 0.001 ? drawing : drawing.transformed(using: CGAffineTransform(scaleX: scale, y: scale))
    }
}
