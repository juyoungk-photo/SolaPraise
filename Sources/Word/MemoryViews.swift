//
//  MemoryViews.swift
//  SolaPraise
//
//  암송: the step on the 말씀 tab, learning a verse in steps, choosing one
//  to learn, and the list of them all (MemoryVerses says the rules).
//
//  The text is the bundled 개역한글, with its notice wherever it is shown
//  and the Society's own pages a press away for 개역개정 and 새번역. A
//  reader who memorises in another wording types it in; then that is what
//  is hidden and shown.
//

import SwiftUI

// MARK: - The step

/// 암송 on the 말씀 tab: the verse being learnt, one learnt verse to say
/// again today, and the way to the rest.
///
/// A view of its own, so that the tab is not drawn again when a verse is
/// marked.
struct MemoryStep: View {
    /// The week's passages a verse can be chosen from: 주일 본문, 오늘 본문.
    let sources: [MemoryAddSheet.Source]

    @ObservedObject private var store = MemoryVerseStore.shared
    @StateObject private var bible = BibleStore()
    @State private var practicing: Practice?
    @State private var adding = false
    @State private var showsAll = false
    /// The verse being learnt, as text: read off the main drawing.
    @State private var preview = ""

    struct Practice: Identifiable {
        let verse: String
        var recall = false
        var id: String { verse + (recall ? "!" : "") }
    }

