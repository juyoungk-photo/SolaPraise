//
//  ScripturePanel.swift
//  SolaPraise
//
//  The passage, under the video that is reading it.
//
//  A 시편 reading video gives you nothing to look at — the player shows a
//  static frame for twenty minutes while someone reads. Putting the text
//  below it means you can follow along, and it needs no player surgery: the
//  video stays exactly where it is and the page simply scrolls further.
//

import SwiftUI

/// 개역개정 and 새번역, this passage, on 대한성서공회's site (OfficialBible).
/// Above the text wherever scripture is shown, so it is not a chapter's scroll
/// away.
struct OfficialBibleLinks: View {
    let passage: ScriptureReference.Passage
    var openOutside: ((URL) -> Void)? = nil

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 8) {
            Text("대한성서공회에서 읽기")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            ForEach(ScriptureReference.OfficialBible.allCases) { bible in
                if let page = passage.page(in: bible) {
                    Button {
                        if let openOutside { openOutside(page) } else { openURL(page) }
                    } label: {
                        Label(bible.name, systemImage: "arrow.up.forward")
                            .labelStyle(.titleAndIcon)
                            .font(.caption.weight(.semibold))
                            .fixedSize()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}

struct ScripturePanel: View {
    /// 개역한글 comes from the bundle, any book; ESV and a third translation
    /// are fetched.
    let passage: ScriptureReference.Passage
    /// How a page outside the app is opened. The player passes its own, which
    /// carries the song into PiP first so it can be read along with.
    var openOutside: ((URL) -> Void)? = nil

    @EnvironmentObject private var daily: DailyReading
    @StateObject private var store = BibleStore()

    @State private var data: BibleChapter?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var isExpanded = true
    @State private var translation: BibleTranslation?

    /// Its own translation, seeded from the app's. Reading along with a Korean
    /// video while the screen shows ESV is a real thing to want, and flipping
    /// it here should not change what the 시편 tab opens with tomorrow.
    private var shown: BibleTranslation { translation ?? daily.translation }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if isExpanded {
                OfficialBibleLinks(passage: passage, openOutside: openOutside)

                if isLoading && data == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                } else if let message = errorMessage, data == nil {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let data {
                    verses(data)
                    // Required wherever the text appears, not only on the
                    // reading screen.
                    ScriptureAttribution(translation: data.translation)
                        .padding(.top, 2)

                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: "\(passage.esvQuery)-\(shown.rawValue)") { await load() }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.book.closed")
                .font(.footnote)
                .foregroundStyle(.tint)

            Text(passage.display)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer()

            Picker("", selection: Binding(
                get: { shown },
                set: { if $0.isAvailable { translation = $0 } }
            )) {
                ForEach(BibleTranslation.offered) { option in
                    Text(option.displayName)
                        .foregroundStyle(option.isAvailable ? Color.primary : Color.secondary)
                        .tag(option)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()

            Button {
                withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.footnote)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    private func verses(_ chapter: BibleChapter) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(chapter.verses) { verse in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(verse.number)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: 20, alignment: .trailing)
                    Text(verse.text)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            if shown == .krv {
                data = BibleChapter(chapter: passage.chapter,
                                    verses: try store.krvPassage(passage),
                                    translation: .krv)
            } else if passage.isPsalms, passage.verses == nil {
                data = try await store.chapter(passage.chapter, in: shown)
            } else if shown == .extra, let version = ReadingSettings.extraVersion {
                data = BibleChapter(
                    chapter: passage.chapter,
                    verses: try await store.extraPassage(passage.esvQuery,
                                                         versionId: version.id),
                    translation: .extra
                )
            } else {
                data = BibleChapter(chapter: passage.chapter,
                                    verses: try await store.esvPassage(passage.esvQuery),
                                    translation: .esv)
            }
        } catch {
            data = nil
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
