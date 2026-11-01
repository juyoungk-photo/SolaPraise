//
//  FirebaseWire.swift
//  SolaPraise
//
//  The pure half of FirebaseRelay: where a chart's messages live in the
//  Realtime Database, how a Server-Sent Events stream is cut into events,
//  which of those events are new messages, and the once-only rule for a
//  message heard both in the room and from Firebase.
//
//  Pure, so it is checked without a network (Tools/check-firebase-relay.swift).
//

import Foundation

enum FirebaseWire {

    // MARK: What goes

    /// The room's kinds that also go beyond it: a chart's corrections and
    /// drawings, and `want`, without which `digest` and `chords` cannot
    /// be answered. Not `lead`/`leadEnd`: following the leader's page is
    /// about the room.
    static let relayed: Set<String> = ["delta", "lyrics", "chords", "digest", "ink", "want"]

    static func relays(_ kind: String) -> Bool { relayed.contains(kind) }

    /// Larger than this is not sent beyond the room — a heavy drawing.
    /// A chart's whole chord reading as XFDF is a few kilobytes.
    static let maxBody = 96 * 1024

    // MARK: Where

    /// The database's host — 「name-default-rtdb.firebaseio.com」 — from
    /// whatever the config holds: a bare host (the config's form, as `//`
    /// starts a comment in an xcconfig) or a pasted URL.
    static func host(_ raw: String) -> String? {
        var host = raw.trimmingCharacters(in: .whitespaces)
        for scheme in ["https://", "http://"] where host.hasPrefix(scheme) { host.removeFirst(scheme.count) }
        while host.hasSuffix("/") { host.removeLast() }
        guard !host.isEmpty, !host.hasPrefix("$("), !host.contains("/"), host.contains(".") else { return nil }
        return host
    }

    /// One chart's name as a database key: the attachment's file id and
    /// which pages, with anything a key may not hold (. $ # [ ] / and the
    /// rest) written as %XX.
    static func chartNode(fileId: String, key: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_:,")
        let raw = fileId + "|" + key
        return raw.unicodeScalars.map { scalar -> String in
            if allowed.contains(scalar) { return String(scalar) }
            if scalar == "|" { return "|" }
            return String(scalar).utf8.map { String(format: "%%%02X", $0) }.joined()
        }.joined()
    }

    /// 「teams/<team>/charts/<chart>/log」: the team by its digest only
    /// (RehearsalLink.teamTag), never the sheet's id.
    static func logPath(team: String, fileId: String, key: String) -> String {
        "teams/\(team)/charts/\(chartNode(fileId: fileId, key: key))/log"
    }

    /// The REST address of a path. Listening: from the last message on the
    /// first connection, from the last one heard after a reconnect — so a
    /// message sent while the stream was down still arrives.
    static func url(host: String, path: String, auth: String?, after lastKey: String? = nil,
                    listening: Bool = false) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = "/" + path + ".json"
        var query: [URLQueryItem] = []
        if let auth { query.append(URLQueryItem(name: "auth", value: auth)) }
        if listening {
            query.append(URLQueryItem(name: "orderBy", value: "\"$key\""))
            if let lastKey {
                query.append(URLQueryItem(name: "startAt", value: "\"\(lastKey)\""))
                query.append(URLQueryItem(name: "limitToFirst", value: "50"))
            } else {
                query.append(URLQueryItem(name: "limitToLast", value: "1"))
            }
        }
        if !query.isEmpty { parts.queryItems = query }
        // URLComponents leaves + alone in a query; a token may hold one.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    // MARK: The stream

    struct Event: Equatable {
        var name: String
        var data: String
    }

    /// Server-Sent Events, cut as they come: bytes in — split anywhere,
    /// a character's bytes too — whole events out.
    struct EventParser {
        private var pending = Data()
        private var name = ""
        private var data: [String] = []

