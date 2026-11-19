//
//  ChannelJumpBar.swift
//  SolaPraise
//
//  Row of channel shortcuts pinned above a feed.
//
//  Styling is deliberately explicit rather than `.bar` + `.quaternary`: that
//  combination rendered as an empty black band on device while showing chips
//  correctly in the simulator.
//

import SwiftUI

struct ChannelJumpBar: View {
    let channels: [Channel]
    let onSelect: (Channel) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(channels) { channel in
                    chip(channel)
                        .onTapGesture { onSelect(channel) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(height: 48)
        .background(Color(.systemBackground))
    }

    private func chip(_ channel: Channel) -> some View {
        HStack(spacing: 5) {
            if let url = channel.thumbnailURL {
                CachedAsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Circle().fill(Color.secondary.opacity(0.3))
                }
                .frame(width: 18, height: 18)
                .clipShape(Circle())
            } else {
                Image(systemName: channel.isPinned ? "pin.fill" : "play.rectangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.accentColor)
            }
            Text(channel.shortTitle)
                .lineLimit(1)
                .foregroundStyle(Color.primary)
        }
        .font(.caption2.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color(.secondarySystemBackground)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .contentShape(Capsule())
    }
}

/// A filter chip: filled when selected. Shared by 찬양's filter row and the
/// year row on a channel page, so a filter looks like a filter everywhere.
struct FilterChip: View {
    let title: String
    var thumbnail: URL? = nil
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let thumbnail {
                    CachedAsyncImage(url: thumbnail) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Circle().fill(Color.secondary.opacity(0.3))
                    }
                    .frame(width: 18, height: 18)
                    .clipShape(Circle())
                }
                Text(title).lineLimit(1)
            }
            .font(.caption2.weight(isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(isSelected
                               ? Color.accentColor
                               : Color(.secondarySystemBackground))
            )
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? Color.clear : Color.primary.opacity(0.12),
                    lineWidth: 0.5
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Pinning

/// Pin or unpin a playlist from wherever it is shown.
///
/// Pinning also files the playlist on a feed, because the two go together: you
/// pin something so it is waiting for you on the tab you open, and a playlist
/// with no purpose has no tab to wait on.
struct PlaylistPinButton: View {
    let playlist: CachedPlaylist
    let purpose: Purpose
    let save: () -> Void

    var body: some View {
        Button {
            playlist.isPinned.toggle()
            // Unpinned means not shown: filed on no feed, so it does not
            // drop from under its channel into the 고정됨 list at the top.
            playlist.purposeRaw = playlist.isPinned ? purpose.rawValue : nil
            save()
        } label: {
            Label(
                playlist.isPinned ? "고정 해제" : "\(purpose.title)에 고정",
                systemImage: playlist.isPinned ? "pin.slash" : "pin"
            )
        }
    }
}

/// Files a playlist on the other tab, pinned as it was.
///
/// A playlist comes to a tab from wherever it was added — a home card, a
/// channel's page — and one on the wrong tab could only be taken down and
/// added again.
struct PlaylistMoveButton: View {
    let playlist: CachedPlaylist
    let purpose: Purpose
    let save: () -> Void

    init(playlist: CachedPlaylist, to purpose: Purpose, save: @escaping () -> Void) {
        self.playlist = playlist
        self.purpose = purpose
        self.save = save
    }

    var body: some View {
        Button {
            playlist.purposeRaw = purpose.rawValue
            save()
        } label: {
            Label("\(purpose.title)으로 옮기기", systemImage: purpose.symbolName)
        }
    }
}
