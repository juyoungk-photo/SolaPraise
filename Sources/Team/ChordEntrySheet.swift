//
//  ChordEntrySheet.swift
//  SolaPraise
//
//  코드 추가 / 코드 고치기 on the stand: the chord typed, or turned to on
//  three wheels — root, quality, bass. Each follows the other (ChordParts).
//
//  WHY: an alert held only a text field, and a chord typed on a phone is a
//  keyboard switch for 「#」 and, on a Korean keyboard, 「ㅠ」 for 「B」.
//

import SwiftUI

struct ChordEntrySheet: View {
    let title: String
    /// The page as printed round the chord, its place outlined: the reading
    /// is checked against it by eye.
    var original: UIImage? = nil
    let message: String
    /// The chord being corrected, or empty when adding.
    let initial: String
    /// When adding: the key shown, so the wheels start on its chord.
    let startRoot: String?
    /// iPad's popover: narrow, and taller wheels — more of each list shows
    /// above and below the choice.
    var compact = false
    /// Correcting a chord read off the page: take it off instead — a word
    /// or a mark read as a chord. Nil when adding.
    var onDelete: (() -> Void)? = nil
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text = ""
    @State private var parts = ChordParts()
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if let original {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("원본").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Image(uiImage: original)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 150)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("인쇄된 악보의 이 자리")
                    }
                }
                TextField("예: G, D/F#, Em7, /B, (E7)", text: $text)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    // Latin letters: on a Korean keyboard 「B」 types 「ㅠ」.
                    .keyboardType(.asciiCapable)
                    .submitLabel(.done)
                    .focused($typing)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
                    .onSubmit(save)

                HStack(spacing: 0) {
                    // First on the root wheel: 「베이스만」, a bass note alone —
                    // 「/B」, the chord before it over a new bass. The quality
                    // wheel steps aside then; there is none.
                    wheel("근음", [""] + ChordParts.roots, $parts.root) {
                        $0.isEmpty ? "베이스만" : ChordParts.display($0)
                    }
                    wheel("종류", ChordParts.qualities, $parts.quality) { $0.isEmpty ? "—" : $0 }
                        .disabled(parts.isBassOnly)
                        .opacity(parts.isBassOnly ? 0.3 : 1)
                    wheel("베이스", [""] + ChordParts.roots, $parts.bass) {
                        $0.isEmpty ? "없음" : "/" + ChordParts.display($0)
                    }
                }
                .frame(height: compact ? 240 : 190)

                HStack {
                    // 「(E7)」: a chord to play or leave out, in brackets as
                    // the chart prints it — kept in any key.
                    Toggle("( ) 옵션 코드", isOn: $parts.isOptional)
                    .toggleStyle(.button)
                    .accessibilityHint("괄호로 감싼 코드는 쳐도 되고 빼도 되는 코드입니다")
                    Spacer()
                    if let onDelete {
                        Button(role: .destructive, action: onDelete) {
                            Label("이 코드 지우기", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        // Red wherever it is shown: a colour set round the
                        // sheet would otherwise take it.
                        .foregroundStyle(.red)
                        .tint(.red)
                    }
                }
                .font(.subheadline.weight(.semibold))

                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장", action: save)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            // Typed: the wheels follow once it is a chord they hold.
            .onChange(of: text) { _, typed in
                if let read = ChordParts(typed), read != parts { parts = read }
            }
            // Turned: the text is the wheels' chord. 「베이스만」 takes no
            // quality, and needs a bass: the root it came from, if none.
            .onChange(of: parts) { before, turned in
                var turned = turned
                if turned.isBassOnly {
                    turned.quality = ""
                    if turned.bass.isEmpty { turned.bass = before.root.isEmpty ? "C" : before.root }
                    if turned != parts { parts = turned; return }
                }
                if ChordParts(text) != turned { text = turned.text }
            }
        }
        // Taller with the printed piece above, so the wheels still show.
        .presentationDetents(original == nil ? [.medium, .large] : [.fraction(0.72), .large])
        .onAppear {
            if let read = ChordParts(initial) {
                parts = read
                text = initial
            } else if initial.isEmpty {
                // Adding: start on the key's chord, written, so 저장 at
                // once saves what the wheels show.
                parts = ChordParts(root: startRoot.flatMap { ChordParts($0)?.root } ?? "C")
                text = parts.text
            } else {
                text = initial
            }
        }
    }

    private func save() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return }
        onSave(typed)
    }

    /// One wheel, titled. Clipped, so the three wheels side by side do not
    /// take each other's touches.
    private func wheel(_ title: String, _ values: [String], _ selection: Binding<String>,
                       label: @escaping (String) -> String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Picker(title, selection: selection) {
                ForEach(values, id: \.self) { value in
                    Text(label(value)).font(.title3.weight(.semibold)).tag(value)
                }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
            .clipped()
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
    }
}