        mutating func feed(_ chunk: Data) -> [Event] {
            pending.append(chunk)
            var events: [Event] = []
            while let newline = pending.firstIndex(of: 10) {
                var lineData = pending[pending.startIndex..<newline]
                if lineData.last == 13 { lineData = lineData.dropLast() }
                pending = Data(pending[pending.index(after: newline)...])
                let line = String(decoding: lineData, as: UTF8.self)
                if line.isEmpty {
                    if !data.isEmpty || !name.isEmpty {
                        events.append(Event(name: name.isEmpty ? "message" : name, data: data.joined(separator: "\n")))
                    }
                    name = ""
                    data = []
                    continue
                }
                if line.hasPrefix(":") { continue }
                let field: Substring
                var value: Substring
                if let colon = line.firstIndex(of: ":") {
                    field = line[..<colon]
                    value = line[line.index(after: colon)...]
                    if value.hasPrefix(" ") { value = value.dropFirst() }
                } else {
                    field = Substring(line)
                    value = ""
                }
                switch field {
                case "event": name = String(value)
                case "data": data.append(String(value))
                default: break
                }
            }
            return events
        }
    }

    /// Where a stream is: whether its first event (what is there already)
    /// has come, and the newest message key taken.
    struct StreamState: Equatable {
        var primed = false
        var lastKey: String?
    }

    enum Outcome: Equatable {
        /// New messages, oldest first, each the JSON of one.
        case messages([Data])
        /// The token ran out: sign in again and reconnect.
        case reauth
        /// Refused — the rules, or the database gone: wait and retry.
        case cancel
        case nothing
    }

    /// One event of a chart's log, read. The first `put` of a connection
    /// is what is there already: on a first connection only its key is
    /// taken (nothing old is replayed), after a reconnect what came since
    /// the last key heard. Push ids sort by time, so a key is new when it
    /// sorts after the last one.
    static func read(_ event: Event, state: inout StreamState) -> Outcome {
        switch event.name {
        case "auth_revoked": return .reauth
        case "cancel": return .cancel
        case "put", "patch": break
        default: return .nothing
        }
        guard let body = try? JSONSerialization.jsonObject(with: Data(event.data.utf8), options: [.fragmentsAllowed])
                as? [String: Any],
              let path = body["path"] as? String else { return .nothing }
        let value = body["data"]

        var children: [(String, Any)] = []
        if path == "/" {
            let all = (value as? [String: Any]) ?? [:]
            if event.name == "put", !state.primed {
                state.primed = true
                guard state.lastKey != nil else {
                    state.lastKey = all.keys.max()
                    return .nothing
                }
            }
            children = all.map { ($0.key, $0.value) }
        } else {
            let parts = path.split(separator: "/")
            // Only whole messages: a message is written once, never a field.
            guard parts.count == 1, let value, !(value is NSNull) else { return .nothing }
            children = [(String(parts[0]), value)]
        }
        let last = state.lastKey
        let fresh = children
            .filter { child in !(child.1 is NSNull) && (last.map { child.0 > $0 } ?? true) }
            .sorted { $0.0 < $1.0 }
        guard let newest = fresh.last?.0 else { return .nothing }
        state.lastKey = newest
        let bodies = fresh.compactMap { try? JSONSerialization.data(withJSONObject: $0.1) }
        return bodies.isEmpty ? .nothing : .messages(bodies)
    }

    // MARK: The message

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.dataEncodingStrategy = .base64
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        return decoder
    }()

    /// The JSON written, or nil when too large to send beyond the room.
    static func body<T: Encodable>(_ value: T) -> Data? {
        guard let data = try? encoder.encode(value), data.count <= maxBody else { return nil }
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? decoder.decode(type, from: data)
    }

    // MARK: Once

    /// Messages already taken, by sender and the moment sent: one heard in
    /// the room and again from Firebase is taken the first time only.
    struct Recent {
        private var order: [String] = []
        private var seen: Set<String> = []
        let capacity: Int

        init(capacity: Int = 512) { self.capacity = capacity }

        /// True the first time; a message without a time is always new.
        mutating func firstTime(sender: String, sentAt: Date?) -> Bool {
            guard let sentAt else { return true }
            let id = sender + "@" + String(Int64((sentAt.timeIntervalSince1970 * 1000).rounded()))
            guard seen.insert(id).inserted else { return false }
            order.append(id)
            if order.count > capacity { seen.remove(order.removeFirst()) }
            return true
        }
    }
}
