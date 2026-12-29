// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A T3 Code server on another machine, such as a PC on the same tailnet.
/// Set with
/// `defaults write com.vorssaint.utils notchT3Remotes -array '{origin="http://host:3773"; environment="<id>"; account="<name>";}'`,
/// where `account` names the token in the Keychain under `T3RequestResponder.keychainService`.
/// `notch` is this Mac's own token, so an entry naming it is ignored.
struct T3Server: Hashable {
    static let defaultsKey = "notchT3Remotes"

    let origin: URL
    /// The server's environment id, for `t3code://` links to its threads.
    let environment: String
    let account: String

    static func configured(_ defaults: UserDefaults = .standard) -> [T3Server] {
        (defaults.array(forKey: defaultsKey) as? [[String: String]] ?? []).compactMap { entry in
            guard let text = entry["origin"], let origin = URL(string: text),
                  ["http", "https"].contains(origin.scheme ?? ""), origin.host != nil,
                  let environment = entry["environment"], !environment.isEmpty,
                  let account = entry["account"], !account.isEmpty,
                  // This Mac's own token never goes to another machine.
                  account != T3RequestResponder.keychainAccount
            else { return nil }
            return T3Server(origin: origin, environment: environment, account: account)
        }
    }
}

/// Requests waiting on the person in another machine's T3 Code, read over its
/// RPC socket: the sidebar's thread list names them, and each one's turn item
/// carries its command or questions.
enum T3RemoteRequests {
    /// The pending requests on `server`, or nil when it could not be read.
    /// `known` holds requests read before, whose text is not asked again.
    static func poll(_ server: T3Server, known: [String: T3PendingRequest]) async -> [T3PendingRequest]? {
        guard let token = await Task.detached(operation: { T3RequestResponder.token(account: server.account) }).value,
              let ticket = try? await T3RequestResponder.webSocketTicket(base: server.origin, token: token),
              let url = T3RequestResponder.socketURL(base: server.origin, ticket: ticket)
        else { return nil }
        return try? await T3RequestResponder.withSocket(url) { socket in
            try await socket.send(message(id: "1", tag: "orchestration.subscribeShell", payload: [:]))
            var waiting: [Waiting]?
            while waiting == nil {
                let text = try await socket.receive()
                if refused(text) { throw URLError(.badServerResponse) }
                waiting = pending(inShell: text)
            }
            var found: [String: T3PendingRequest] = [:]
            var asked: [String: Waiting] = [:]
            for (index, request) in (waiting ?? []).enumerated() {
                // A request read in full is not asked again; one whose item could not be read is.
                if let old = known[request.id], !old.detail.isEmpty || !old.questions.isEmpty {
                    found[request.id] = old
                } else {
                    let id = String(index + 2)
                    asked[id] = request
                    try await socket.send(message(id: id, tag: "orchestration.getTurnItem",
                                                  payload: ["threadId": request.thread, "itemId": itemID(request: request.id)]))
                }
            }
            while !asked.isEmpty {
                let text = try await socket.receive()
                guard let object = json(text), object["_tag"] as? String == "Exit",
                      let id = object["requestId"] as? String, let request = asked.removeValue(forKey: id)
                else { continue }
                let parts = item(inReply: object)
                found[request.id] = T3PendingRequest(
                    id: request.id, thread: request.thread, kind: request.kind, title: request.title,
                    url: T3ThreadLink.url(environment: server.environment, thread: request.thread),
                    detail: parts.detail, questions: request.kind == "user_input" ? parts.questions : [],
                    server: server)
            }
            return (waiting ?? []).compactMap { found[$0.id] }
        }
    }

    // MARK: Parts, testable without a server

    struct Waiting: Equatable {
        let id: String
        let thread: String
        let kind: String
        let title: String
    }

