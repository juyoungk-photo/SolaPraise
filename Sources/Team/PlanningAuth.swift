//
//  PlanningAuth.swift
//  SolaPraise
//
//  A second Google account, for the team sheet alone.
//
//  WHY A SECOND ONE: the planning sheet belongs to the church account, while
//  YouTube is signed in personally because that is where the playlists and
//  the Premium subscription live. One sign-in cannot be both, and the choice
//  has real consequences either way — sign in as the church and lose your own
//  playlists; sign in personally and every signup is recorded under the wrong
//  identity.
//
//  WHY NOT GoogleSignIn: its SDK holds exactly one `currentUser`. Signing a
//  second account in through it would sign the first one out. So this talks
//  to Google's OAuth endpoints directly, with PKCE as Google requires for an
//  installed app — no client secret, which is why that is safe to ship.
//
//  The refresh token is the long-lived credential here and lives in the
//  keychain, never in UserDefaults.
//

import AuthenticationServices
import CryptoKit
import Foundation

@MainActor
class PlanningAuth: NSObject, ObservableObject {

    @Published private(set) var email: String?
    @Published private(set) var isSignedIn = false
    @Published var lastError: String?

    /// This grant carries NO YouTube scope, and that is why Drive lives
    /// here.
    ///
    /// Google refuses youtube and drive.file in the same authorization
    /// request — "This request contains scopes that cannot be requested
    /// together" — and it fails the whole sign-in, not just the feature.
    /// Two grants, two tokens, no conflict. It costs a second sign-in for
    /// anyone who wants to attach 악보, which is the same sign-in a team
    /// using a church account for the sheet already does.
    static let scopes = [
        "https://www.googleapis.com/auth/spreadsheets",
        "https://www.googleapis.com/auth/drive.file",
        "openid", "email"
    ]

    private var accessToken: String?
    private var expiry: Date?
    private var session: ASWebAuthenticationSession?

    /// What this grant asks for, and where it keeps its account — so the
    /// same flow serves a second, separate grant (ChannelManagerAuth).
    private let grantScopes: [String]
    private let emailKey: String
    private let keychainAccount: String

    private var clientId: String {
        Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String ?? ""
    }
    private var redirectURI: String {
        let reversed = clientId
            .split(separator: ".")
            .reversed()
            .joined(separator: ".")
        return "\(reversed):/oauth"
    }

    override convenience init() {
        self.init(scopes: PlanningAuth.scopes, storage: "planning")
    }

    init(scopes: [String], storage: String) {
        grantScopes = scopes
        emailKey = "\(storage).email"
        keychainAccount = "\(storage).refreshToken"
        super.init()
        email = UserDefaults.standard.string(forKey: emailKey)
        isSignedIn = email != nil && Keychain.read(keychainAccount) != nil
    }

    // MARK: - Sign in

