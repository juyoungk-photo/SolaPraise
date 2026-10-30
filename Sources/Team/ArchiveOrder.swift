//
//  ArchiveOrder.swift
//  SolaPraise
//
//  Where a service's songs go in the archive playlist.
//
//  Newest at the top: the last service's songs first, in the order they
//  were sung. A song the team sang before is not added a second time — its
//  old entry moves up to the new service, so the list reads as "when did we
//  last sing this", and a duplicate that crept in earlier is removed.
//
//  Kept apart from ServiceArchive so the position arithmetic can be run
//  without the network (Tools/check-archive-order.swift). It fails quietly
//  otherwise: a step aimed one slot off still succeeds, and the list is
//  simply in the wrong order.
//

import Foundation

enum ArchiveOrder {

    struct Entry: Equatable {
        /// The playlist item id; nil for one this plan adds.
        let itemId: String?
        let videoId: String?
    }

    enum Step: Equatable {
        case remove(itemId: String)
        case move(itemId: String, videoId: String, to: Int)
        case add(videoId: String, at: Int)
    }

    /// The writes that put `wanted` at positions 0..<count, in order, with
    /// one entry each. `existing` is the playlist in position order.
    ///
    /// Removals come first, so every position after them is counted in a
    /// list that no longer has the extra copies. Then each song is placed at
    /// its slot: YouTube shifts the rest itself, and the songs already placed
    /// sit above that slot, so a later step never disturbs an earlier one.
    static func plan(existing: [Entry], wanted: [String]) -> [Step] {
        var list = existing
        var steps: [Step] = []

        for videoId in wanted {
            let copies = list.indices.filter { list[$0].videoId == videoId }
            for index in copies.dropFirst().reversed() {
                if let id = list[index].itemId { steps.append(.remove(itemId: id)) }
                list.remove(at: index)
            }
        }

        for (slot, videoId) in wanted.enumerated() {
            if let index = list.firstIndex(where: { $0.videoId == videoId }) {
                guard index != slot else { continue }
                let entry = list.remove(at: index)
                if let id = entry.itemId {
                    steps.append(.move(itemId: id, videoId: videoId, to: slot))
                }
                list.insert(entry, at: slot)
            } else {
                steps.append(.add(videoId: videoId, at: slot))
                list.insert(Entry(itemId: nil, videoId: videoId), at: slot)
            }
        }
        return steps
    }
}
