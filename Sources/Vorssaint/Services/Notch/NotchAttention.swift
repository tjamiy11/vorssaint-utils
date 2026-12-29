// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation

/// One thing the "Needs you" section names.
struct NotchAttentionItem: Identifiable, Equatable {
    enum Kind: Equatable { case approval, question, finished }

    /// The T3 thread, or the session log when T3 did not start it.
    let id: String
    let kind: Kind
    let title: String
    let url: URL?
    var expires: Date?
    /// The request's command, file or question; empty for a finished turn.
    var detail = ""
    /// T3's id for the request shown; nil for a finished turn.
    var request: String?
    /// A question's parts and choices.
    var questions: [T3Question] = []
    /// Where the request is answered; nil for this Mac's T3.
    var server: T3Server?

    var waits: Bool { kind != .finished }
    /// One per request, where `id` is one per thread.
    var rowID: String { request ?? id }
    /// A question whose every part offers choices is answered in place.
    var answersHere: Bool {
        kind == .question && request != nil && !questions.isEmpty && questions.allSatisfy { !$0.options.isEmpty }
    }

    /// Approve and Decline show only beside the command they answer.
    var decides: Bool {
        kind == .approval && request != nil && !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var label: String {
        switch kind {
        case .approval: "Approval"
        case .question: "Question"
        case .finished: "Finished"
        }
    }
}

/// One row per thread in the compact list, and every pending request in full.
/// A pending request stays until T3 resolves it, and a finished turn for two minutes.
struct NotchAttentionList: Equatable {
    static let finishedLifetime: TimeInterval = 120

    private var waiting: [NotchAttentionItem] = []
    private var done: [NotchAttentionItem] = []
    private var seen: Set<String> = []

    /// One row per thread: requests first, then finished turns, newest first.
    var items: [NotchAttentionItem] {
        var threads: Set<String> = []
        return waiting.filter { threads.insert($0.id).inserted } + done
    }

    /// Every pending request, oldest first, a thread's second one included.
    var requests: [NotchAttentionItem] { waiting }

    /// Takes T3's pending requests and returns the rows of those not seen before.
    mutating func sync(_ requests: [T3PendingRequest]) -> [NotchAttentionItem] {
        var rows: [NotchAttentionItem] = []
        var new: [NotchAttentionItem] = []
        for request in requests {
            let row = NotchAttentionItem(id: request.thread, kind: request.kind == "user_input" ? .question : .approval,
                                         title: request.title, url: request.url, detail: request.detail,
                                         request: request.id, questions: request.questions, server: request.server)
            rows.append(row)
            if !seen.contains(request.id) { new.append(row) }
        }
        waiting = rows
        seen = Set(requests.map(\.id))
        done.removeAll { item in rows.contains { $0.id == item.id } }
        return new
    }

    mutating func finish(id: String, title: String, url: URL?, now: Date) {
        guard !waiting.contains(where: { $0.id == id }) else { return }
        done.removeAll { $0.id == id }
        done.insert(NotchAttentionItem(id: id, kind: .finished, title: title, url: url,
                                       expires: now.addingTimeInterval(Self.finishedLifetime)), at: 0)
    }

    mutating func expire(now: Date) {
        done.removeAll { ($0.expires ?? now) <= now }
    }
}

/// What the island does when something needs the person.
enum NotchAttentionOpening: Equatable {
    case open, alreadyShown, notice

    /// An island in use is left alone, and says so with a notice instead.
    static func of(allowed: Bool, expanded: Bool, showsAgentsPage: Bool, busy: Bool) -> NotchAttentionOpening {
        guard allowed else { return .notice }
        if expanded { return showsAgentsPage ? .alreadyShown : .notice }
        return busy ? .notice : .open
    }

    /// An island that opened by itself closes again if the pointer never came.
    static let unattendedDelay: TimeInterval = 8

    static func closesUnattended(expanded: Bool, showsAgentsPage: Bool, pinned: Bool, pointerInside: Bool) -> Bool {
        expanded && showsAgentsPage && !pinned && !pointerInside
    }
}

/// The "Needs you" rows. Main thread; the T3 database is polled on its own queue.
final class NotchAttention: ObservableObject {
    static let shared = NotchAttention()

    @Published private(set) var list = NotchAttentionList()
    /// Requests the person put aside for the usual cards, until T3 resolves them.
    @Published private(set) var setAside: Set<String> = []

