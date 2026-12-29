// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// A T3 Code thread waiting on the person: an approval or a question.
struct T3PendingRequest: Equatable {
    let id: String
    let thread: String
    let kind: String
    let title: String
    let url: URL?
    /// What it asks: the command, the file it would change, or the question.
    var detail = ""
    /// A question's parts, with the choices it offers.
    var questions: [T3Question] = []
    /// The T3 server on another machine that asks; nil for this Mac's own.
    var server: T3Server?
}

/// One question T3 Code asks, with its choices.
struct T3Question: Equatable {
    struct Option: Equatable {
        let label: String
        var description = ""
        /// What T3 takes back when it differs from the label.
        var value: String?

        var answer: String { value ?? label }
    }

    let id: String
    let text: String
    var header = ""
    var options: [Option] = []
    var multiSelect = false
    /// The fewest choices an answer with any choice takes.
    var minSelections = 1
    /// A multiple choice that is not required may be answered with none.
    var mayBeEmpty = false

    /// Whether `count` choices answer it, as T3 judges an answer.
    func accepts(_ count: Int) -> Bool { count == 0 ? mayBeEmpty : count >= minSelections }

    /// T3's `questions` array; empty when it or any question in it is unreadable,
    /// so a request is never answered in part.
    static func list(json: String) -> [T3Question] {
        guard let items = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return [] }
        let questions = items.map { item -> T3Question? in
            guard let text = item["question"] as? String else { return nil }
            let options = (item["options"] as? [[String: Any]] ?? []).compactMap { option in
                (option["label"] as? String).map {
                    Option(label: $0, description: option["description"] as? String ?? "", value: option["value"] as? String)
                }
            }
            let multiSelect = item["multiSelect"] as? Bool ?? false
            let least = multiSelect ? max(1, item["minSelections"] as? Int ?? 1) : 1
            // A minimum the choices cannot meet is left to T3.
            guard options.isEmpty || least <= options.count else { return nil }
            return T3Question(id: item["id"] as? String ?? text, text: text, header: item["header"] as? String ?? "",
                              options: options, multiSelect: multiSelect, minSelections: least,
                              mayBeEmpty: multiSelect && item["required"] as? Bool != true)
        }
        return questions.contains(where: { $0 == nil }) ? [] : questions.compactMap { $0 }
    }
}

