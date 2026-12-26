// SPDX-License-Identifier: GPL-3.0-or-later
import AppIntents
import Foundation

/// Commands that Shortcuts (or Siri) can send to the running app.
enum CarKitCommands {
    enum Command: String { case start, pause, stop }
    static let notification = Notification.Name("TDSCarKitCommand")
    /// Set when a command arrives before the main screen is ready.
    static var pending: Command?
    static func request(_ command: Command) {
        pending = command
        NotificationCenter.default.post(name: notification, object: command.rawValue)
    }
}

struct StartCarKitIntent: AppIntent {
    static var title: LocalizedStringResource = "Start TDS Car Kit"
    static var description = IntentDescription("On iPad, starts the CarPlay display. On iPhone, connects CarPlay to your iPad (reconnects if it is already connected).")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        CarKitCommands.request(.start)
        return .result()
    }
}

struct PauseCarKitIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause TDS Car Kit"
    static var description = IntentDescription("Ends CarPlay but stays ready. Run Start TDS Car Kit to resume.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        CarKitCommands.request(.pause)
        return .result()
    }
}

struct StopCarKitIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop TDS Car Kit"
    static var description = IntentDescription("Ends CarPlay and turns the connection off. Nothing restarts automatically until you start it again.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        CarKitCommands.request(.stop)
        return .result()
    }
}

struct CarKitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartCarKitIntent(), phrases: ["Start \(.applicationName)", "Connect \(.applicationName)"])
        AppShortcut(intent: PauseCarKitIntent(), phrases: ["Pause \(.applicationName)"])
        AppShortcut(intent: StopCarKitIntent(), phrases: ["Stop \(.applicationName)"])
    }
}