    /// The requests still to show in full.
    var shown: [NotchAttentionItem] {
        list.requests.filter { !setAside.contains($0.rowID) }
    }

    func putAside(_ items: [NotchAttentionItem]) {
        setAside.formUnion(items.map(\.rowID))
    }
    private let queue = DispatchQueue(label: "com.vorssaint.t3-attention", qos: .utility)

    /// Other machines' T3 requests, read in the background.
    private let remote = T3RemoteStore()
    /// This Mac's last readable list, on `queue`: one failed read must not drop its rows.
    private var lastLocal: [T3PendingRequest]?

    /// T3's pending requests every two seconds, this Mac's and those of the
    /// servers in `notchT3Remotes`, for as long as it is subscribed.
    func requests() -> AnyPublisher<[T3PendingRequest]?, Never> {
        Timer.publish(every: 2, on: .main, in: .common).autoconnect()
            .receive(on: queue)
            .map { [self] _ in
                let local = T3ThreadLink.pendingRequests()
                if let local { lastLocal = local }
                guard !T3Server.configured().isEmpty else { return local }
                remote.refresh()
                return (lastLocal ?? []) + remote.current
            }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// Returns the rows that newly need the person.
    func update(_ requests: [T3PendingRequest]?, now: Date = Date()) -> [NotchAttentionItem] {
        var next = list
        next.expire(now: now)
        let new = requests.map { next.sync($0) } ?? []
        if next != list { list = next }
        if let requests {
            let kept = setAside.intersection(requests.map(\.id))
            if kept != setAside { setAside = kept }
        }
        return new
    }

    /// Looks the turn's thread up on the poll queue, lists it, then calls `listed` on main.
    func finished(_ event: AgentUsageEvent, listed: @escaping () -> Void) {
        guard case .finished(let provider, _, _, _, let project) = event else { return }
        queue.async { [self] in
            let file = AgentFinishedLogs.file(for: event)
            let thread = file.flatMap { T3ThreadLink.thread(forSessionLog: $0) }
            DispatchQueue.main.async { [self] in
                list.finish(id: thread?.id ?? file ?? UUID().uuidString,
                            title: thread?.title ?? (project.isEmpty ? provider.displayName : project),
                            url: thread?.url, now: Date())
                listed()
            }
        }
    }
}

/// The request page's measures, shared by the view and the island's height.
enum NotchRequestLayout {
    static let verticalPadding: CGFloat = 10
    static let horizontalPadding: CGFloat = 12
    static let header: CGFloat = 16
    static let headerGap: CGFloat = 8
    static let itemGap: CGFloat = 12
    static let titleRow: CGFloat = 18
    static let rowGap: CGFloat = 6
    static let detailLine: CGFloat = 14
    static let detailInset: CGFloat = 6
    static let detailSideInset: CGFloat = 8
    static let buttons: CGFloat = 22
    static let option: CGFloat = 20
    /// A generous average width of an 11-point character, so text wraps no later than counted.
    static let characterWidth: CGFloat = 6.7

    /// Lines the request's text takes at `width`, every one: nothing is approved unseen.
    static func detailLines(_ text: String, width: CGFloat) -> Int {
        guard !text.isEmpty else { return 0 }
        let room = width - 2 * horizontalPadding - 2 * detailSideInset
        let perLine = max(1, Int(room / characterWidth))
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + perLine - 1) / perLine) }
        return lines
    }

    static func height(of item: NotchAttentionItem, width: CGFloat) -> CGFloat {
        var height = titleRow
        if item.answersHere {
            for question in item.questions {
                let text = question.header.isEmpty ? question.text : question.header + ": " + question.text
                height += rowGap + CGFloat(detailLines(text, width: width)) * detailLine
                    + CGFloat(question.options.count) * option
            }
            return height + rowGap + buttons
        }
        let lines = detailLines(item.detail, width: width)
        if lines > 0 { height += rowGap + CGFloat(lines) * detailLine + 2 * detailInset }
        if item.decides { height += rowGap + buttons }
        return height
    }

    /// The page's full height for `items`; the island caps it and the page scrolls past that.
    static func height(_ items: [NotchAttentionItem], width: CGFloat) -> CGFloat {
        guard !items.isEmpty else { return 0 }
        let rows = items.reduce(0) { $0 + height(of: $1, width: width) } + CGFloat(items.count - 1) * itemGap
        return 2 * verticalPadding + header + headerGap + rows
    }
}
