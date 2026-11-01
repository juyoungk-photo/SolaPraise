//
//  check-firebase-relay.swift
//  SolaPraise
//
//  The parts of the Firebase relay that can be wrong without a network:
//  cutting a Server-Sent Events stream into events (split anywhere, a
//  Korean character's bytes too), telling new messages from what was
//  there already, the database paths, the room's Message as JSON and back,
//  and taking a message heard twice only once.
//
//  WHY THIS EXISTS: a stream read wrong looks like "nobody fixed anything"
//  — no error, just no chords arriving. And a message taken twice applies
//  a delta twice. The simulator has no Firebase project; this is the
//  runnable proof of everything up to the socket.
//
//  Run:
//      swiftc -O -o /tmp/firebaserelay \
//          Sources/Team/FirebaseWire.swift Sources/Team/RichPage.swift \
//          Sources/Team/RehearsalLink.swift Tools/check-firebase-relay.swift
//      /tmp/firebaserelay
//

import Foundation

@main
struct CheckFirebaseRelay {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ message: String) {
            if !ok { failures += 1; print("FAIL: \(message)") }
        }

        // MARK: Events, cut anywhere

        let stream = """
        event: put
        data: {"path":"/","data":{"-Nb1":{"kind":"delta"}}}

        event: keep-alive
        data: null

        : a comment
        event: put\r
        data: {"path":"/-Nb2","data":{"kind":"lyrics","from":"김예배"}}\r
        \r
        event: patch
        data: {"path":"/","data":{"-Nb4":{"kind":"ink"},"-Nb3":{"kind":"chords"}}}

        event: auth_revoked
        data: credential is no longer valid

        event: cancel
        data: Permission denied


        """
        let whole = Array(stream.utf8)
        var expected: [FirebaseWire.Event] = []
        do {
            var parser = FirebaseWire.EventParser()
            expected = parser.feed(Data(whole))
        }
        expect(expected.map(\.name) == ["put", "keep-alive", "put", "patch", "auth_revoked", "cancel"],
               "events in one piece: \(expected.map(\.name))")
        expect(expected.count > 2 && expected[2].data.contains("김예배"), "a Korean name survives")
        // Every split point, one or two cuts, the same events.
        for size in [1, 2, 3, 7, 64] {
            var parser = FirebaseWire.EventParser()
            var got: [FirebaseWire.Event] = []
            var at = 0
            while at < whole.count {
                let end = min(at + size, whole.count)
                got += parser.feed(Data(whole[at..<end]))
                at = end
            }
            expect(got == expected, "events cut every \(size) bytes")
        }

        // MARK: New messages only

        var state = FirebaseWire.StreamState()
        func kinds(_ outcome: FirebaseWire.Outcome) -> [String] {
            guard case .messages(let bodies) = outcome else { return [] }
            return bodies.compactMap {
                (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["kind"] as? String
            }
        }
        let first = FirebaseWire.read(expected[0], state: &state)
        expect(first == .nothing && state.lastKey == "-Nb1", "first put: nothing replayed, its key kept")
        expect(FirebaseWire.read(expected[1], state: &state) == .nothing, "keep-alive: nothing")
        expect(kinds(FirebaseWire.read(expected[2], state: &state)) == ["lyrics"], "a new message")
        expect(kinds(FirebaseWire.read(expected[3], state: &state)) == ["chords", "ink"], "a patch, oldest first")
        expect(state.lastKey == "-Nb4", "newest key after the patch")
        expect(FirebaseWire.read(expected[2], state: &state) == .nothing, "an old message again: nothing")
        expect(FirebaseWire.read(expected[4], state: &state) == .reauth, "auth_revoked: sign in again")
        expect(FirebaseWire.read(expected[5], state: &state) == .cancel, "cancel: wait and retry")
        // A message falling out of the limitToLast window: removed, not new.
        let removed = FirebaseWire.Event(name: "put", data: #"{"path":"/-Nb4","data":null}"#)
        expect(FirebaseWire.read(removed, state: &state) == .nothing, "a removal: nothing")
        // A field written under a message: not a message.
        let field = FirebaseWire.Event(name: "put", data: #"{"path":"/-Nb9/kind","data":"delta"}"#)
        expect(FirebaseWire.read(field, state: &state) == .nothing, "a field: nothing")

        // Reconnected: the first put holds what came since — only newer.
        state.primed = false
        let since = FirebaseWire.Event(name: "put",
            data: #"{"path":"/","data":{"-Nb4":{"kind":"ink"},"-Nb5":{"kind":"delta"},"-Nb6":{"kind":"digest"}}}"#)
        expect(kinds(FirebaseWire.read(since, state: &state)) == ["delta", "digest"], "after a reconnect, only newer")
        // An empty log on a first connection.
        var empty = FirebaseWire.StreamState()
        let none = FirebaseWire.Event(name: "put", data: #"{"path":"/","data":null}"#)
        expect(FirebaseWire.read(none, state: &empty) == .nothing && empty.primed && empty.lastKey == nil,
               "empty log: primed, no key")
        let firstEver = FirebaseWire.Event(name: "put", data: #"{"path":"/-Na0","data":{"kind":"delta"}}"#)
        expect(kinds(FirebaseWire.read(firstEver, state: &empty)) == ["delta"], "the first message of an empty log")

        // MARK: Where

        expect(FirebaseWire.host("demo-default-rtdb.firebaseio.com") == "demo-default-rtdb.firebaseio.com", "bare host")
        expect(FirebaseWire.host("https://demo-default-rtdb.firebaseio.com/") == "demo-default-rtdb.firebaseio.com",
               "pasted URL")
        expect(FirebaseWire.host("$(FIREBASE_DB_URL)") == nil, "unset config")
        expect(FirebaseWire.host("https:") == nil, "an https:// cut by the xcconfig comment")
        expect(FirebaseWire.host("") == nil, "empty")
        expect(FirebaseWire.chartNode(fileId: "1aB-c_D", key: "all") == "1aB-c_D|all", "plain node")
        expect(FirebaseWire.chartNode(fileId: "f.x", key: "pages:1,2") == "f%2Ex|pages:1,2", "a dot escaped")
        let node = FirebaseWire.chartNode(fileId: "a/b#c$d[e]", key: "all")
        expect(!node.contains { "./#$[]".contains($0) }, "no forbidden characters: \(node)")
        expect(FirebaseWire.logPath(team: "abc123", fileId: "F", key: "all") == "teams/abc123/charts/F|all/log",
               "log path")
        let tag = RehearsalLink.teamTag("a-sheet-id")
        expect(tag.count == 12 && !FirebaseWire.logPath(team: tag, fileId: "F", key: "all").contains("a-sheet-id"),
               "the team by its digest, not the sheet id")
        let listen = FirebaseWire.url(host: "h.firebaseio.com", path: "teams/t/charts/F|all/log", auth: "to+k",
                                      listening: true)?.absoluteString ?? ""
        expect(listen.hasPrefix("https://h.firebaseio.com/teams/t/charts/F%7Call/log.json?"), "listen URL: \(listen)")
        expect(listen.contains("auth=to%2Bk") && listen.contains("limitToLast=1")
               && listen.contains("orderBy=%22$key%22"), "listen query: \(listen)")
        let again = FirebaseWire.url(host: "h.firebaseio.com", path: "p", auth: "t", after: "-Nb4",
                                     listening: true)?.absoluteString ?? ""
        expect(again.contains("startAt=%22-Nb4%22") && !again.contains("limitToLast"), "reconnect URL: \(again)")
        let post = FirebaseWire.url(host: "h.firebaseio.com", path: "p", auth: "t")?.absoluteString ?? ""
        expect(post == "https://h.firebaseio.com/p.json?auth=t", "post URL: \(post)")

        // MARK: The message, there and back

        let sent = Date(timeIntervalSince1970: 1_793_000_000.123)
        var message = RehearsalLink.Message(kind: .delta, fileId: "F", key: "pages:1,2",
                                            xfdf: "<xfdf><add/></xfdf>", corrected: sent, root: 7, to: nil,
                                            from: "김예배")
        message.sender = "device-A"
        message.sentAt = sent
        message.rich = RichPage(data: Data([1, 2, 3, 250]), width: 768, height: 1024)
        guard let body = FirebaseWire.body(message),
              let back = FirebaseWire.decode(RehearsalLink.Message.self, from: body) else {
            print("FAIL: message did not round-trip"); exit(1)
        }
        expect(back.kind == .delta && back.fileId == "F" && back.key == "pages:1,2" && back.xfdf == message.xfdf
               && back.root == 7 && back.from == "김예배" && back.sender == "device-A" && back.to == nil
               && back.rich == message.rich, "message round-trip")
        expect(abs((back.sentAt ?? .distantPast).timeIntervalSince(sent)) < 0.001, "sentAt to the millisecond")
        let json = String(decoding: body, as: UTF8.self)
        expect(!json.contains("\"to\""), "nil fields are left out")
        // Through a stream event, as the relay reads it.
        var streamed = FirebaseWire.StreamState(primed: true, lastKey: "-Nb1")
        let wrapped = #"{"path":"/-Nc1","data":"# + json + "}"
        if case .messages(let bodies) = FirebaseWire.read(.init(name: "put", data: wrapped), state: &streamed),
           let only = bodies.first, let read = FirebaseWire.decode(RehearsalLink.Message.self, from: only) {
            expect(read.xfdf == message.xfdf && read.sender == "device-A", "a message through the stream")
        } else {
            expect(false, "a message through the stream")
        }
        // Too heavy for beyond the room: not sent.
        var heavy = message
        heavy.rich = RichPage(data: Data(count: FirebaseWire.maxBody), width: 1, height: 1)
        expect(FirebaseWire.body(heavy) == nil, "a heavy drawing stays in the room")
        // Which kinds go.
        let goes = RehearsalLink.Message.Kind.allKinds.filter { FirebaseWire.relays($0.rawValue) }.map(\.rawValue)
        expect(Set(goes) == ["delta", "lyrics", "chords", "digest", "ink", "want"], "relayed kinds: \(goes)")

        // MARK: Once

        var recent = FirebaseWire.Recent(capacity: 3)
        expect(recent.firstTime(sender: "A", sentAt: sent), "first hearing")
        // The same message from the other way, its time through JSON.
        expect(!recent.firstTime(sender: "A", sentAt: back.sentAt), "heard again from Firebase: not again")
        expect(recent.firstTime(sender: "B", sentAt: sent), "another device at the same moment")
        expect(recent.firstTime(sender: "A", sentAt: sent.addingTimeInterval(0.002)), "the next message")
        expect(recent.firstTime(sender: "A", sentAt: nil) && recent.firstTime(sender: "A", sentAt: nil),
               "no time: always taken")
        _ = recent.firstTime(sender: "C", sentAt: sent)
        _ = recent.firstTime(sender: "D", sentAt: sent)
        expect(recent.firstTime(sender: "A", sentAt: sent), "forgotten past capacity")

        if failures == 0 { print("PASS: firebase relay") } else { print("\(failures) failure(s)"); exit(1) }
    }
}

extension RehearsalLink.Message.Kind {
    static let allKinds: [Self] = [.delta, .lyrics, .want, .chords, .digest, .ink, .lead, .leadEnd]
}
