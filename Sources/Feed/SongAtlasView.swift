//
//  SongAtlasView.swift
//  SolaPraise
//
//  Song Map (beta): a way to find one song. Pick a theme and its songs
//  split into columns by key — or a key, split by theme; or by 빠르기 —
//  every title in sight. Tap a title and the songs sung before or after it
//  light up where they stand in the map; tap it again to open its page.
//
//  WHY: the first map put every song among its themes on a ring. It showed
//  how many songs each theme had, which meant little, and a dot opened
//  what felt like a random song (user, 2026-11-19: 「결국 한 노래를
//  찾아내는 데 유용한 시각화, 그리고 연결성」). A leader looks for a song
//  as 「감사, G로」; the map now asks it that way.
//
//  iPhone and iPad alike: the choices a row of chips, the columns side by
//  side, scrolling sideways where they do not fit.
//

import SwiftUI

struct SongAtlasView: View {
    @ObservedObject private var store = SongIndexStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    typealias Axis = SongIndex.Built.MapAxis

    @AppStorage("songMap.first") private var first: Axis = .theme
    @AppStorage("songMap.split") private var split: Axis = .key
    @State private var choice: String?
    /// The title tapped once: its neighbours light up; a second tap opens it.
    @State private var selected: String?
    /// A song opened from here: pushed on this stack, not a sheet over it.
    @State private var opened: String?
    /// Pushed onto a song page's own stack rather than a sheet of its own.
    var standalone = true

    var body: some View {
        if standalone {
            NavigationStack { page }
                .environment(\.closeSongSheet, dismiss)
        } else {
            page
        }
    }

    private var page: some View {
        let built = store.built
        let choices = built.mapChoices(first)
        let current = choice.flatMap { c in choices.contains { $0.name == c } ? c : nil } ?? choices.first?.name
        let columns = current.map { built.mapColumns(first, $0, by: split) } ?? []
        let lit = litIDs(built)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                axes
                choiceRow(choices, current: current)
                if columns.isEmpty {
                    Text(store.isBuilding ? "곡을 모으는 중…" : "이 갈래에 곡이 아직 없습니다.")
                        .font(.dense(.footnote))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(columns, id: \.name) { column in
                                columnView(column.name, column.entries, lit: lit)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) { selectionBar(built, shown: Set(columns.flatMap { $0.entries.map(\.id) })) }
        .navigationTitle("Song Map")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Text("Song Map").font(.headline)
                    BetaChip()
                }
            }
            ToolbarItem(placement: .cancellationAction) { if standalone { Button("닫기") { dismiss() } } }
        }
        .navigationDestination(item: $opened) { SongPageView(start: $0, standalone: false) }
        .onChange(of: first) { _, now in
            choice = nil
            selected = nil
            if split == now { split = Axis.allCases.first { $0 != now } ?? .key }
        }
        .onChange(of: split) { _, _ in selected = nil }
    }

    // MARK: - What to look by

    private var axes: some View {
        HStack(spacing: 8) {
            Picker("먼저", selection: $first) {
                ForEach(Axis.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
            Picker("갈라서", selection: $split) {
                ForEach(Axis.allCases.filter { $0 != first }) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 150)
        }
        .padding(.horizontal, 16)
    }

    private func choiceRow(_ choices: [(name: String, count: Int)], current: String?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(choices, id: \.name) { item in
                    let on = item.name == current
                    Button {
                        choice = item.name
                        selected = nil
                    } label: {
                        Text("\(item.name) \(item.count)")
                            .font(.dense(.caption).weight(.medium))
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(on ? Color.accentColor : Color(.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - The columns

    private func columnView(_ name: String, _ entries: [SongIndex.Entry], lit: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(name).font(.dense(.headline))
                Text("\(entries.count)").font(.dense(.caption)).foregroundStyle(.tertiary)
            }
            .padding(.bottom, 2)
            ForEach(entries) { entry in
                let isSelected = entry.id == selected
                let isLit = lit.contains(entry.id)
                Button {
                    if isSelected { opened = entry.id } else { selected = entry.id }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        // The team's own songs marked: the ones it knows.
                        Circle().fill(entry.isTeamSong ? Color.accentColor : .clear).frame(width: 4, height: 4)
                        Text(entry.title)
                            .font(.dense(.subheadline))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor.opacity(0.14) : isLit ? Color.green.opacity(0.16) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isSelected ? "곡 화면 열기" : "이어 부른 곡 표시")
            }
        }
        .frame(width: sizeClass == .regular ? 190 : 150, alignment: .topLeading)
    }

    /// The songs sung just before or after the one tapped.
    private func litIDs(_ built: SongIndex.Built) -> Set<String> {
        guard let selected else { return [] }
        return Set((built.steps(.after, from: selected) + built.steps(.before, from: selected)).map(\.entry.id))
    }

    /// The song tapped, and its neighbours by name — those outside the
    /// columns too, which a light in the map cannot show.
    @ViewBuilder
    private func selectionBar(_ built: SongIndex.Built, shown: Set<String>) -> some View {
        if let selected, let entry = built.entry(selected) {
            let around = (built.steps(.after, from: selected) + built.steps(.before, from: selected)).map(\.entry)
            let inView = around.filter { shown.contains($0.id) }.count
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.dense(.subheadline).weight(.semibold)).lineLimit(1)
                        Text(around.isEmpty ? "앞뒤로 이어 부른 곡을 아직 모릅니다"
                             : inView > 0 ? "초록: 앞뒤로 이어 부른 곡 · 이 표 밖 \(around.count - inView)곡"
                                          : "앞뒤로 이어 부른 곡은 모두 이 표 밖에 있습니다")
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("곡 화면") { opened = selected }
                        .buttonStyle(.borderedProminent)
                        .font(.dense(.subheadline))
                }
                let outside = around.filter { !shown.contains($0.id) }
                if !outside.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(outside) { other in
                                Button { opened = other.id } label: {
                                    Text(other.title)
                                        .font(.dense(.caption))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(Color.green.opacity(0.16)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
        }
    }
}

extension EnvironmentValues {
    /// Closes the sheet a song page sits in — its own, or the Song Map's
    /// or 흐름's it was pushed onto — so what it starts playing is seen:
    /// the player is under the sheet.
    @Entry var closeSongSheet: DismissAction?
}

extension View {
    /// The iPad's form sheet, sized to a width and height of its own — the
    /// system keeps it inside the screen; the iPhone's sheet is full width
    /// either way.
    @ViewBuilder
    func widerFormOnIPad(width: CGFloat = 640, height: CGFloat? = nil) -> some View {
        if #available(iOS 18.0, *) {
            frame(idealWidth: width, idealHeight: height)
                .presentationSizing(.form.fitted(horizontal: true, vertical: height != nil))
        } else {
            self
        }
    }

    /// The larger page presentation where the system has it (iOS 18); the
    /// iPhone's sheet is full width either way.
    @ViewBuilder
    func pageSizedOnIPad() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }
}
