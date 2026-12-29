// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// With the split on and more than one display, the built-in display's island
/// shows only AI Agents and every other display's island shows everything else.
enum NotchAgentScope: Equatable {
    case all, agentsOnly, noAgents

    /// The display the island is on now; the service keeps it current.
    static var islandDisplay: CGDirectDisplayID?
    static var island: NotchAgentScope { of(islandDisplay) }
    /// The service's pick for a display whose scope differs from the island's.
    static var otherActivity: ((CGDirectDisplayID) -> NotchCompactActivity?)?

    /// A closed copy shows the island's activity unless its display is scoped differently.
    static func activity(on id: CGDirectDisplayID, island activity: NotchCompactActivity?) -> NotchCompactActivity? {
        guard of(id) != island, let otherActivity else { return activity }
        return otherActivity(id)
    }

    /// The split needs its preference, the island on every display, the AI
    /// Agents page, and a built-in display among two or more; otherwise
    /// nothing is filtered, so no display loses its content.
    static func of(_ id: CGDirectDisplayID?, defaults: UserDefaults = .standard,
                   displays: @autoclosure () -> [CGDirectDisplayID] = ActiveDisplays.current(),
                   isBuiltIn: (CGDirectDisplayID) -> Bool = { CGDisplayIsBuiltin($0) != 0 },
                   showsAgentsPage: (UserDefaults) -> Bool = { NotchSupport.modules(in: $0).contains(.agents) }) -> NotchAgentScope {
        guard let id, defaults.bool(forKey: DefaultsKey.notchSplitAgents),
              defaults.string(forKey: DefaultsKey.notchDisplay) == NotchDisplay.all.rawValue,
              showsAgentsPage(defaults) else { return .all }
        let active = displays()
        guard active.count > 1, active.contains(where: isBuiltIn) else { return .all }
        return isBuiltIn(id) ? .agentsOnly : .noAgents
    }

    func filter(_ activities: [NotchCompactActivity]) -> [NotchCompactActivity] {
        switch self {
        case .all: activities
        case .agentsOnly: activities.filter { $0 == .agents }
        case .noAgents: activities.filter { $0 != .agents }
        }
    }

    /// Pages keep their full list when the scope would leave none.
    func filter(_ modules: [NotchModule]) -> [NotchModule] {
        let kept: [NotchModule] = switch self {
        case .all: modules
        case .agentsOnly: modules.filter { $0 == .agents }
        case .noAgents: modules.filter { $0 != .agents }
        }
        return kept.isEmpty ? modules : kept
    }
}

/// The active displays, read without AppKit.
enum ActiveDisplays {
    static func current() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }
}
