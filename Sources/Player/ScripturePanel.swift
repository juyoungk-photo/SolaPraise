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

struct ScripturePanel: View {
    /// Whole-chapter Psalms come from the bundle; anything else is a passage
    /// fetched from ESV, because 개역한글 is bundled for the Psalms only.
    let passage: ScriptureReference.Passage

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

                    // Say why there is no Korean here instead of just
                    // showing English. Outside the Psalms the app has no
                    // Korean text it may serve: 개역한글 is bundled for the
                    // Psalms alone, and 새번역 and 개역개정 are licensed by
                    // 대한성서공회 directly, through no API. Silently landing
                    // on ESV looks like a setting stuck in the wrong place.
                    if data.translation == .esv, !passage.isPsalms,
                       ReadingSettings.extraVersion == nil {
                        Text("이 본문은 영어(ESV)로만 볼 수 있습니다. 한글 개역한글은 시편만 앱에 들어 있고, 다른 번역본은 설정 → 번역본 추가에서 연결할 수 있습니다.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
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

            Spacer()

            if passage.isPsalms || ReadingSettings.extraVersion != nil {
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
            }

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
            if passage.isPsalms, passage.verses == nil {
                data = try await store.chapter(passage.chapter, in: shown)
            } else if shown == .extra, let version = ReadingSettings.extraVersion {
                data = BibleChapter(
                    chapter: passage.chapter,
                    verses: try await store.extraPassage(passage.esvQuery,
                                                         versionId: version.id),
                    translation: .extra
                )
            } else {
                // Everything outside the Psalms comes from a licensed source,
                // because 개역한글 is bundled for the Psalms alone.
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
