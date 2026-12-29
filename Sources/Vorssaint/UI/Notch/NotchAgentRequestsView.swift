// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// What T3 Code is waiting for, in full: each thread's command, file or
/// question, with a way into the thread to answer it there.
struct NotchAgentRequestsView: View {
    let items: [NotchAttentionItem]
    let showCards: () -> Void

    var body: some View {
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 8) {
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
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(items) { request($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    private func request(_ item: NotchAttentionItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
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
                if let url = item.url { openButton(url).fixedSize() }
            }
            if !item.detail.isEmpty {
                Text(item.detail)
                    .font(.system(size: 11, design: item.kind == .question ? .default : .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(5)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func openButton(_ url: URL) -> some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 3) {
                Text("Answer in T3")
                Image(systemName: "arrow.up.forward")
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.orange.opacity(0.85), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Open this thread in T3 Code to approve or answer")
        .accessibilityLabel("Answer in T3 Code")
    }
}
