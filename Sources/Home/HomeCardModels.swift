//
//  HomeCardModels.swift
//  SolaPraise
//
//  The shortcuts on the 오늘 screen's shelf: a user-owned list. Each
//  points at one concrete thing — a specific channel's episode for the
//  day, a specific playlist, a video, a search kept — so the shelf stays
//  exactly as short as the user wants it.
//
//  The screen itself is not this list any more: it is the day's way
//  from the Word to praise (HomeView), and the shelf sits under it.
//  오늘의 시편, 시편 듣기 and 검색 were cards once and are steps of that
//  way now; their kinds stay so that a card saved by an older build
//  still reads, and HomeView removes it.
//

import Foundation
import SwiftData

enum HomeCardKind: String, Codable, CaseIterable, Identifiable {
    case reading      // (a step now) 시편 — today's psalm
    case channel      // one whitelisted channel's episode for the day
    case playlist     // one YouTube playlist, tap to play
    case search       // (the bar under the screen now) jump to search
    case psalmAudio   // (a step now) a reading of today's psalm, for the car
    // ── User-made cards ──────────────────────────────────────
    case video        // one pasted YouTube link, tap to play
    case topic        // a saved search term, tap to run it

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .reading:  return "text.book.closed"
        case .channel:  return "play.rectangle"
        case .playlist: return "music.note.list"
        case .search:     return "magnifyingglass"
        case .psalmAudio: return "headphones"
        case .video:      return "play.circle"
        case .topic:      return "text.magnifyingglass"
        }
    }
}

@Model
final class HomeCard {
    var kindRaw: String
    /// Channel id (UC…), playlist id, video id, or a search term.
    /// Nil for reading and search.
    var targetId: String?
    /// Display name captured at add time, so a playlist card can render
    /// before (or without) a network round trip.
    var title: String
    var sortOrder: Int
    var addedAt: Date

    init(kind: HomeCardKind, targetId: String? = nil, title: String, sortOrder: Int = 0) {
        self.kindRaw = kind.rawValue
        self.targetId = targetId
        self.title = title
        self.sortOrder = sortOrder
        self.addedAt = Date()
    }

    var kind: HomeCardKind {
        get { HomeCardKind(rawValue: kindRaw) ?? .channel }
        set { kindRaw = newValue.rawValue }
    }

    /// Identity for dedupe: one card per target, plus one each of the
    /// singleton kinds.
    var dedupeKey: String { "\(kindRaw)-\(targetId ?? "-")" }
}
