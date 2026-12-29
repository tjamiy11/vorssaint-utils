// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import Security

/// Approves or declines a T3 Code request from the island, the way T3's own
/// window does: a bearer token kept in the Keychain buys a one-use WebSocket
/// ticket, and `runtime-request.respond` goes over T3's RPC socket.
///
/// The token is made once with
/// `t3 auth session issue --scope orchestration:read --scope orchestration:operate --label vorssaint-notch`
/// and saved under the Keychain service below, account `notch`.
enum T3RequestResponder {
    enum Decision: String { case accept, decline }

    /// What goes back: a decision on an approval, or the answers to a question,
    /// keyed by question id (one label, or the labels of a multiple choice).
    enum Reply {
        case decision(Decision)
        case answers([String: Any])
    }

    static let keychainService = "com.vorssaint.t3-token"
    static let keychainAccount = "notch"
    static let timeout: TimeInterval = 10

    /// Sends the decision; nil on success, otherwise what went wrong, in a few words.
    static func respond(thread: String, request: String, decision: Decision,
                        userData: URL = T3ThreadLink.userData) async -> String? {
        await respond(thread: thread, request: request, reply: .decision(decision), userData: userData)
    }

    /// `server` names another machine's T3, from `notchT3Remotes`; nil is this Mac's.
    static func respond(thread: String, request: String, reply: Reply, server: T3Server? = nil,
                        userData: URL = T3ThreadLink.userData) async -> String? {
        let account = server?.account ?? keychainAccount
        // The Keychain can be slow, or ask; never on the main thread.
        guard let token = await Task.detached(operation: { Self.token(account: account) }).value
        else { return "No T3 login in the Keychain" }
        // A remote token goes only to the address it was set up for.
        guard let base = server.map({ $0.origin }) ?? serverBase(userData: userData),
              server.map({ T3Server.configured().contains($0) }) ?? true
        else { return "T3 is not running" }
        do {
            let ticket = try await webSocketTicket(base: base, token: token)
            guard let url = socketURL(base: base, ticket: ticket) else { return "T3 address unreadable" }
            let answer = try await send(commandMessage(thread: thread, request: request, reply: reply), to: url)
            return failure(inReply: answer)
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Parts, testable without T3

    /// The address T3's server listens on, from the file it writes at start.
    /// The token goes only to this Mac: a host that is not one of its own
    /// addresses reads as no server.
    static func serverBase(userData: URL, localHosts: Set<String> = localHosts()) -> URL? {
        guard let data = try? Data(contentsOf: userData.appendingPathComponent("server-runtime.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let origin = object["origin"] as? String,
              let url = URL(string: origin), ["http", "https"].contains(url.scheme ?? ""),
              let host = url.host?.lowercased(), localHosts.contains(host)
        else { return nil }
        return url
    }

    /// `localhost` and every address on this Mac's network interfaces.
    static func localHosts() -> Set<String> {
        var hosts: Set<String> = ["localhost"]
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return hosts }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr,
                  [sa_family_t(AF_INET), sa_family_t(AF_INET6)].contains(address.pointee.sa_family) else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(address.pointee.sa_family == sa_family_t(AF_INET)
                                   ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(address, length, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            // IPv6 link-local addresses carry `%interface` and repeat across interfaces: left out.
            let text = String(cString: name)
            if !text.contains("%") { hosts.insert(text.lowercased()) }
        }
        return hosts
    }

    static func socketURL(base: URL, ticket: String) -> URL? {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme == "https" ? "wss" : "ws"
        parts.path = "/ws"
        // A `+` left bare in a query reads as a space on the server.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let ticket = ticket.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        parts.percentEncodedQuery = "wsTicket=\(ticket)&orchestrationProtocol=2"
        return parts.url
    }

    static func commandMessage(thread: String, request: String, decision: Decision,
                               commandID: String = UUID().uuidString.lowercased()) -> String {
        commandMessage(thread: thread, request: request, reply: .decision(decision), commandID: commandID)
    }

    static func commandMessage(thread: String, request: String, reply: Reply,
                               commandID: String = UUID().uuidString.lowercased()) -> String {
        var payload: [String: Any] = ["type": "runtime-request.respond", "commandId": commandID,
                                      "threadId": thread, "requestId": request]
        switch reply {
        case .decision(let decision): payload["decision"] = decision.rawValue
        case .answers(let answers): payload["answers"] = answers
        }
        let message: [String: Any] = [
            "_tag": "Request", "id": "1", "tag": "orchestration.dispatchCommand", "headers": [],
            "payload": payload,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// True once `text` is the answer to our request.
    static func isReply(_ text: String) -> Bool {
        guard let object = json(text) else { return false }
        return object["_tag"] as? String == "Exit" && object["requestId"] as? String == "1"
    }

    /// nil when T3 accepted the decision, else its reason.
    static func failure(inReply text: String) -> String? {
        guard let object = json(text), let exit = object["exit"] as? [String: Any] else { return "Unreadable reply from T3" }
        if exit["_tag"] as? String == "Success" { return nil }
        let causes = exit["cause"] as? [[String: Any]] ?? []
        let error = causes.lazy.compactMap { $0["error"] as? [String: Any] }.first
        return [error?["detail"], error?["message"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? "T3 refused it"
    }

    // MARK: Network

    private struct Refused: LocalizedError {
        let errorDescription: String?
    }

    static func webSocketTicket(base: URL, token: String) async throws -> String {
        var request = URLRequest(url: base.appendingPathComponent("api/auth/websocket-ticket/rpc"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ticket = object["ticket"] as? String
        else { throw Refused(errorDescription: status == 401 ? "T3 login expired or revoked" : "T3 refused the login (\(status))") }
        return ticket
    }

    private static func send(_ message: String, to url: URL) async throws -> String {
        try await withSocket(url) { socket in
            try await socket.send(message)
            while true {
                let text = try await socket.receive()
                if isReply(text) { return text }
            }
        }
    }

    /// One open RPC socket, for `withSocket`.
    struct Socket {
        fileprivate let task: URLSessionWebSocketTask

        func send(_ text: String) async throws { try await task.send(.string(text)) }

        func receive() async throws -> String {
            switch try await task.receive() {
            case .string(let string): return string
            case .data(let data): return String(decoding: data, as: UTF8.self)
            @unknown default: return ""
            }
        }
    }

    /// Runs `body` on a socket to `url`, closed after at most `timeout`.
    static func withSocket<T>(_ url: URL, _ body: @escaping (Socket) async throws -> T) async throws -> T {
        let task = URLSession.shared.webSocketTask(with: url)
        // T3's thread list arrives as one message, past the 1 MiB default on a busy server.
        task.maximumMessageSize = 16 << 20
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }
        // The socket's send and receive ignore task cancellation; closing the
        // socket is what ends them, on a timeout or when the caller gives up.
        return try await withTaskCancellationHandler {
          try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await body(Socket(task: task)) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                task.cancel(with: .goingAway, reason: nil)
                throw Refused(errorDescription: "T3 did not answer")
            }
            defer {
                task.cancel(with: .normalClosure, reason: nil)
                group.cancelAll()
            }
            guard let reply = try await group.next() else { throw Refused(errorDescription: "T3 did not answer") }
            return reply
          }
        } onCancel: {
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    static func token(account: String = keychainAccount) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: keychainService,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              case let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty
        else { return nil }
        return token
    }

    private static func json(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
}
