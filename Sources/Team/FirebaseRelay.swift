//
//  FirebaseRelay.swift
//  SolaPraise
//
//  A chord fixed on one stand, on the team's stands that are not in the
//  room — a member preparing at home — within about a second: the room's
//  own messages (RehearsalLink.Message), carried through a Firebase
//  Realtime Database as a second transport. Same messages, same handlers,
//  same rule for which chart wins (RoomRule); only the way differs.
//
//  WHY REST, NOT THE FIREBASE SDK: the Realtime Database speaks plain
//  HTTPS — a message is one POST, and listening is one GET held open as
//  Server-Sent Events, which URLSession reads as it comes. The SDK would
//  add megabytes and a dependency tree to the build for that; Firestore's
//  SDK drags in gRPC, and Firestore over REST has no simple way to listen.
//  The cost: reconnecting, signing in and refreshing are written here
//  rather than given (FirebaseWire holds the parts that can be checked).
//
//  WHAT IS KEPT THERE: each chart's messages as a log under
//  teams/<team digest>/charts/<chart>/log — never the sheet's id. Only
//  heard while a chart is open, from the last message on; nothing old is
//  replayed, and nothing is read back later. A 콘티 still reaches members
//  through its manifest (ContiManifest), not through this.
//
//  WHO: an anonymous Firebase sign-in per device, kept in the Keychain.
//  The database's rules (docs/firebase-rules.md) allow any signed-in app
//  to read and write only under /teams, a message at a time, size-capped.
//
//  OFF unless the build has FIREBASE_DB_URL and FIREBASE_API_KEY
//  (Secrets.xcconfig): without them nothing here runs and the stand is as
//  it was — the room only.
//

import Foundation

@MainActor
final class FirebaseRelay: ObservableObject, RemoteTransport {

    static let shared = FirebaseRelay()

    /// A stream is up: fixes reach stands beyond the room.
    @Published private(set) var live = false

    struct Config {
        let host: String
        let apiKey: String
    }

    /// From the build; nil turns the whole relay off.
    static var config: Config? {
        guard let host = (Bundle.main.object(forInfoDictionaryKey: "FirebaseDBHost") as? String)
                .flatMap(FirebaseWire.host),
              let key = (Bundle.main.object(forInfoDictionaryKey: "FirebaseAPIKey") as? String)?
                .trimmingCharacters(in: .whitespaces),
              !key.isEmpty, !key.hasPrefix("$(") else { return nil }
        return Config(host: host, apiKey: key)
    }

    static var isConfigured: Bool { config != nil }

