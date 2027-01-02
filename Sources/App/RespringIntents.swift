// SPDX-License-Identifier: GPL-3.0-only
//
//  RespringIntents.swift
//  Shortcuts (AppIntents) & Control Widget action for refreshing SpringBoard.
//

import AppIntents
import Foundation

extension Notification.Name {
    static let samaeTriggerRespring = Notification.Name("Samae.triggerRespring")
}

enum RespringBridge {
    private static let lock = NSLock()
    private static var pending = false

    static func request() {
        lock.lock()
        pending = true
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .samaeTriggerRespring, object: nil)
        }
    }

    static func consumePending() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wasPending = pending
        pending = false
        return wasPending
    }
}

struct RefreshSpringBoardIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh SpringBoard"
    static var description = IntentDescription("Reload the home screen to apply system changes")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        RespringBridge.request()
        return .result()
    }
}


#if !WIDGET_EXTENSION
struct SamaeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RefreshSpringBoardIntent(),
            phrases: [
                "Refresh SpringBoard in \(.applicationName)",
                "Respring with \(.applicationName)"
            ],
            shortTitle: "Refresh SpringBoard",
            systemImageName: "arrow.triangle.2.circlepath"
        )
    }
}
#endif