    /// `hint`: the address to offer first on Google's screen — the church
    /// account, when its YouTube is asked for (ChurchYouTubeAuth).
    func signIn(hint: String? = nil) async {
        guard !clientId.isEmpty else {
            lastError = "GIDClientID가 Info.plist에 없습니다."
            return
        }
        let verifier = Self.randomVerifier()
        guard let challenge = Self.challenge(for: verifier) else { return }

        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            .init(name: "client_id", value: clientId),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: grantScopes.joined(separator: " ")),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            // Forces the chooser, which is the entire point: the account
            // already signed in for YouTube must not be picked silently.
            .init(name: "prompt", value: "consent select_account"),
            .init(name: "access_type", value: "offline")
        ]
        if let hint, !hint.isEmpty { comps.queryItems?.append(.init(name: "login_hint", value: hint)) }
        guard let url = comps.url else { return }

        let callbackScheme = String(redirectURI.split(separator: ":").first ?? "")
        let code: String? = await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url, callbackURLScheme: callbackScheme
            ) { callback, error in
                if let error {
                    let cancelled = (error as? ASWebAuthenticationSessionError)?.code
                        == .canceledLogin
                    if !cancelled { self.lastError = error.localizedDescription }
                    continuation.resume(returning: nil)
                    return
                }
                let value = callback
                    .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                    .queryItems?.first { $0.name == "code" }?.value
                continuation.resume(returning: value)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            session.start()
        }

        guard let code else { return }
        await exchange(code: code, verifier: verifier)
    }

    /// Google's own picker, in the same sign-in sheet, to choose a folder of
    /// the church's shared drive once — the folder the team's charts go
    /// into (MusicSheetFolder). The grant stays drive.file: choosing a
    /// folder there is what lets the app put files in it, where a folder
    /// it did not make is otherwise closed to it. Returns the folder's id.
    func pickFolder() async -> String? {
        guard !clientId.isEmpty, let challenge = Self.challenge(for: Self.randomVerifier()) else { return nil }
        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            .init(name: "client_id", value: clientId),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "response_type", value: "code"),
            // The picker takes this scope alone.
            .init(name: "scope", value: "https://www.googleapis.com/auth/drive.file"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "prompt", value: "consent"),
            .init(name: "trigger_onepick", value: "true"),
            .init(name: "allow_folder_selection", value: "true"),
            .init(name: "mimetypes", value: "application/vnd.google-apps.folder"),
            .init(name: "login_hint", value: email)
        ]
        guard let url = comps.url else { return nil }
        let callbackScheme = String(redirectURI.split(separator: ":").first ?? "")
        return await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, error in
                if let error {
                    let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                    if !cancelled { self.lastError = error.localizedDescription }
                    continuation.resume(returning: nil)
                    return
                }
                let items = callback.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
                if let problem = items.first(where: { $0.name == "error" })?.value {
                    self.lastError = "폴더를 고르지 못했습니다 (\(problem))"
                }
                let picked = items.first { $0.name == "picked_file_ids" }?.value?
                    .split(separator: ",").first.map(String.init)
                continuation.resume(returning: picked)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            session.start()
        }
    }

    func signOut() {
        Keychain.delete(keychainAccount)
        UserDefaults.standard.removeObject(forKey: emailKey)
        accessToken = nil
        expiry = nil
        email = nil
        isSignedIn = false
    }

    // MARK: - Tokens

    /// A valid access token, refreshing when needed.
    func token() async throws -> String {
        if let accessToken, let expiry, expiry > Date().addingTimeInterval(60) {
            return accessToken
        }
        guard let refresh = Keychain.read(keychainAccount) else {
            throw SheetsClient.SheetsError.notSignedIn
        }
        try await refreshToken(refresh)
        guard let accessToken else { throw SheetsClient.SheetsError.notSignedIn }
        return accessToken
    }

    private func exchange(code: String, verifier: String) async {
        var body = URLComponents()
        body.queryItems = [
            .init(name: "client_id", value: clientId),
            .init(name: "code", value: code),
            .init(name: "code_verifier", value: verifier),
            .init(name: "grant_type", value: "authorization_code"),
            .init(name: "redirect_uri", value: redirectURI)
        ]
        guard let response: TokenResponse = await post(body) else { return }

        accessToken = response.access_token
        expiry = Date().addingTimeInterval(TimeInterval(response.expires_in ?? 3000))
        if let refresh = response.refresh_token {
            Keychain.write(keychainAccount, value: refresh)
        }
        if let address = response.id_token.flatMap(Self.email(fromIDToken:)) {
            email = address
            UserDefaults.standard.set(address, forKey: emailKey)
        }
        isSignedIn = Keychain.read(keychainAccount) != nil
        lastError = nil
    }

    private func refreshToken(_ refresh: String) async throws {
        var body = URLComponents()
        body.queryItems = [
            .init(name: "client_id", value: clientId),
            .init(name: "refresh_token", value: refresh),
            .init(name: "grant_type", value: "refresh_token")
        ]
        guard let response: TokenResponse = await post(body) else {
            // Signed out only when Google says the grant is gone — revoked,
            // or a Testing-mode token past its week. A timeout or a 503
            // used to land here too and delete the refresh token, so a
            // moment offline meant signing in to the church account again.
            if lastFailure == .revoked {
                signOut()
                throw SheetsClient.SheetsError.notSignedIn
            }
            throw SheetsClient.SheetsError.transport(URLError(.cannotConnectToHost))
        }
        accessToken = response.access_token
        expiry = Date().addingTimeInterval(TimeInterval(response.expires_in ?? 3000))
    }

    private struct TokenResponse: Decodable {
        let access_token: String?
        let refresh_token: String?
        let id_token: String?
        let expires_in: Int?
    }

    /// How the last failed token call failed, so a refresh can tell a
    /// revoked grant from a bad connection.
    private var lastFailure: OAuthRefresh.Outcome?

    private func post(_ body: URLComponents) async -> TokenResponse? {
        lastFailure = nil
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode
                lastFailure = OAuthRefresh.classify(status: status, body: data)
                lastError = String(data: data, encoding: .utf8)?.prefix(160).description
                return nil
            }
            return try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            lastFailure = .transient
            lastError = error.localizedDescription
            return nil
        }
    }

    // MARK: - PKCE

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncoded
    }

    private static func challenge(for verifier: String) -> String? {
        guard let data = verifier.data(using: .ascii) else { return nil }
        return Data(SHA256.hash(data: data)).base64URLEncoded
    }

    /// The payload of a Google id_token, which arrived over TLS straight from
    /// the token endpoint — so it is read, not verified.
    private static func email(fromIDToken token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count > 1 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["email"] as? String
    }
}

