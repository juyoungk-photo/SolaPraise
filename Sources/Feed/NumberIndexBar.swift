//
//  NumberIndexBar.swift
//  SolaPraise
//
//  The thumb index of a numbered book — the 찬송가, each songbook — and
//  the pieces its pages are drawn with: the index itself, a page's rows
//  read down in one column or two, and ‹ › to turn at the foot.
//
//  WHY: see NumberPages. One index for every book by number, so a book
//  added later is leafed through the same way and none is left a single
//  list of thousands (user, 2026-11-29: 「필요한 곳에 같은 UI」).
//
//  The index wraps on both devices rather than scrolling sideways on
//  iPhone as the other chip rows do: it is there to reach any page in one
//  press, and a page off the edge of a strip is a page to scroll for.
//  iPad lays a page in two columns — a hundred numbers, fifty to a side;
//  iPhone has one column and fifty to a page, the same height to read.
//

import SwiftUI

struct NumberIndexBar: View {
    let pages: NumberPages
    /// A number on the open page.
    @Binding var at: Int

    /// Numbers to a page for the width: a hundred where two columns fit.
    static func size(_ sizeClass: UserInterfaceSizeClass?) -> Int { sizeClass == .regular ? 100 : 50 }
    static func columns(_ sizeClass: UserInterfaceSizeClass?) -> Int { sizeClass == .regular ? 2 : 1 }

    var body: some View {
        let open = pages.page(holding: at)
        let section = pages.section(of: open)
        VStack(alignment: .leading, spacing: 6) {
            if !pages.sections.isEmpty {
                ChipFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(pages.sections.enumerated()), id: \.element.id) { n, item in
                        chip(item.title, on: n == section, wide: true) {
                            at = pages.pages[item.pages.lowerBound].first
                        }
                    }
                }
            }
            let shown = section.map { Array(pages.sections[$0].pages) } ?? Array(pages.pages.indices)
            ChipFlow(spacing: 6, lineSpacing: 6) {
                ForEach(shown, id: \.self) { n in
                    chip("\(pages.pages[n].first)", on: n == open, wide: false) { at = pages.pages[n].first }
                        .accessibilityLabel("\(pages.pages[n].title)번")
                }
            }
        }
        .padding(.horizontal, 16)
    }

    /// A section is a wider, quieter chip over the pages; a page is a tab
    /// of one width, so the row reads as a ruler of numbers.
    private func chip(_ title: String, on: Bool, wide: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(title)
                .font(.dense(.caption).weight(.semibold).monospacedDigit())
                .foregroundStyle(on ? (wide ? Color.accentColor : Color.white) : Color.primary)
                .frame(minWidth: wide ? nil : 34)
                .padding(.horizontal, wide ? 10 : 6)
                .padding(.vertical, 6)
                .background {
                    if wide {
                        Capsule().strokeBorder(on ? Color.accentColor : Color(.separator), lineWidth: on ? 1.5 : 1)
                    } else {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(on ? Color.accentColor : Color(.tertiarySystemFill))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// ‹ the page before · the page after ›, at the foot of a page: reading
/// on is one press, not a way back up to the index.
struct NumberPageTurn: View {
    let pages: NumberPages
    @Binding var at: Int

    var body: some View {
        let open = pages.page(holding: at)
        HStack {
            if open > 0 {
                Button { at = pages.pages[open - 1].first } label: {
                    Label(pages.pages[open - 1].title, systemImage: "chevron.left")
                }
            }
            Spacer()
            if open + 1 < pages.pages.count {
                Button { at = pages.pages[open + 1].first } label: {
                    HStack(spacing: 4) { Text("다음 쪽 \(pages.pages[open + 1].title)"); Image(systemName: "chevron.right") }
                }
            }
        }
        .font(.dense(.subheadline).weight(.semibold).monospacedDigit())
        .buttonStyle(.bordered)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }
}

/// Rows read down: one column, or several side by side — down the left,
/// then the right, as a book's index runs. Not lazy: it is for a page, a
/// hundred rows at most.
struct PageColumns<Item, Row: View>: View {
    let items: [Item]
    let columns: Int
    /// The row for an item, with its place among `items`.
    @ViewBuilder let row: (Int, Item) -> Row

    var body: some View {
        let columns = max(columns, 1)
        let each = (items.count + columns - 1) / columns
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(0..<columns), id: \.self) { column in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated().dropFirst(column * each).prefix(each)), id: \.offset) { index, item in
                        row(index, item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}