    private var team = ""
    private var deliver: ((RehearsalLink.Message) -> Void)?
    /// One stream per chart followed, by its log path.
    private var streams: [String: Task<Void, Never>] = [:]
    private var liveStreams: Set<String> = []

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // Firebase sends a keep-alive every 30 s; silence past this is a
        // dead stream, reconnected.
        configuration.timeoutIntervalForRequest = 75
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration)
    }()

    // MARK: RemoteTransport

    func start(team: String, deliver: @escaping (RehearsalLink.Message) -> Void) {
        guard Self.config != nil else { return }
        self.team = team
        self.deliver = deliver
    }

    func follow(_ charts: [(fileId: String, key: String)]) {
        guard let config = Self.config, deliver != nil else { return }
        let paths = Set(charts.filter { !$0.fileId.isEmpty }
            .map { FirebaseWire.logPath(team: team, fileId: $0.fileId, key: $0.key) })
        for path in paths where streams[path] == nil {
            streams[path] = Task { [weak self] in await self?.listen(path, config: config) }
        }
    }

    func post(_ message: RehearsalLink.Message) {
        guard let config = Self.config, deliver != nil, !team.isEmpty,
              let body = FirebaseWire.body(message) else { return }
        let path = FirebaseWire.logPath(team: team, fileId: message.fileId, key: message.key)
        Task { [weak self] in await self?.write(body, to: path, config: config) }
    }

    func stop() {
        for task in streams.values { task.cancel() }
        streams = [:]
        liveStreams = []
        live = false
        deliver = nil
    }

    // MARK: Writing

    private func write(_ body: Data, to path: String, config: Config, again: Bool = true) async {
        do {
            let token = try await idToken(config)
            guard let url = FirebaseWire.url(host: config.host, path: path, auth: token) else { return }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            let (_, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, again {
                signedIn = nil
                await write(body, to: path, config: config, again: false)
            }
            #if DEBUG
            NSLog("[Remote] sent \(body.count)B → \(status)")
            #endif
        } catch {
            #if DEBUG
            NSLog("[Remote] send failed: \(error.localizedDescription)")
            #endif
        }
    }

    // MARK: Listening

    private func listen(_ path: String, config: Config) async {
        var state = FirebaseWire.StreamState()
        var wait: Double = 1
        while !Task.isCancelled {
            do {
                let token = try await idToken(config)
                guard let url = FirebaseWire.url(host: config.host, path: path, auth: token,
                                                 after: state.lastKey, listening: true) else { return }
                var request = URLRequest(url: url)
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                let (bytes, response) = try await session.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 401 { signedIn = nil; throw RelayError.status(status) }
                guard status == 200 else { throw RelayError.status(status) }
                // Each connection starts with what is there already.
                state.primed = false
                var parser = FirebaseWire.EventParser()
                var line = Data()
                stream: for try await byte in bytes {
                    line.append(byte)
                    guard byte == 10 else { continue }
                    let events = parser.feed(line)
                    line.removeAll(keepingCapacity: true)
                    for event in events {
                        if liveStreams.insert(path).inserted { live = true }
                        wait = 1
                        switch FirebaseWire.read(event, state: &state) {
                        case .messages(let bodies):
                            for body in bodies {
                                if let message = FirebaseWire.decode(RehearsalLink.Message.self, from: body) {
                                    deliver?(message)
                                }
                            }
                        case .reauth:
                            signedIn = nil
                            break stream
                        case .cancel:
                            wait = 30
                            break stream
                        case .nothing:
                            break
                        }
                    }
                }
            } catch {
                #if DEBUG
                if !Task.isCancelled { NSLog("[Remote] stream ended: \(error.localizedDescription)") }
                #endif
            }
            if liveStreams.remove(path) != nil { live = !liveStreams.isEmpty }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .seconds(wait))
            wait = min(wait * 2, 60)
        }
    }

    private enum RelayError: Error { case status(Int), signIn }

    // MARK: Signing in

    private struct SignedIn {
        let token: String
        let until: Date
    }

    private var signedIn: SignedIn?
    private var signingIn: Task<SignedIn, Error>?
    private static let refreshAccount = "firebase-refresh"

    /// A Firebase ID token, good for at least five more minutes: the one
    /// held, else refreshed from the Keychain's refresh token, else a new
    /// anonymous sign-in. One sign-in at a time for every caller.
    private func idToken(_ config: Config) async throws -> String {
        if let signedIn, signedIn.until.timeIntervalSinceNow > 300 { return signedIn.token }
        if let signingIn { return try await signingIn.value.token }
        let task = Task { () throws -> SignedIn in
            if let refresh = Keychain.read(Self.refreshAccount),
               let fresh = try? await Self.refresh(refresh, config: config) { return fresh }
            return try await Self.signUp(config: config)
        }
        signingIn = task
        defer { signingIn = nil }
        let fresh = try await task.value
        signedIn = fresh
        return fresh.token
    }

    private static func signUp(config: Config) async throws -> SignedIn {
        var parts = URLComponents(string: "https://identitytoolkit.googleapis.com/v1/accounts:signUp")!
        parts.queryItems = [URLQueryItem(name: "key", value: config.apiKey)]
        var request = URLRequest(url: parts.url!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"returnSecureToken":true}"#.utf8)
        return try await signIn(request, token: "idToken", refresh: "refreshToken", expires: "expiresIn")
    }

    private static func refresh(_ token: String, config: Config) async throws -> SignedIn {
        var parts = URLComponents(string: "https://securetoken.googleapis.com/v1/token")!
        parts.queryItems = [URLQueryItem(name: "key", value: config.apiKey)]
        var request = URLRequest(url: parts.url!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token"),
                           URLQueryItem(name: "refresh_token", value: token)]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        return try await signIn(request, token: "id_token", refresh: "refresh_token", expires: "expires_in")
    }

    private static func signIn(_ request: URLRequest, token: String, refresh: String,
                               expires: String) async throws -> SignedIn {
        var request = request
        // A key restricted to the app in the Cloud Console asks which app.
        if let bundle = Bundle.main.bundleIdentifier {
            request.setValue(bundle, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = body[token] as? String else { throw RelayError.signIn }
        if let next = body[refresh] as? String { Keychain.write(refreshAccount, value: next) }
        let seconds = (body[expires] as? String).flatMap(Double.init) ?? 3600
        return SignedIn(token: id, until: Date().addingTimeInterval(seconds))
    }
}
