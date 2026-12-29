// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The split that keeps AI Agents on the built-in display's island.
enum NotchAgentScopeTests {
    static func run(_ suite: TestSuite) {
        let defaults = UserDefaults(suiteName: "vorss.tests.agentScope")!
        defaults.removePersistentDomain(forName: "vorss.tests.agentScope")
        defer { defaults.removePersistentDomain(forName: "vorss.tests.agentScope") }
        let builtIn: (UInt32) -> Bool = { $0 == 1 }
        func scope(_ id: UInt32?, _ displays: [UInt32] = [1, 2]) -> NotchAgentScope {
            // The AI Agents feature is unavailable to tests, so the page check reads its two preferences.
            NotchAgentScope.of(id, defaults: defaults, displays: displays, isBuiltIn: builtIn, showsAgentsPage: {
                $0.bool(forKey: DefaultsKey.notchAgentsEnabled)
                    && !($0.string(forKey: DefaultsKey.notchHiddenModules) ?? "").split(separator: ",").contains("agents")
            })
        }
        defaults.set(NotchDisplay.all.rawValue, forKey: DefaultsKey.notchDisplay)
        defaults.set(true, forKey: DefaultsKey.notchAgentsEnabled)
        suite.expect(scope(1) == .all, "split off changes nothing")
        defaults.set(true, forKey: DefaultsKey.notchSplitAgents)
        suite.expect(scope(1) == .agentsOnly, "built-in display shows only agents")
        suite.expect(scope(2) == .noAgents, "other display shows the rest")
        suite.expect(scope(1, [1]) == .all, "one display keeps everything")
        suite.expect(scope(2, [2, 3]) == .all, "lid closed with two externals keeps everything")
        suite.expect(scope(nil) == .all, "unknown display keeps everything")
        defaults.set(NotchDisplay.builtIn.rawValue, forKey: DefaultsKey.notchDisplay)
        suite.expect(scope(1) == .all, "an island on one display only keeps everything")
        defaults.set(NotchDisplay.all.rawValue, forKey: DefaultsKey.notchDisplay)
        defaults.set(false, forKey: DefaultsKey.notchAgentsEnabled)
        suite.expect(scope(1) == .all, "no AI Agents page keeps everything")
        defaults.set(true, forKey: DefaultsKey.notchAgentsEnabled)
        defaults.set(NotchModule.agents.rawValue, forKey: DefaultsKey.notchHiddenModules)
        suite.expect(scope(1) == .all, "a hidden AI Agents page keeps everything")

        let activities: [NotchCompactActivity] = [.timer, .agents, .music]
        suite.expect(NotchAgentScope.agentsOnly.filter(activities) == [.agents], "agents only")
        suite.expect(NotchAgentScope.noAgents.filter(activities) == [.timer, .music], "no agents")
        suite.expect(NotchAgentScope.agentsOnly.filter([NotchCompactActivity.music]).isEmpty, "built-in rests without agents")
        let modules: [NotchModule] = [.agents, .controls]
        suite.expect(NotchAgentScope.agentsOnly.filter(modules) == [.agents], "agents page only")
        suite.expect(NotchAgentScope.noAgents.filter(modules) == [.controls], "agents page removed")
        suite.expect(NotchAgentScope.agentsOnly.filter([NotchModule.controls]) == [.controls], "pages never empty")
    }
}
