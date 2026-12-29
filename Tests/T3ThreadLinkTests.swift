// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The provider session id read from each agent's log file name.
enum T3ThreadLinkTests {
    static func run(_ suite: TestSuite) {
        suite.expect(T3ThreadLink.nativeID(forSessionLog:
            "/Users/me/.claude/projects/-Users-me-app/3A34F7F6-D213-44F2-AFF1-1B807E326D49.jsonl")
            == "3a34f7f6-d213-44f2-aff1-1b807e326d49", "Claude log name gives its session id")
        suite.expect(T3ThreadLink.nativeID(forSessionLog:
            "/Users/me/.codex/sessions/2026/12/28/rollout-2026-12-28T22-07-30-01a2bffb-5929-7af3-93ec-8ed267f9a5c5.jsonl")
            == "01a2bffb-5929-7af3-93ec-8ed267f9a5c5", "Codex rollout name gives its thread id")
        suite.expect(T3ThreadLink.nativeID(forSessionLog: "/tmp/notes.jsonl") == nil, "short name has no id")
        suite.expect(T3ThreadLink.nativeID(forSessionLog: "/tmp/rollout-2026-12-28T22-07-30-not-a-uuid-at-all-here.jsonl") == nil,
                     "non-UUID tail has no id")
        suite.expect(T3ThreadLink.url(environment: "6bb1fa3f-4aed", thread: "thread:delegated-task:command%3Ax")?.absoluteString
            == "t3code://threads/6bb1fa3f-4aed/thread%3Adelegated-task%3Acommand%253Ax", "delegated thread id is escaped once more")
    }
}
