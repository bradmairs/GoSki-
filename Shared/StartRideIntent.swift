import AppIntents

/// "Hey Siri, start a ride in PWC Tracker". Also available to Shortcuts and, through a shortcut, the Action button.
struct StartRideIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Ride"
    static let description = IntentDescription("Starts recording a jet ski ride on this device.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppModel.shared.startRide()
        return .result()
    }
}

struct GoSkiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRideIntent(), phrases: ["Start a ride in \(.applicationName)", "Start \(.applicationName)"],
                    shortTitle: "Start Ride", systemImageName: "water.waves")
    }
}
