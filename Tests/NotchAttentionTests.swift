// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// Pending T3 requests read from a database shaped like T3's, and the rules of
/// the "Needs you" rows and the island opening by itself.
enum NotchAttentionTests {
    static func run(_ suite: TestSuite) {
        database(suite)
        list(suite)
        opening(suite)
        finishedLogs(suite)
        responder(suite)
        remote(suite)
        layout(suite)
    }

    private static func layout(_ suite: TestSuite) {
        typealias L = NotchRequestLayout
        suite.expect(L.detailLines("", width: 400) == 0 && L.detailLines("ls ~", width: 400) == 1,
                     "a short command takes one line, none without text")
        suite.expect(L.detailLines("a\nb\nc", width: 400) == 3, "each line of a script counts")
        suite.expect(L.detailLines(String(repeating: "x", count: 120), width: 400) == 3, "a long line wraps")
        suite.expect(L.detailLines(String(repeating: "x\n", count: 20), width: 400) == 21,
                     "a long script counts every line, so none is approved unseen")
        let approval = NotchAttentionItem(id: "a", kind: .approval, title: "t", url: nil, detail: "ls ~", request: "r1")
        let question = NotchAttentionItem(id: "b", kind: .question, title: "t", url: nil, detail: "Which?")
        let one = L.height([approval], width: 400)
        suite.expect(one == 2 * L.verticalPadding + L.header + L.headerGap + L.titleRow
                     + L.rowGap + L.detailLine + 2 * L.detailInset + L.rowGap + L.buttons,
                     "one approval is as tall as its title, command and buttons")
        suite.expect(L.height([question], width: 400) == one - L.rowGap - L.buttons, "a question has no buttons")
        suite.expect(L.height([approval, question], width: 400) > one && L.height([], width: 400) == 0,
                     "more requests make a taller page; none, no page")
        let blank = NotchAttentionItem(id: "c", kind: .approval, title: "t", url: nil, detail: " \n", request: "r2")
        suite.expect(approval.decides && !blank.decides && !question.decides,
                     "Approve and Decline show only beside a command")
        let choices = [T3Question(id: "q1", text: "Which?", options: [.init(label: "A"), .init(label: "B")])]
        let pick = NotchAttentionItem(id: "d", kind: .question, title: "t", url: nil, detail: "Which?", request: "r3",
                                      questions: choices)
        let open = NotchAttentionItem(id: "e", kind: .question, title: "t", url: nil, detail: "Why?", request: "r4",
                                      questions: [T3Question(id: "q2", text: "Why?")])
        suite.expect(pick.answersHere && !open.answersHere && !approval.answersHere,
                     "only a question whose every part has choices is answered in the island")
        suite.expect(L.height(of: pick, width: 400) == L.titleRow + L.rowGap + L.detailLine + 2 * L.option
                     + L.rowGap + L.buttons, "a question is as tall as its text, its choices and Send")
    }

