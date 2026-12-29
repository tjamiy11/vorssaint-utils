// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// What T3 Code is waiting for, in full: each thread's command, file or
/// question, with a way into the thread to answer it there.
struct NotchAgentRequestsView: View {
    let items: [NotchAttentionItem]
    /// The page's width, which sets where the request's text wraps.
    let width: CGFloat
    let showCards: () -> Void
    /// Requests whose answer is on its way to T3, and the last failure per request.
    @State private var sending: Set<String> = []
    @State private var failures: [String: String] = [:]

    var body: some View {
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: NotchRequestLayout.headerGap) {
                NotchAgentCardHeader(title: "Needs you", symbol: "hand.raised.fill", tint: .orange) {
                    Button(action: showCards) {
                        Text("All cards")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.1), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Back to the usual cards until something new comes in")
                }
                .frame(height: NotchRequestLayout.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: NotchRequestLayout.itemGap) {
                        ForEach(items, id: \.rowID) { request($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    private func request(_ item: NotchAttentionItem) -> some View {
        let lines = NotchRequestLayout.detailLines(item.detail, width: width)
        return VStack(alignment: .leading, spacing: NotchRequestLayout.rowGap) {
            HStack(spacing: 6) {
                Text(item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(item.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                    .fixedSize()
                Spacer(minLength: 4)
                if let url = item.url { openButton(url, primary: !item.decides).fixedSize() }
            }
            .frame(height: NotchRequestLayout.titleRow)
            if lines > 0 {
                Text(item.detail)
                    .font(.system(size: 11, design: item.kind == .question ? .default : .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                    // Never cut short: what is approved is read in full, and the page scrolls.
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(lines) * NotchRequestLayout.detailLine,
                           alignment: .topLeading)
                    .padding(.horizontal, NotchRequestLayout.detailSideInset)
                    .padding(.vertical, NotchRequestLayout.detailInset)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            if item.decides, let request = item.request {
                decisionRow(thread: item.id, request: request)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Approve and Decline, sent straight to T3; the row leaves once T3 has it.
    private func decisionRow(thread: String, request: String) -> some View {
        let busy = sending.contains(request)
        return HStack(spacing: 6) {
            if let failure = failures[request] {
                Text(failure)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.red.opacity(0.9))
                    .lineLimit(2)
                    .help(failure)
            } else if busy {
                ProgressView().controlSize(.mini)
            }
            Spacer(minLength: 4)
            decisionButton("Decline", fill: .white.opacity(0.14), busy: busy) {
                decide(thread: thread, request: request, .decline)
            }
            decisionButton("Approve", fill: .green.opacity(0.8), busy: busy) {
                decide(thread: thread, request: request, .accept)
            }
        }
        .frame(height: NotchRequestLayout.buttons)
    }

    private func decisionButton(_ title: String, fill: Color, busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(fill, in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy ? 0.5 : 1)
        .fixedSize()
    }

    private func decide(thread: String, request: String, _ decision: T3RequestResponder.Decision) {
        // One answer per request: the buttons stay off until T3's next poll
        // takes the row away, and come back only if sending failed.
        guard sending.insert(request).inserted else { return }
        failures[request] = nil
        Task { @MainActor in
            let failure = await T3RequestResponder.respond(thread: thread, request: request, decision: decision)
            guard let failure else { return }
            sending.remove(request)
            failures[request] = failure
        }
    }

    private func openButton(_ url: URL, primary: Bool) -> some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 3) {
                Text(primary ? "Answer in T3" : "Open in T3")
                Image(systemName: "arrow.up.forward")
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(primary ? Color.orange.opacity(0.85) : .white.opacity(0.14), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Open this thread in T3 Code to approve or answer")
        .accessibilityLabel("Answer in T3 Code")
    }
}