    /// The requests the thread list names, oldest first; nil for any other message.
    static func pending(inShell text: String) -> [Waiting]? {
        guard let object = json(text), object["_tag"] as? String == "Chunk", object["requestId"] as? String == "1",
              let values = object["values"] as? [[String: Any]],
              values.contains(where: { $0["kind"] as? String == "snapshot" })
        else { return nil }
        var found: [(created: String, request: Waiting)] = []
        for value in values where value["kind"] as? String == "snapshot" {
            let threads = (value["snapshot"] as? [String: Any])?["threads"] as? [[String: Any]] ?? []
            for thread in threads where thread["deletedAt"] as? String == nil && thread["archivedAt"] as? String == nil {
                guard let pending = thread["pendingRuntimeRequest"] as? [String: Any],
                      let id = pending["id"] as? String, let threadID = thread["id"] as? String
                else { continue }
                found.append((pending["createdAt"] as? String ?? "",
                              Waiting(id: id, thread: threadID, kind: pending["kind"] as? String ?? "",
                                      title: thread["title"] as? String ?? "")))
            }
        }
        return found.sorted { $0.created < $1.created }.map(\.request)
    }

    /// True when the server ended the thread-list request instead of sending it.
    static func refused(_ text: String) -> Bool {
        guard let object = json(text) else { return false }
        return object["_tag"] as? String == "Exit" && object["requestId"] as? String == "1"
    }

    /// T3 names a request's turn item after the request, percent-encoded as JavaScript's encodeURIComponent does.
    static func itemID(request: String) -> String {
        let kept = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return "turn-item:runtime-request:" + (request.addingPercentEncoding(withAllowedCharacters: kept) ?? request)
    }

    /// The command, file or questions in a `getTurnItem` reply.
    static func item(inReply object: [String: Any]) -> (detail: String, questions: [T3Question]) {
        let exit = object["exit"] as? [String: Any]
        let item = ((exit?["value"] as? [String: Any])?["item"] as? [String: Any]) ?? [:]
        let raw = item["questions"] as? [[String: Any]] ?? []
        let questions = (try? JSONSerialization.data(withJSONObject: raw))
            .map { T3Question.list(json: String(decoding: $0, as: UTF8.self)) } ?? []
        let detail = item["prompt"] as? String
            ?? raw.compactMap { $0["question"] as? String }.joined(separator: "\n")
        return (detail, questions)
    }

    static func message(id: String, tag: String, payload: [String: Any]) -> String {
        let message: [String: Any] = ["_tag": "Request", "id": id, "tag": tag, "payload": payload, "headers": []]
        let data = (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func json(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
}

/// The last requests read from each remote server, refreshed in the background.
/// A server that cannot be read keeps its last list for `staleAfter`, so a
/// dropped poll does not read as a new request when it comes back; past that
/// (asleep, off the tailnet) its rows go, since they cannot be answered.
final class T3RemoteStore {
    static let staleAfter: TimeInterval = 30

    private let lock = NSLock()
    private var lists: [T3Server: [T3PendingRequest]] = [:]
    /// When each server was last read.
    private var read: [T3Server: Date] = [:]
    private var polling = false

    var current: [T3PendingRequest] { current(servers: T3Server.configured(), now: Date()) }

    /// The rows of `servers` read within `staleAfter` of `now`, in their order.
    func current(servers: [T3Server], now: Date) -> [T3PendingRequest] {
        var listed: Set<T3Server> = []
        return lock.withLock {
            servers.filter { listed.insert($0).inserted }.flatMap { server -> [T3PendingRequest] in
                guard let at = read[server], now.timeIntervalSince(at) < Self.staleAfter else { return [] }
                return lists[server] ?? []
            }
        }
    }

    func record(_ list: [T3PendingRequest], from server: T3Server, at now: Date = Date()) {
        lock.withLock {
            lists[server] = list
            read[server] = now
        }
    }

    func refresh() {
        let servers = T3Server.configured()
        let starts = lock.withLock { () -> Bool in
            guard !polling else { return false }
            polling = true
            return true
        }
        guard !servers.isEmpty, starts else {
            if starts { lock.withLock { polling = false } }
            return
        }
        Task.detached { [self] in
            for server in servers {
                let known = lock.withLock { Dictionary((lists[server] ?? []).map { ($0.id, $0) }) { first, _ in first } }
                if let list = await T3RemoteRequests.poll(server, known: known) {
                    record(list, from: server)
                }
            }
            lock.withLock { polling = false }
        }
    }
}