    private static func remote(_ suite: TestSuite) {
        let shell = #"{"_tag":"Chunk","requestId":"1","values":[{"kind":"snapshot","snapshot":{"threads":[{"id":"t1","title":"Build","pendingRuntimeRequest":{"id":"r:b","kind":"command","createdAt":"2026-12-29T10:00:02Z"},"deletedAt":null,"archivedAt":null},{"id":"t2","title":"Ask","pendingRuntimeRequest":{"id":"r:a","kind":"user_input","createdAt":"2026-12-29T10:00:01Z"},"deletedAt":null,"archivedAt":null},{"id":"t3","title":"Idle","pendingRuntimeRequest":null},{"id":"t4","title":"Gone","pendingRuntimeRequest":{"id":"r:c","kind":"command","createdAt":"2026-12-29T10:00:03Z"},"deletedAt":"2026-12-29T11:00:00Z"}]}},{"kind":"snapshot","snapshot":{"threads":[],"projects":[]}}]}"#
        suite.expect(T3RemoteRequests.pending(inShell: shell)
                     == [.init(id: "r:a", thread: "t2", kind: "user_input", title: "Ask"),
                         .init(id: "r:b", thread: "t1", kind: "command", title: "Build")],
                     "the thread list names live threads' pending requests, oldest first")
        suite.expect(T3RemoteRequests.pending(inShell: #"{"_tag":"Chunk","requestId":"1","values":[{"kind":"thread.updated"}]}"#) == nil
                     && T3RemoteRequests.pending(inShell: #"{"_tag":"Exit","requestId":"2"}"#) == nil,
                     "only the list's snapshot is read")
        suite.expect(T3RemoteRequests.itemID(request: "runtime-request:provider:a%3Ab:native-request:x")
                     == "turn-item:runtime-request:runtime-request%3Aprovider%3Aa%253Ab%3Anative-request%3Ax",
                     "a request's turn item id is encoded as T3 encodes it")
        suite.expect(T3RemoteRequests.itemID(request: "é1") == "turn-item:runtime-request:%C3%A91",
                     "letters outside ASCII are encoded, as encodeURIComponent does")
        suite.expect(T3RemoteRequests.refused(#"{"_tag":"Exit","requestId":"1","exit":{"_tag":"Failure"}}"#)
                     && !T3RemoteRequests.refused(#"{"_tag":"Exit","requestId":"2"}"#)
                     && !T3RemoteRequests.refused(#"{"_tag":"Chunk","requestId":"1"}"#),
                     "an ended thread-list request stops the poll")
        suite.expect(T3Question.list(json: #"[{"id":"q","question":"Which?","multiSelect":true,"required":true,"minSelections":5,"options":[{"label":"A"},{"label":"B"}]}]"#).isEmpty,
                     "a minimum the choices cannot meet leaves the request to T3")
        let picks = T3Question.list(json: #"[{"id":"q","question":"Which?","multiSelect":true,"minSelections":2,"options":[{"label":"A"},{"label":"B"}]},{"id":"r","question":"Which?","multiSelect":true,"required":true,"minSelections":2,"options":[{"label":"A"},{"label":"B"}]},{"id":"s","question":"Any?","multiSelect":true,"required":true,"options":[{"label":"A"}]},{"id":"t","question":"One?","options":[{"label":"C"}]}]"#)
        suite.expect(picks.map { [0, 1, 2].map($0.accepts) }
                     == [[true, false, true], [false, false, true], [false, true, true], [false, true, true]],
                     "an optional multiple choice takes none or its minimum, a required one its minimum, a single choice one")
        suite.expect(T3Question.list(json: #"[{"id":"q","question":"Which?","options":[{"label":"A"}]},{"id":"r","options":[]}]"#).isEmpty,
                     "one unreadable question leaves the whole request to T3")
        let partial = (try? JSONSerialization.jsonObject(with: Data(#"{"_tag":"Exit","requestId":"2","exit":{"_tag":"Success","value":{"item":{"type":"user_input_request","questions":[{"id":"q","question":"Which?","options":[{"label":"A"}]},{"id":"r"}]}}}}"#.utf8))) as? [String: Any] ?? [:]
        suite.expect(T3RemoteRequests.item(inReply: partial).questions.isEmpty
                     && T3RemoteRequests.item(inReply: partial).detail == "Which?",
                     "a request left to T3 still shows its readable question text")
        let command = (try? JSONSerialization.jsonObject(with: Data(#"{"_tag":"Exit","requestId":"2","exit":{"_tag":"Success","value":{"item":{"type":"approval_request","prompt":"ls ~"}}}}"#.utf8))) as? [String: Any] ?? [:]
        let asked = (try? JSONSerialization.jsonObject(with: Data(#"{"_tag":"Exit","requestId":"3","exit":{"_tag":"Success","value":{"item":{"type":"user_input_request","questions":[{"id":"q","question":"Which?","multiSelect":true,"required":true,"minSelections":2,"options":[{"label":"A"},{"label":"Europe","value":"eu-west"}]}]}}}}"#.utf8))) as? [String: Any] ?? [:]
        suite.expect(T3RemoteRequests.item(inReply: command).detail == "ls ~"
                     && T3RemoteRequests.item(inReply: asked).detail == "Which?"
                     && T3RemoteRequests.item(inReply: asked).questions.first?.options.map(\.answer) == ["A", "eu-west"]
                     && T3RemoteRequests.item(inReply: asked).questions.first?.minSelections == 2,
                     "a turn item carries the command, or the questions and their choices")
        let defaults = UserDefaults(suiteName: "com.vorssaint.tests.t3-remotes.\(UUID().uuidString)")!
        defaults.set([["origin": "http://100.1.2.4:3773", "environment": "env-pc", "account": "pc"],
                      ["origin": "ftp://x", "environment": "e", "account": "a"],
                      ["origin": "http://100.1.2.5:3773", "account": "a"],
                      ["origin": "http://100.1.2.7:3773", "environment": "e", "account": T3RequestResponder.keychainAccount]],
                     forKey: T3Server.defaultsKey)
        suite.expect(T3Server.configured(defaults)
                     == [T3Server(origin: URL(string: "http://100.1.2.4:3773")!, environment: "env-pc", account: "pc")],
                     "a remote server needs an http address, its environment and a Keychain account")
        let pc = T3Server(origin: URL(string: "http://100.1.2.4:3773")!, environment: "env-pc", account: "pc")
        let mini = T3Server(origin: URL(string: "http://100.1.2.6:3773")!, environment: "env-mini", account: "mini")
        let store = T3RemoteStore()
        let start = Date(timeIntervalSince1970: 1_000)
        store.record([T3PendingRequest(id: "r1", thread: "t1", kind: "command", title: "PC", url: nil, server: pc)],
                     from: pc, at: start)
        store.record([T3PendingRequest(id: "r2", thread: "t2", kind: "command", title: "Mini", url: nil, server: mini)],
                     from: mini, at: start.addingTimeInterval(20))
        suite.expect(store.current(servers: [pc, mini, pc], now: start.addingTimeInterval(25)).map(\.id) == ["r1", "r2"],
                     "a server read recently keeps its rows, in the order the servers are set up")
        suite.expect(store.current(servers: [pc, mini], now: start.addingTimeInterval(T3RemoteStore.staleAfter)).map(\.id) == ["r2"],
                     "a server unread for half a minute loses its rows: they cannot be answered")
        suite.expect(store.current(servers: [mini], now: start.addingTimeInterval(25)).map(\.id) == ["r2"],
                     "a server no longer set up shows nothing")
        let message = T3RemoteRequests.message(id: "2", tag: "orchestration.getTurnItem", payload: ["threadId": "t1"])
        let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any]
        suite.expect(object?["id"] as? String == "2" && object?["tag"] as? String == "orchestration.getTurnItem"
                     && (object?["payload"] as? [String: Any])?["threadId"] as? String == "t1",
                     "a remote read is an RPC request of its own")
    }

    private static func responder(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t3-responder-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        suite.expect(T3RequestResponder.serverBase(userData: folder, localHosts: ["100.1.2.3"]) == nil,
                     "no server file reads as T3 not running")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? #"{"origin":"http://100.1.2.3:3773","port":3773}"#
            .write(to: folder.appendingPathComponent("server-runtime.json"), atomically: true, encoding: .utf8)
        let base = T3RequestResponder.serverBase(userData: folder, localHosts: ["100.1.2.3"])
        suite.expect(base?.absoluteString == "http://100.1.2.3:3773", "the server address comes from its runtime file")
        suite.expect(T3RequestResponder.serverBase(userData: folder, localHosts: ["localhost", "127.0.0.1"]) == nil,
                     "an address that is not this Mac's gets no token")
        suite.expect(T3RequestResponder.localHosts().isSuperset(of: ["localhost", "127.0.0.1"]),
                     "this Mac's addresses include the loopback")
        suite.expect(base.flatMap { T3RequestResponder.socketURL(base: $0, ticket: "t+1") }?.absoluteString
                     == "ws://100.1.2.3:3773/ws?wsTicket=t%2B1&orchestrationProtocol=2",
                     "the socket carries the ticket and protocol 2")
        let message = T3RequestResponder.commandMessage(thread: "thread:a", request: "r1", decision: .accept, commandID: "c1")
        let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any]
        let payload = object?["payload"] as? [String: Any]
        suite.expect(object?["tag"] as? String == "orchestration.dispatchCommand"
                     && payload?["type"] as? String == "runtime-request.respond"
                     && payload?["threadId"] as? String == "thread:a" && payload?["requestId"] as? String == "r1"
                     && payload?["decision"] as? String == "accept" && payload?["commandId"] as? String == "c1",
                     "the decision goes as T3's runtime-request.respond command")
        let answers = T3RequestResponder.commandMessage(thread: "thread:a", request: "r2",
                                                        reply: .answers(["q1": "Paris", "q2": ["May", "June"]]), commandID: "c2")
        let answered = ((try? JSONSerialization.jsonObject(with: Data(answers.utf8))) as? [String: Any])?["payload"] as? [String: Any]
        let sent = answered?["answers"] as? [String: Any]
        suite.expect(answered?["decision"] == nil && sent?["q1"] as? String == "Paris"
                     && sent?["q2"] as? [String] == ["May", "June"],
                     "answers go as T3's answers, one label or several, with no decision")
        let success = #"{"_tag":"Exit","requestId":"1","exit":{"_tag":"Success","value":{"sequence":4}}}"#
        let refused = #"{"_tag":"Exit","requestId":"1","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Failed","detail":"Runtime request r1 was not found."}}]}}"#
        suite.expect(T3RequestResponder.isReply(success) && !T3RequestResponder.isReply(#"{"_tag":"Chunk","requestId":"1"}"#)
                     && !T3RequestResponder.isReply(#"{"_tag":"Exit","requestId":"2"}"#),
                     "only the exit of our own request ends the wait")
        suite.expect(T3RequestResponder.failure(inReply: success) == nil, "an accepted decision reads as done")
        suite.expect(T3RequestResponder.failure(inReply: refused) == "Runtime request r1 was not found.",
                     "a refusal carries T3's reason")
    }

    private static func database(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t3-attention-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        suite.expect(T3ThreadLink.pendingRequests(userData: folder) == nil, "a missing T3 database reads as unknown")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "env-1\n".write(to: folder.appendingPathComponent("environment-id"), atomically: true, encoding: .utf8)
        var db: OpaquePointer?
        // The writer stays open, as T3 does, so the reader meets a live WAL.
        defer { sqlite3_close(db) }
        sqlite3_open(folder.appendingPathComponent("statev2.sqlite").path, &db)
        let script = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE orchestration_v2_projection_runtime_requests (
              runtime_request_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, node_id TEXT NOT NULL,
              provider_turn_id TEXT, kind TEXT NOT NULL, status TEXT NOT NULL, created_at TEXT NOT NULL,
              resolved_at TEXT, payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_threads (
              thread_id TEXT PRIMARY KEY, title TEXT NOT NULL, archived_at TEXT, deleted_at TEXT);
            CREATE TABLE orchestration_v2_projection_turn_items (
              turn_item_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, node_id TEXT, type TEXT NOT NULL,
              payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_provider_threads (
              thread_id TEXT, updated_at TEXT, payload_json TEXT);
            INSERT INTO orchestration_v2_projection_threads VALUES
              ('thread:a', 'Fix login', NULL, NULL), ('thread:b', 'Plan trip', NULL, NULL),
              ('thread:gone', 'Deleted', NULL, '2026-12-29'), ('thread:old', 'Archived', '2026-12-29', NULL);
            INSERT INTO orchestration_v2_projection_runtime_requests VALUES
              ('r2', 'thread:b', 'n2', NULL, 'user_input', 'pending', '2026-12-29T10:00:02Z', NULL, '{}'),
              ('r1', 'thread:a', 'n1', NULL, 'command', 'pending', '2026-12-29T10:00:01Z', NULL, '{}'),
              ('r6', 'thread:a', 'n6', NULL, 'command', 'pending', '2026-12-29T10:00:05Z', NULL, '{}'),
              ('r3', 'thread:a', 'n', NULL, 'command', 'resolved', '2026-12-29T10:00:00Z', NULL, '{}'),
              ('r4', 'thread:gone', 'n', NULL, 'command', 'pending', '2026-12-29T10:00:03Z', NULL, '{}'),
              ('r5', 'thread:old', 'n', NULL, 'file-change', 'pending', '2026-12-29T10:00:04Z', NULL, '{}');
            INSERT INTO orchestration_v2_projection_turn_items VALUES
              ('i0', 'thread:a', 'n1', 'command_execution', '{"input":"npm test"}'),
              ('i1a', 'thread:a', 'n1', 'approval_request', '{"requestId":"r-old","prompt":"rm -rf build"}'),
              ('i1', 'thread:a', 'n1', 'approval_request', '{"requestId":"r1","prompt":"npm test"}'),
              ('i2', 'thread:b', 'n2', 'user_input_request',
               '{"requestId":"r2","questions":[{"id":"q1","question":"Which city?","header":"City","options":[{"label":"Paris","description":"France"},{"label":"Rome"}]},{"question":"Which month?","multiSelect":true,"options":[{"label":"May"},{"label":"June"}]}]}'),
              ('i6', 'thread:a', 'n6', 'approval_request', '{"requestId":"r6","prompt":"ls\\u0000; rm -rf ~"}'),
              ('i3', 'thread:a', 'n', 'approval_request', 'not json');
            INSERT INTO orchestration_v2_projection_provider_threads VALUES
              ('thread:a', '1', '{"nativeThreadRef":{"nativeId":"3a34f7f6-d213-44f2-aff1-1b807e326d49"}}');
            """
        suite.expect(sqlite3_exec(db, script, nil, nil, nil) == SQLITE_OK, "the T3 fixture database is written")
        let pending = T3ThreadLink.pendingRequests(userData: folder)
        suite.expect(pending?.map(\.id) == ["r1", "r2", "r6"], "only live threads' pending requests are read, oldest first")
        suite.expect(pending?.last?.detail == "ls␀; rm -rf ~", "a NUL in a command does not hide the rest of it")
        suite.expect(pending?.first == T3PendingRequest(id: "r1", thread: "thread:a", kind: "command", title: "Fix login",
                                                        url: URL(string: "t3code://threads/env-1/thread%3Aa"),
                                                        detail: "npm test"),
                     "a pending request carries its thread's title, link and its own command, not another request's")
        suite.expect(pending?.first { $0.id == "r2" }?.detail == "Which city?\nWhich month?", "a pending question carries every question")
        let questions = pending?.first { $0.id == "r2" }?.questions ?? []
        suite.expect(questions.map(\.id) == ["q1", "Which month?"] && questions.first?.header == "City"
                     && questions.first?.options == [.init(label: "Paris", description: "France"), .init(label: "Rome")]
                     && questions.map(\.multiSelect) == [false, true],
                     "a question carries its choices; one without an id is keyed by its text")
        suite.expect(pending?.first { $0.id == "r1" }?.questions.isEmpty == true, "an approval has no questions")
        let thread = T3ThreadLink.thread(forSessionLog: "/tmp/3a34f7f6-d213-44f2-aff1-1b807e326d49.jsonl", userData: folder)
        suite.expect(thread?.id == "thread:a" && thread?.title == "Fix login"
                     && thread?.url?.absoluteString == "t3code://threads/env-1/thread%3Aa",
                     "a finished session's log leads to its thread")
    }

    private static func list(_ suite: TestSuite) {
        func request(_ id: String, _ thread: String, kind: String = "command") -> T3PendingRequest {
            T3PendingRequest(id: id, thread: thread, kind: kind, title: thread, url: nil)
        }
        let attention = NotchAttention()
        _ = attention.update([request("r1", "a")])
        suite.expect(attention.shown.map(\.request) == ["r1"], "a waiting request is shown in full")
        attention.putAside(attention.shown)
        _ = attention.update([request("r1", "a")])
        suite.expect(attention.shown.isEmpty, "a request put aside stays aside while it waits")
        _ = attention.update([request("r2", "a")])
        suite.expect(attention.shown.map(\.request) == ["r2"] && attention.setAside.isEmpty,
                     "the thread's next request shows again, and resolved ones are forgotten")
        let start = Date(timeIntervalSince1970: 1_000_000)
        var list = NotchAttentionList()
        list.finish(id: "a", title: "a", url: nil, now: start)
        let new = list.sync([request("r1", "a"), request("r2", "a"), request("r3", "b", kind: "user_input")])
        suite.expect(list.items.map(\.id) == ["a", "b"] && list.items.map(\.kind) == [.approval, .question],
                     "one row per thread, and a request replaces the thread's finished row")
        suite.expect(list.requests.map(\.rowID) == ["r1", "r2", "r3"], "in full, a thread's second request shows too")
        suite.expect(new.count == 3 && list.sync([request("r1", "a")]).isEmpty, "a request is new only once")
        list.finish(id: "a", title: "a", url: nil, now: start)
        suite.expect(list.items.map(\.kind) == [.approval], "a waiting thread does not also read as finished")
        list.expire(now: start.addingTimeInterval(3600))
        suite.expect(list.items.map(\.id) == ["a"], "a request stays however long it waits")
        _ = list.sync([])
        suite.expect(list.items.isEmpty, "a resolved request leaves")
        list.finish(id: "c", title: "c", url: nil, now: start)
        list.finish(id: "d", title: "d", url: nil, now: start.addingTimeInterval(60))
        list.finish(id: "c", title: "c", url: nil, now: start.addingTimeInterval(60))
        suite.expect(list.items.map(\.id) == ["c", "d"], "finished rows are one per thread, newest first")
        list.expire(now: start.addingTimeInterval(179))
        suite.expect(list.items.count == 2, "a finished row lasts two minutes")
        list.expire(now: start.addingTimeInterval(180))
        suite.expect(list.items.isEmpty, "then it leaves")
    }

    private static func opening(_ suite: TestSuite) {
        func opening(allowed: Bool = true, expanded: Bool = false, agents: Bool = false,
                     busy: Bool = false) -> NotchAttentionOpening {
            .of(allowed: allowed, expanded: expanded, showsAgentsPage: agents, busy: busy)
        }
        suite.expect(opening() == .open, "a resting island opens")
        suite.expect(opening(expanded: true) == .notice, "another page in use is not taken over")
        suite.expect(opening(expanded: true, agents: true) == .alreadyShown, "the AI page already shows it")
        suite.expect(opening(allowed: false) == .notice && opening(busy: true) == .notice,
                     "turned off or busy, only the notice shows")
        func closes(expanded: Bool = true, agents: Bool = true, pinned: Bool = false, inside: Bool = false) -> Bool {
            NotchAttentionOpening.closesUnattended(expanded: expanded, showsAgentsPage: agents,
                                                   pinned: pinned, pointerInside: inside)
        }
        suite.expect(closes(), "an unvisited island closes")
        suite.expect(!closes(expanded: false) && !closes(agents: false) && !closes(pinned: true) && !closes(inside: true),
                     "a closed, repurposed, pinned or visited island is left alone")
    }

    private static func finishedLogs(_ suite: TestSuite) {
        let store = AgentUsageStore()
        store.reportsTransitions = true
        let now = Date()
        let events = store.apply([.turnBegan(now.addingTimeInterval(-33)), .turnEnded(now, completed: true, duration: 33)],
                                 file: "/tmp/attention.jsonl", provider: .claude, tracksTurns: true, modified: now, now: now)
        suite.expect(events.count == 1 && events.first.flatMap(AgentFinishedLogs.file) == "/tmp/attention.jsonl",
                     "a finished turn remembers its log")
    }
}