/// Finds the T3 Code thread that drives an agent session, so a click on the
/// session can open that thread. Covers Claude Code and Codex: T3 Code runs them
/// itself and records each one's own session id next to its thread id.
enum T3ThreadLink {
    static var userData: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata")
    }

    /// `t3code://threads/<environment>/<thread>` for the session log at `file`,
    /// or nil when T3 Code did not start that session.
    static func url(forSessionLog file: String) -> URL? {
        guard let native = nativeID(forSessionLog: file),
              let thread = threadID(forNativeID: native, userData: userData)
        else { return nil }
        return url(thread: thread, userData: userData)
    }

    private static func url(thread: String, userData: URL) -> URL? {
        guard let environment = try? String(contentsOf: userData.appendingPathComponent("environment-id"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !environment.isEmpty
        else { return nil }
        return url(environment: environment, thread: thread)
    }

    /// The thread behind the session log at `file`, with its title and link.
    static func thread(forSessionLog file: String, userData: URL = userData) -> (id: String, title: String?, url: URL?)? {
        guard let native = nativeID(forSessionLog: file),
              let thread = threadID(forNativeID: native, userData: userData)
        else { return nil }
        let title = rows("""
            SELECT title FROM orchestration_v2_projection_threads
            WHERE thread_id = ? AND deleted_at IS NULL AND archived_at IS NULL
            """, binding: thread, columns: 1, userData: userData)?.first?.first
        return (thread, title, url(thread: thread, userData: userData))
    }

    /// Requests still waiting on the person, oldest first; nil when the
    /// database could not be read, which says nothing about them.
    static func pendingRequests(userData: URL = userData) -> [T3PendingRequest]? {
        rows("""
            SELECT r.runtime_request_id, r.thread_id, r.kind, t.title,
              COALESCE(json_extract(item, '$.prompt'),
                       (SELECT group_concat(json_extract(q.value, '$.question'), char(10))
                        FROM json_each(item, '$.questions') q), ''),
              COALESCE(json_extract(item, '$.questions'), '[]')
            FROM (SELECT r.*, (SELECT i.payload_json FROM orchestration_v2_projection_turn_items i
                               WHERE i.node_id = r.node_id AND i.thread_id = r.thread_id AND json_valid(i.payload_json)
                                 AND json_extract(i.payload_json, '$.requestId') = r.runtime_request_id
                                 AND i.type = CASE r.kind WHEN 'user_input' THEN 'user_input_request'
                                                          ELSE 'approval_request' END
                               LIMIT 1) AS item
                  FROM orchestration_v2_projection_runtime_requests r) r
            JOIN orchestration_v2_projection_threads t ON t.thread_id = r.thread_id
            WHERE r.status = 'pending' AND t.deleted_at IS NULL AND t.archived_at IS NULL
            ORDER BY r.created_at
            """, columns: 6, userData: userData)?.map {
            T3PendingRequest(id: $0[0], thread: $0[1], kind: $0[2], title: $0[3],
                             url: url(thread: $0[1], userData: userData), detail: $0[4],
                             questions: $0[2] == "user_input" ? T3Question.list(json: $0[5]) : [])
        }
    }

    private static var found: [String: URL] = [:]
    private static var missed: [String: Date] = [:]

    /// `url(forSessionLog:)` for views that redraw every second: a found link is
    /// kept, and a session T3 does not know yet is asked again after 10 seconds.
    @MainActor static func cachedURL(forSessionLog file: String, now: Date = Date()) -> URL? {
        if let url = found[file] { return url }
        if let last = missed[file], now.timeIntervalSince(last) < 10 { return nil }
        guard let url = url(forSessionLog: file) else {
            missed[file] = now
            return nil
        }
        found[file] = url
        missed[file] = nil
        return url
    }

    /// Delegated threads have ids like `thread:delegated-task:command%3A…`;
    /// T3 decodes the path, so every reserved character, `%` included, is escaped.
    static func url(environment: String, thread: String) -> URL? {
        func escaped(_ part: String) -> String? {
            part.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
        }
        guard let environment = escaped(environment), let thread = escaped(thread) else { return nil }
        return URL(string: "t3code://threads/\(environment)/\(thread)")
    }

    /// Claude Code names its log `<session>.jsonl`; Codex names it
    /// `rollout-<time>-<thread>.jsonl`. Both ids are 36-character UUIDs.
    static func nativeID(forSessionLog file: String) -> String? {
        let stem = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
        guard stem.count >= 36 else { return nil }
        let id = String(stem.suffix(36))
        return UUID(uuidString: id) == nil ? nil : id.lowercased()
    }

    private static func threadID(forNativeID native: String, userData: URL) -> String? {
        rows("""
            SELECT thread_id FROM orchestration_v2_projection_provider_threads
            WHERE json_valid(payload_json) AND json_extract(payload_json, '$.nativeThreadRef.nativeId') = ?
              AND thread_id IS NOT NULL
            ORDER BY updated_at DESC LIMIT 1
            """, binding: native, columns: 1, userData: userData)?.first?.first
    }

    /// The column's whole text: a NUL inside it shows as ␀ instead of ending it early.
    private static func text(_ stmt: OpaquePointer?, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(stmt, column) else { return "" }
        let count = Int(sqlite3_column_bytes(stmt, column))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
            .replacingOccurrences(of: "\u{0}", with: "␀")
    }

    private static func rows(_ query: String, binding: String? = nil, columns: Int32, userData: URL) -> [[String]]? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let path = userData.appendingPathComponent("statev2.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 200)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        if let binding {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, binding, -1, transient)
        }
        var found: [[String]] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                found.append((0..<columns).map { text(stmt, $0) })
            case SQLITE_DONE: return found
            default: return nil
            }
        }
    }
}
