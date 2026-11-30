//
//  MeditationViews.swift
//  SolaPraise
//
//  묵상: writing a note on a Sunday's word or a day's reading, a note as
//  one line of a week, and every week's notes read back.
//
//  The sheet a note is written in shows, under the page, what the week
//  has already written — Sunday's line is in sight while Wednesday's is
//  being put down. That is the point of keeping them (MeditationNotes).
//

import SwiftUI

/// What a note is written on: the Sunday's sermon, or a day's reading.
struct NoteTarget: Identifiable, Equatable {
    let kind: MeditationNote.Kind
    let day: Date
    /// 「이사야 42:1-25」
    var passage: String? = nil
    /// 「내가 붙드는 나의 종」
    var heading: String? = nil

    var id: String { MeditationNotes.key(kind, day: MeditationNotes.dayKey(day)) }

    /// A note already written, to write again.
    init?(_ note: MeditationNote) {
        guard let day = MeditationNotes.day(ofKey: note.day) else { return nil }
        self.init(kind: note.kind, day: day, passage: note.passage, heading: note.heading)
    }

    init(kind: MeditationNote.Kind, day: Date, passage: String? = nil, heading: String? = nil) {
        self.kind = kind
        self.day = day
        self.passage = passage
        self.heading = heading
    }

    /// 「11월 22일 주일 말씀」, 「11월 30일 월 · 매일 묵상」
    var caption: String {
        let date = day.formatted(.dateTime.month().day().locale(Locale(identifier: "ko_KR")))
        switch kind {
        case .sunday: return "\(date) 주일 말씀"
        case .daily: return "\(date) \(WordWeek.weekdayName(day)) · 매일 묵상"
        }
    }
}

// MARK: - A note in its week

/// One note as a line of its week: whose day, what it was on, what was
/// written.
struct MeditationLine: View {
    let note: MeditationNote
    var lineLimit: Int? = 4

    /// 「설교」 for the Sunday's sermon; the day's name for a reading.
    private var label: String {
        guard note.kind == .daily, let day = MeditationNotes.day(ofKey: note.day) else { return "설교" }
        return WordWeek.weekdayName(day)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(note.kind == .sunday ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                let on = [note.passage, note.heading].compactMap { $0 }.joined(separator: " · ")
                if !on.isEmpty {
                    Text(on)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(note.text)
                    .font(.callout)
                    .foregroundStyle(Color.primary)
                    .lineLimit(lineLimit)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Writing

struct MeditationSheet: View {
    let target: NoteTarget

    @ObservedObject private var store = MeditationStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var writing: Bool

    /// What the week has written besides this one, in its order.
    private var others: [MeditationNote] {
        MeditationNotes.week(from: WordWeek.sunday(of: target.day), in: store.notes)
            .filter { $0.id != target.id }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(target.caption)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                        if let heading = target.heading {
                            Text(heading)
                                .font(.title3.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let passage = target.passage {
                            Text(passage)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    TextEditor(text: $text)
                        .focused($writing)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 150)
                        .padding(8)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text(target.kind == .sunday
                                     ? "이 말씀에서 붙든 것, 한 주 동안 품고 갈 한 가지"
                                     : "오늘 본문에서 보인 것, 주일 말씀과 이어지는 것")
                                    .font(.body)
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 16)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel("묵상 적기")

                    if !others.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            TodaySectionLabel(title: "이번 주에 적은 것")
                            ForEach(others) { note in
                                MeditationLine(note: note, lineLimit: nil)
                            }
                        }
                    }

                    Text("이 기기에만 보관됩니다.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(16)
            }
            .navigationTitle("묵상")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        store.keep(text, kind: target.kind, on: target.day,
                                   passage: target.passage, heading: target.heading)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                text = store.note(target.kind, on: target.day)?.text ?? ""
                // An empty page is opened to be written on.
                if text.isEmpty { writing = true }
            }
        }
    }
}

// MARK: - Read back

/// 묵상 노트: every week's notes, the latest week first.
struct MeditationJournalView: View {
    @ObservedObject private var store = MeditationStore.shared
    @State private var editing: NoteTarget?

    var body: some View {
        let weeks = MeditationNotes.weeks(of: store.notes)
        ScrollView {
            // A plain stack: a week is a handful of lines.
            VStack(alignment: .leading, spacing: 18) {
                if weeks.isEmpty {
                    Text("주일 말씀과 매일 본문에 적은 묵상이 주마다 여기 모입니다.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(weeks, id: \.sunday) { week in
                    VStack(alignment: .leading, spacing: 8) {
                        TodaySectionLabel(title: week.sunday.formatted(
                            .dateTime.year().month().day().locale(Locale(identifier: "ko_KR"))) + " 주간")
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(week.notes) { note in
                                Button { editing = NoteTarget(note) } label: {
                                    MeditationLine(note: note, lineLimit: nil)
                                }
                                .buttonStyle(.plain)
                                if note.id != week.notes.last?.id { Divider() }
                            }
                        }
                        .todayStep()
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("묵상 노트")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { MeditationSheet(target: $0) }
    }
}
