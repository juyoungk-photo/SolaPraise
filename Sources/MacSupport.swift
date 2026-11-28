//
//  MacSupport.swift
//  SolaPraise
//
//  What the app needs to run on a Mac, "Designed for iPad". A Mac has the
//  iPad's features; these two are how it gets them, and they apply only there.
//
//  SEARCH: clicking a `.searchable` field crashes on macOS 26 with the app
//  built against the iOS 27 SDK. UIKit's search presentation asks UIScreen for
//  its bounds and an assertion ends the app; nothing of ours is on the stack,
//  and an iPad running iOS 26 with the same build is fine. The Mac gets a plain
//  field that does the same work.
//
//  SIZE: an iPad app is drawn on a Mac at 77%, and nothing public changes that,
//  so text and cards read small, more so on a display running a scaled
//  resolution. The window is scaled back up here rather than the fonts and
//  cards one by one, so sheets and everything else presented in it come too.
//  The densest screens are a little larger again (Font.dense).
//

import SwiftUI
import UIKit

enum MacSupport {
    /// -uiTestMac makes a simulator lay itself out as the Mac — the scaled
    /// window and its points that are no whole number, the larger text, the
    /// field — without a Mac build and its question about the developer.
    /// Not all of the Mac: the hang of 2026-11-27 (WorshipFeedView's
    /// searchScroll) did not happen here, where text is set a little wider.
    static var isMac: Bool {
        #if DEBUG
        if DebugHarness.args.contains("-uiTestMac") { return true }
        #endif
        return ProcessInfo.processInfo.isiOSAppOnMac
    }

    /// The plain search field in place of `.searchable` (see the note above).
    /// -uiTestMacSearch puts it on a simulator: a Mac build asks about the
    /// developer each time, and a simulator shows the same faults.
    static var usesOwnSearchField: Bool {
        #if DEBUG
        if DebugHarness.args.contains("-uiTestMacSearch") { return true }
        #endif
        return isMac
    }

    static let scaleKey = "mac.windowScale"
    /// 1.3 undoes the 77%: a point on screen as large as a point elsewhere on the Mac.
    static let defaultScale = 1.3
    static let scales = [1.0, 1.15, 1.3, 1.5]
}

// MARK: - Text

extension Font {
    /// A text style for a dense screen, a little larger on a Mac: 찬양's cards
    /// and the 재생목록 rows are set in footnotes and captions, which still
    /// read small there once the window is scaled. Sizes rather than
    /// `.dynamicTypeSize`, which a Mac ignores: the rows did not change at all.
    static func dense(_ style: Font.TextStyle) -> Font {
        guard MacSupport.isMac else { return .system(style) }
        switch style {
        case .caption2: return .system(size: 14)
        case .caption: return .system(size: 15)
        case .footnote: return .system(size: 16)
        case .subheadline: return .system(size: 18)
        default: return .system(size: 20)
        }
    }
}

// MARK: - Search

/// A suggestion under a search field: `.searchCompletion` on a device, a row
/// of the Mac's field there.
struct SearchSuggestion: Identifiable {
    let text: String
    let symbol: String
    var detail: String?
    var id: String { text }
}

extension View {
    /// `.searchable`, or on a Mac a field of our own (see the note above).
    /// One call, so no screen can be left with the one that crashes.
    @ViewBuilder
    func appSearchable(text: Binding<String>,
                       prompt: String,
                       drawer: Bool = false,
                       suggestions: [SearchSuggestion] = [],
                       onSubmit: @escaping () -> Void = {}) -> some View {
        if MacSupport.usesOwnSearchField {
            modifier(MacSearchField(text: text, prompt: prompt, suggestions: suggestions, onSubmit: onSubmit))
        } else {
            Group {
                if drawer {
                    searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
                } else {
                    searchable(text: text, prompt: Text(prompt))
                }
            }
            .searchSuggestions {
                ForEach(suggestions) { suggestion in
                    SearchSuggestionRow(suggestion: suggestion)
                        .searchCompletion(suggestion.text)
                }
            }
            .onSubmit(of: .search, onSubmit)
        }
    }
}

private struct SearchSuggestionRow: View {
    let suggestion: SearchSuggestion

    var body: some View {
        HStack(spacing: 8) {
            Label(suggestion.text, systemImage: suggestion.symbol)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let detail = suggestion.detail {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct MacSearchField: ViewModifier {
    @Binding var text: String
    let prompt: String
    let suggestions: [SearchSuggestion]
    let onSubmit: () -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { submit() }
                if !text.isEmpty {
                    Button {
                        text = ""
                        focused = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("검색어 지우기")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            // Over what is below, as a search's suggestions lie on a device:
            // hung from a line of no height at the field's bottom, so what is
            // being typed stays in sight above it. Alignment guides on the
            // list itself were ignored here, and it covered the field.
            .overlay(alignment: .bottomLeading) {
                Color.clear
                    .frame(height: 0)
                    .overlay(alignment: .topLeading) {
                        if focused, !suggestions.isEmpty {
                            suggestionList.fixedSize(horizontal: false, vertical: true)
                        }
                    }
            }
            .zIndex(1)
        }
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions.prefix(8)) { suggestion in
                Button {
                    text = suggestion.text
                    submit()
                } label: {
                    SearchSuggestionRow(suggestion: suggestion)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        .shadow(radius: 8)
        .padding(.horizontal, 12)
    }

    private func submit() {
        focused = false
        onSubmit()
    }
}

// MARK: - Window size

/// Keeps the window scaled, whatever size it is dragged to: the window's own
/// bounds are the scene's divided by the scale, so the app lays itself out for
/// fewer, larger points.
struct MacWindowScale: UIViewRepresentable {
    @AppStorage(MacSupport.scaleKey) private var scale = MacSupport.defaultScale

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.scale = scale
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) {
        view.scale = scale
        view.apply()
    }

    final class Anchor: UIView {
        var scale = MacSupport.defaultScale
        private var observation: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Not during the window's own setup: on a Mac it is not on
            // screen yet, and changing it now left the app with no window.
            DispatchQueue.main.async { [weak self] in self?.apply() }
            // The window's frame is the system's to set as it is dragged.
            observation = window?.windowScene?.observe(\.effectiveGeometry) { [weak self] _, _ in
                DispatchQueue.main.async { self?.apply() }
            }
        }

        func apply() {
            guard let window, let scene = window.windowScene else { return }
            let size = scene.coordinateSpace.bounds.size
            // Before the scene has its size there is nothing to divide.
            guard size.width > 0, size.height > 0 else { return }
            let bounds = CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale)
            guard window.transform.a != scale || window.bounds != bounds else { return }
            window.transform = CGAffineTransform(scaleX: scale, y: scale)
            window.bounds = bounds
            window.center = CGPoint(x: size.width / 2, y: size.height / 2)
        }
    }
}