    var body: some View {
        let learning = store.learning
        let learnt = store.verses.filter(\.isMemorized).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TodayStepTitle(title: "암송", symbol: "quote.opening")
                Spacer(minLength: 8)
                if !store.verses.isEmpty {
                    Button { showsAll = true } label: {
                        HStack(spacing: 3) {
                            Text(learnt > 0 ? "외운 구절 \(learnt)" : "구절 \(store.verses.count)")
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
            }

            if let learning {
                VStack(alignment: .leading, spacing: 4) {
                    Text(learning.title)
                        .font(.title3.weight(.semibold))
                    if !preview.isEmpty {
                        Text(preview)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 8) {
                    Button { practicing = Practice(verse: learning.id) } label: {
                        Label("외우기", systemImage: "eye.slash")
                    }
                    .buttonStyle(TodayActionStyle(prominent: true))
                    .accessibilityLabel("\(learning.title) 외우기")
                    Button { adding = true } label: { Label("구절 추가", systemImage: "plus") }
                        .buttonStyle(TodayActionStyle())
                }
            } else {
                Text(store.verses.isEmpty
                     ? "주일 본문이나 오늘 본문에서 한 절을 골라 외워 보세요. 「요 3:16」처럼 적어서 고를 수도 있습니다."
                     : "외우는 중인 구절이 없습니다. 다음 구절을 골라 보세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { adding = true } label: { Label("구절 고르기", systemImage: "plus") }
                    .buttonStyle(TodayActionStyle(prominent: true))
            }

            // A learnt verse comes back, one a day: the longest unsaid.
            if let recall = store.toRecall {
                Divider()
                Button { practicing = Practice(verse: recall.id, recall: true) } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("다시 떠올리기")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                            Text(recall.title)
                                .font(.subheadline)
                                .foregroundStyle(Color.primary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.counterclockwise.circle")
                            .font(.title3)
                            .foregroundStyle(.tint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(recall.title) 다시 떠올리기")
            }
        }
        .todayStep()
        .task(id: learning?.id) { preview = learning.map(text) ?? "" }
        .onChange(of: learning?.ownText) { _, _ in preview = learning.map(text) ?? "" }
        .sheet(item: $practicing) { MemoryPracticeView(verseId: $0.verse, recall: $0.recall) }
        .sheet(isPresented: $adding) { MemoryAddSheet(sources: sources) }
        .sheet(isPresented: $showsAll) {
            NavigationStack { MemoryVersesView(sources: sources) }
        }
        #if DEBUG
        // -uiTestWord memory | recall | add | verses: the sheets, opened.
        .task {
            // A moment later, as the tab's own (WordFeedView.runHarness).
            try? await Task.sleep(for: .seconds(2))
            switch DebugHarness.word {
            case "memory": practicing = store.learning.map { Practice(verse: $0.id) }
            case "recall": practicing = store.toRecall.map { Practice(verse: $0.id, recall: true) }
            case "add": adding = true
            case "verses": showsAll = true
            default: break
            }
        }
        #endif
    }

    private func text(_ verse: MemoryVerse) -> String {
        if let own = verse.ownText { return own }
        guard let passage = verse.passage, let verses = try? bible.krvPassage(passage) else { return "" }
        return verses.map(\.text).joined(separator: " ")
    }
}

// MARK: - Learning one

/// One verse, learnt in steps: read, half hidden, first letters, hidden —
/// and 「잠깐 보기」 when a word will not come.
struct MemoryPracticeView: View {
    let verseId: String
    /// A learnt verse said again: opened hidden, and closed by 「떠올렸어요」.
    var recall = false

    @ObservedObject private var store = MemoryVerseStore.shared
    @StateObject private var bible = BibleStore()
    @Environment(\.dismiss) private var dismiss

    @State private var stage = MemoryVerses.Stage.read
    /// Which half is hidden at 「절반」.
    @State private var turn = 0
    @State private var peeking = false
    @State private var verses: [BibleVerse] = []
    @State private var failure: String?
    @State private var writingOwn = false
    @State private var own = ""

    var body: some View {
        NavigationStack {
            Group {
                if let verse = store.verse(verseId) {
                    page(verse)
                } else {
                    ContentUnavailableView("구절이 없습니다", systemImage: "quote.opening")
                }
            }
            .navigationTitle(recall ? "다시 떠올리기" : "암송")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
        }
        .onAppear {
            if recall { stage = .hidden }
            #if DEBUG
            if let asked = DebugHarness.wordStage, let found = MemoryVerses.Stage(rawValue: asked) { stage = found }
            #endif
            load()
        }
    }

    private func page(_ verse: MemoryVerse) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(verse.title)
                    .font(.title2.weight(.bold))

                Picker("단계", selection: $stage) {
                    ForEach(MemoryVerses.Stage.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: stage) { _, _ in peeking = false }

                words(verse)

                if stage != .read {
                    HStack(spacing: 8) {
                        Button { peeking.toggle() } label: {
                            Label(peeking ? "다시 가리기" : "잠깐 보기", systemImage: peeking ? "eye.slash" : "eye")
                        }
                        .buttonStyle(TodayActionStyle())
                        if stage == .half {
                            Button {
                                turn += 1
                                peeking = false
                            } label: { Label("다른 절반", systemImage: "arrow.left.arrow.right") }
                                .buttonStyle(TodayActionStyle())
                        }
                    }
                }

                Divider()

                if verse.isMemorized {
                    Button {
                        store.recalled(verse.id)
                        Toast.shared.show("\(verse.title) — 떠올렸습니다", symbol: "checkmark.circle.fill")
                        dismiss()
                    } label: { Label("떠올렸어요", systemImage: "checkmark") }
                        .buttonStyle(TodayActionStyle(prominent: true))
                    Button("다시 외우는 중으로") { store.setMemorized(false, id: verse.id) }
                        .font(.footnote)
                } else {
                    Button {
                        store.setMemorized(true, id: verse.id)
                        Toast.shared.show("\(verse.title) — 외운 구절에 두었습니다", symbol: "checkmark.circle.fill")
                        dismiss()
                    } label: { Label("외웠어요", systemImage: "checkmark") }
                        .buttonStyle(TodayActionStyle(prominent: true))
                }

                source(verse)
            }
            .padding(16)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $writingOwn) { ownSheet(verse) }
    }

    /// The verse as the stage shows it.
    @ViewBuilder
    private func words(_ verse: MemoryVerse) -> some View {
        let shown = peeking ? MemoryVerses.Stage.read : stage
        if let own = verse.ownText {
            Text(MemoryVerses.mask(own, stage: shown, turn: turn))
                .font(.title3)
                .lineSpacing(8)
                .fixedSize(horizontal: false, vertical: true)
        } else if verses.isEmpty {
            Text(failure ?? "본문을 읽는 중…")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(verses) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(line.number)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: 22, alignment: .trailing)
                        Text(MemoryVerses.mask(line.text, stage: shown, turn: turn))
                            .font(.title3)
                            .lineSpacing(8)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// Whose text it is, and the way to another wording.
    @ViewBuilder
    private func source(_ verse: MemoryVerse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if verse.ownText == nil {
                ScriptureAttribution(translation: .krv)
                if let passage = verse.passage { OfficialBibleLinks(passage: passage) }
            } else {
                Text("직접 적은 본문입니다.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Button(verse.ownText == nil ? "외우는 번역으로 직접 적기" : "직접 적은 본문 고치기") {
                own = verse.ownText ?? ""
                writingOwn = true
            }
            .font(.footnote)
        }
    }

    private func ownSheet(_ verse: MemoryVerse) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("개역개정·새번역처럼 평소 외우는 번역의 본문을 직접 적어 두면, 그 본문으로 가리고 보여 줍니다. 비워 두면 개역한글로 돌아갑니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $own)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("직접 적는 본문")
            }
            .padding(16)
            .navigationTitle(verse.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { writingOwn = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        store.setOwnText(own, id: verse.id)
                        writingOwn = false
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() {
        guard let passage = store.verse(verseId)?.passage else { return }
        do {
            verses = try bible.krvPassage(passage)
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - Choosing one

/// A verse to learn: out of the week's own passages, or one typed as the
/// Bible is opened — 「요 3:16」.
struct MemoryAddSheet: View {
    /// A passage of the week, and what it is: 「주일 본문」.
    struct Source: Identifiable, Equatable {
        let label: String
        let passage: ScriptureReference.Passage
        var id: String { label + passage.id }
    }

    let sources: [Source]

    @ObservedObject private var store = MemoryVerseStore.shared
    @StateObject private var bible = BibleStore()
    @Environment(\.dismiss) private var dismiss

    @State private var typed = ""
    /// The passage whose verses are listed.
    @State private var chosen: ScriptureReference.Passage?
    @State private var verses: [BibleVerse] = []
    /// The verses picked out of those listed.
    @State private var picked: ClosedRange<Int>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("요 3:16 · 시편 23편", text: $typed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onChange(of: typed) { _, text in
                            if let passage = ScriptureReference.lookUp(text) { choose(passage, all: passage.verses != nil) }
                        }
                        .accessibilityLabel("외울 구절 적기")

                    if !sources.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            TodaySectionLabel(title: "이번 주 본문에서")
                            ForEach(sources) { source in
                                Button { choose(source.passage, all: false) } label: {
                                    HStack(spacing: 8) {
                                        Text(source.label)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tint)
                                        Text(source.passage.display)
                                            .font(.subheadline)
                                            .foregroundStyle(Color.primary)
                                        Spacer(minLength: 8)
                                        if chosen == source.passage {
                                            Image(systemName: "checkmark").font(.caption).foregroundStyle(.tint)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 44)
                                    .background(Color(.secondarySystemBackground),
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let chosen {
                        listed(chosen)
                    } else {
                        Text("본문을 고르면 절이 나옵니다. 외울 절을 누르고, 여러 절이면 끝 절을 한 번 더 누르세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("외울 구절")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("담기") { add() }
                        .fontWeight(.semibold)
                        .disabled(picking == nil)
                }
            }
            #if DEBUG
            // -uiTestWord add: a passage chosen, so its verses are in sight.
            .onAppear {
                if DebugHarness.word == "add", chosen == nil, let first = sources.first { choose(first.passage, all: false) }
            }
            #endif
        }
    }

    /// The verses of the passage chosen, each to press.
    private func listed(_ passage: ScriptureReference.Passage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TodaySectionLabel(title: picking?.display ?? passage.display)
                Spacer(minLength: 8)
                if verses.count > 1 {
                    Button("모두 고르기") {
                        if let first = verses.first?.number, let last = verses.last?.number { picked = first...last }
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 30)
                }
            }
            if verses.isEmpty {
                Text("\(passage.display)을 찾을 수 없습니다.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(verses) { verse in
                    let isPicked = picked?.contains(verse.number) == true
                    Button { press(verse.number) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(verse.number)")
                                .font(.caption.monospacedDigit().weight(isPicked ? .bold : .regular))
                                .foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                .frame(width: 22, alignment: .trailing)
                            Text(verse.text)
                                .font(.callout)
                                .foregroundStyle(Color.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 8)
                        .background(isPicked ? Color.accentColor.opacity(0.16) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
            if !verses.isEmpty { ScriptureAttribution(translation: .krv) }
        }
    }

    /// What 「담기」 would add: the verses picked, of the chapter chosen.
    private var picking: ScriptureReference.Passage? {
        guard let chosen, let code = chosen.bookCode, let picked else { return nil }
        let range = picked.lowerBound == picked.upperBound ? "\(picked.lowerBound)" : "\(picked.lowerBound)-\(picked.upperBound)"
        return ScriptureReference.passage(code: code, chapter: chosen.chapter, verses: range)
    }

    private func choose(_ passage: ScriptureReference.Passage, all: Bool) {
        chosen = passage
        verses = (try? bible.krvPassage(passage)) ?? []
        // A reference typed with its verses is the pick itself.
        if all, let first = verses.first?.number, let last = verses.last?.number {
            picked = first...last
        } else {
            picked = nil
        }
    }

    /// One verse, then out to another for a run of them; a press inside a
    /// run begins again from there, and the one verse picked lets go.
    private func press(_ number: Int) {
        guard let now = picked else {
            picked = number...number
            return
        }
        if now.lowerBound == number && now.upperBound == number {
            picked = nil
        } else if now.contains(number) {
            picked = number...number
        } else {
            picked = min(now.lowerBound, number)...max(now.upperBound, number)
        }
    }

    private func add() {
        guard let passage = picking else { return }
        if store.add(passage) {
            Toast.shared.show("\(passage.display) — 암송에 담았습니다", symbol: "quote.opening")
        } else {
            Toast.shared.show("\(passage.display)은 이미 담겨 있습니다", symbol: "quote.opening", tint: .secondary)
        }
        dismiss()
    }
}

// MARK: - All of them

/// Every verse kept: the ones being learnt, then the ones learnt.
struct MemoryVersesView: View {
    let sources: [MemoryAddSheet.Source]

    @ObservedObject private var store = MemoryVerseStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var practicing: MemoryStep.Practice?
    @State private var adding = false

    var body: some View {
        let learning = store.verses.filter { !$0.isMemorized }
        let learnt = store.verses.filter(\.isMemorized)
            .sorted { ($0.memorizedAt ?? .distantPast) > ($1.memorizedAt ?? .distantPast) }
        List {
            if !learning.isEmpty {
                Section("외우는 중") {
                    ForEach(learning) { row($0) }
                        .onDelete { offsets in offsets.map { learning[$0].id }.forEach(store.remove) }
                }
            }
            if !learnt.isEmpty {
                Section("외운 구절") {
                    ForEach(learnt) { row($0) }
                        .onDelete { offsets in offsets.map { learnt[$0].id }.forEach(store.remove) }
                }
            }
            if store.verses.isEmpty {
                Text("아직 담은 구절이 없습니다.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("암송 구절")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("구절 추가")
            }
        }
        .sheet(item: $practicing) { MemoryPracticeView(verseId: $0.verse, recall: $0.recall) }
        .sheet(isPresented: $adding) { MemoryAddSheet(sources: sources) }
    }

    private func row(_ verse: MemoryVerse) -> some View {
        Button { practicing = .init(verse: verse.id, recall: verse.isMemorized) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verse.title)
                        .foregroundStyle(Color.primary)
                    if let learnt = verse.memorizedAt {
                        Text(learnt.formatted(.dateTime.month().day().locale(Locale(identifier: "ko_KR")))
                             + "에 외움" + (verse.recalls > 0 ? " · \(verse.recalls)번 떠올림" : ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: verse.isMemorized ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(verse.isMemorized ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
