// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// Finds the T3 Code thread that drives an agent session, so a click on the
/// session can open that thread. Covers Claude Code and Codex: T3 Code runs them
/// itself and records each one's own session id next to its thread id.
enum T3ThreadLink {
    private static var userData: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata")
    }

    /// `t3code://threads/<environment>/<thread>` for the session log at `file`,
    /// or nil when T3 Code did not start that session.
    static func url(forSessionLog file: String) -> URL? {
        guard let native = nativeID(forSessionLog: file),
              let environment = try? String(contentsOf: userData.appendingPathComponent("environment-id"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !environment.isEmpty,
              let thread = threadID(forNativeID: native)
        else { return nil }
        return url(environment: environment, thread: thread)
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

    private static func threadID(forNativeID native: String) -> String? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let path = userData.appendingPathComponent("statev2.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 200)
        let query = """
            SELECT thread_id FROM orchestration_v2_projection_provider_threads
            WHERE json_valid(payload_json) AND json_extract(payload_json, '$.nativeThreadRef.nativeId') = ?
              AND thread_id IS NOT NULL
            ORDER BY updated_at DESC LIMIT 1
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, native, -1, transient)
        guard sqlite3_step(stmt) == SQLITE_ROW, let text = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: text)
    }
}
