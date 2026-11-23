//
//  IncomingConti.swift
//  SolaPraise
//
//  A PDF sent to the app from outside — 카톡, 메일, 파일 — on its way to
//  「받은 콘티로 순서 만들기」 (user, 2026-11-22: the 콘티 comes as a file
//  in a chat; saving it to 파일 first and picking it again was a detour).
//
//  The app is listed among a PDF's 「열기」/공유 targets (Info.plist
//  CFBundleDocumentTypes, rank Alternate: it never asks to be the default
//  reader). What arrives is read at once — the URL may be a copy in the
//  Inbox or the sender's own file, open only for the moment — and held
//  here until the 예배 tab takes it: ContentView switches to it, and
//  ServicePrepView asks which service it is for.
//
//  Same on iPhone and iPad.
//

import Foundation

@MainActor
final class IncomingConti: ObservableObject {
    static let shared = IncomingConti()

    struct File: Identifiable, Equatable {
        let id = UUID()
        let data: Data
        let name: String
    }

    /// A file not yet taken by the 예배 tab.
    @Published var pending: File?

    /// True when the URL was a PDF and was taken; false leaves it to
    /// whoever else opens URLs (Google sign-in).
    func take(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return true }
        pending = File(data: data, name: url.lastPathComponent)
        // A copy iOS put in the app's Inbox goes once read: left there, the
        // next file of the same name came as 「conti-1.pdf」, and the copies
        // piled up in 파일 under the app.
        if url.deletingLastPathComponent().lastPathComponent == "Inbox" {
            try? FileManager.default.removeItem(at: url)
        }
        return true
    }
}
