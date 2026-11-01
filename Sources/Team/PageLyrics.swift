//
//  PageLyrics.swift
//  SolaPraise
//
//  가사 고치기 on the 악보: a page's lyrics read once and kept by the page,
//  and the line they are corrected in.
//
//  WHY BY THE PAGE: the 코드표 kept its reading against the chords it was
//  read with, so moving one chord threw the lyrics away and read them
//  again. The words do not depend on the chords. Kept under the page's
//  own key — its pixels, as DarkPages keeps a page's staves — a page is
//  read once, whichever chart, 콘티 file or version shows it, however its
//  chords are moved, and opens read after the app is relaunched.
//
//  Read only when 가사 고치기 asks: never on opening a chart, never in 연주
//  모드 — the page in front of the players comes first.
//

import SwiftUI

/// Each page's lyrics as read (ScoreLyrics), on this device only — the
/// words of the team's chart are never shared or uploaded; the
/// corrections made over them are (LyricFixes).
enum PageLyricStore {
    private static var memory: [String: [ScoreLyrics.Line]] = [:]
    private static let lock = NSLock()

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("PageLyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// The page's lyric lines: as kept, or read now — a third of a second
    /// a page on a Mac — and kept. Off the main thread. `chords`, the
    /// page's chord boxes as they are when first read: they only mark
    /// where the next staff's chord row starts, so a chord moved later
    /// does not call for a new reading.
    static func lines(for image: CGImage, chords: [CGRect]) -> [ScoreLyrics.Line] {
        guard let (key, staves) = DarkPageRenderer.shared.keyAndStaves(image) else { return [] }
        if let kept = load(key) { return kept }
        let lines = ScoreLyrics.read(image, staves: staves, chords: chords)
        save(lines, for: key)
        return lines
    }

    private static func load(_ key: String) -> [ScoreLyrics.Line]? {
        lock.lock(); defer { lock.unlock() }
        if let known = memory[key] { return known }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(key + ".json")),
              let page = try? JSONDecoder().decode(ScoreLyrics.Page.self, from: data),
              page.version == ScoreLyrics.version else { return nil }
        memory[key] = page.lines
        return page.lines
    }

    private static func save(_ lines: [ScoreLyrics.Line], for key: String) {
        lock.lock(); memory[key] = lines; lock.unlock()
        if let data = try? JSONEncoder().encode(ScoreLyrics.Page(lines: lines)) {
            try? data.write(to: folder.appendingPathComponent(key + ".json"), options: .atomic)
        }
    }
}

/// One syllable of a page's reading: its line and its place in it.
struct LyricSpot: Hashable {
    let line: Int
    let word: Int
}

/// 가사 고치기 for one line of the page: the line as printed round the
/// syllable tapped, and the line as read, a box per syllable — the one
/// tapped ready to type in.
///
/// Syllable by syllable, as on the 코드표 (LyricEditSheet): a line typed
/// again whole would have to be cut back into syllables, and each is kept
/// by where it is printed. A box can be cleared — a mark read as a
/// syllable — or hold two, one the reader missed.
struct PageLyricEditor: View {
    /// As the reader gave them.
    let read: [String]
    /// As shown now, corrections over the reading.
    let shown: [String]
    let focus: Int
    /// The page as printed round a syllable of the line.
    let original: (Int) -> UIImage?
    let onSave: ([String]) -> Void
    let onCancel: () -> Void

    @State private var edited: [String] = []
    @State private var picture: UIImage?
    @FocusState private var focused: Int?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let picture {
                        Image(uiImage: picture)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 110)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel("인쇄된 가사")
                    }
                    ChipFlow(spacing: 4, lineSpacing: 8) {
                        ForEach(edited.indices, id: \.self) { index in field(index) }
                    }
                    Text("틀린 칸만 고치세요. 칸마다 한 음절입니다. 잘못 읽은 칸은 비우고, 빠진 음절은 옆 칸에 함께 적으세요. 저장하면 근처 팀원의 악보에도 갑니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("가사 고치기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { onSave(edited) }
                        .disabled(edited == shown)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if edited.isEmpty { edited = shown }
            picture = original(focus)
            focused = focus
        }
        // The print round the syllable being typed, as the cursor moves.
        .onChange(of: focused) { _, now in
            if let now { picture = original(now) }
        }
    }

    private func field(_ index: Int) -> some View {
        let changed = read.indices.contains(index) && edited[index] != read[index]
        return VStack(spacing: 2) {
            TextField("·", text: Binding(get: { edited[index] }, set: { edited[index] = $0 }))
                .font(.title3)
                .multilineTextAlignment(.center)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused, equals: index)
                .fixedSize()
                .frame(minWidth: 34, minHeight: 36)
                .padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(focused == index ? Color.accentColor.opacity(0.25) : Color(.secondarySystemBackground)))
            // What the reader saw there, under a syllable corrected.
            Text(changed ? read[index] : " ")
                .font(.caption2)
                .strikethrough(changed)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(index + 1)번째 음절" + (changed ? ", 읽은 글자 \(read[index])" : ""))
    }
}