extension PlanningAuth: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(
        for session: ASWebAuthenticationSession
    ) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first ?? ASPresentationAnchor()
        }
    }
}

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// The account that MANAGES the church's 교제 channel, for reading what it
/// alone can see — its unlisted playlists and uploads — so the members'
/// list can be kept (SharedListPublisher).
///
/// A grant of its own, read-only: the manager is usually the church
/// account, while the app's YouTube sign-in is personal (playlists,
/// Premium), and the church grant carries no YouTube scope — Google will
/// not put youtube beside drive.file in one request. Connecting this
/// changes neither. When the manager is a brand channel, Google asks which
/// channel during sign-in: choose the church's.
@MainActor
final class ChannelManagerAuth: PlanningAuth {
    static let youtubeScopes = [
        "https://www.googleapis.com/auth/youtube.readonly",
        "openid", "email"
    ]

    convenience init() {
        self.init(scopes: ChannelManagerAuth.youtubeScopes, storage: "channelManager")
    }
}

/// The church account's YouTube, for the team's own playlists — the 보관
/// list (ServiceArchive) and the 콘티 재생목록 (TeamPlaylist) — so they
/// live on the church's channel rather than on whichever leader made them.
///
/// A grant of its own, for the reason ChannelManagerAuth gives: Google
/// will not put youtube beside drive.file in one request, so the church
/// account answers Google twice, once for the sheet and Drive and once
/// for this. Only whoever keeps the playlists needs it — a member who
/// listens opens them by link with no sign-in at all. Until it is
/// connected the team's playlists are written with the YouTube sign-in,
/// as before (TeamYouTube).
@MainActor
final class ChurchYouTubeAuth: PlanningAuth {
    /// Not offered for now (user, 2026-11-02): a YouTube collaborator can
    /// write a playlist through the API — tested on the team's 콘티
    /// 재생목록 — so the team's playlists are written with the main
    /// sign-in of whoever is a collaborator, and a third sign-in only
    /// confused. Kept, and ignored while this is false, even where an
    /// earlier build connected it.
    static let offered = false

    static let youtubeScopes = [
        "https://www.googleapis.com/auth/youtube",
        "openid", "email"
    ]

    convenience init() {
        self.init(scopes: ChurchYouTubeAuth.youtubeScopes, storage: "churchYouTube")
    }
}

/// Which account writes the team's playlists: the church account's
/// YouTube when it is connected, else the YouTube sign-in.
@MainActor
enum TeamYouTube {
    /// The church grant is in use: offered, and connected.
    static func usesChurch(_ church: ChurchYouTubeAuth) -> Bool {
        ChurchYouTubeAuth.offered && church.isSignedIn
    }

    static func canWrite(auth: GoogleAuthManager, church: ChurchYouTubeAuth) -> Bool {
        usesChurch(church) || auth.isSignedIn
    }

    static func client(auth: GoogleAuthManager, quota: QuotaLedger, church: ChurchYouTubeAuth) -> YouTubeAPIClient {
        usesChurch(church)
            ? YouTubeAPIClient(auth: auth, quota: quota, token: { try await church.token() })
            : AppServices.client(auth: auth, quota: quota)
    }

    /// The address the team's playlists are written as, for saying so.
    static func email(auth: GoogleAuthManager, church: ChurchYouTubeAuth) -> String? {
        usesChurch(church) ? church.email : auth.email
    }
}
