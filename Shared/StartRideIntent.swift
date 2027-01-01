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

/// Gives the Action button on an Apple Watch Ultra, or Siri, a way to finish without touching a wet screen.
struct FinishRideIntent: AppIntent {
    static let title: LocalizedStringResource = "Finish Ride"
    static let description = IntentDescription("Ends the ride being recorded on this device and saves it.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let model = AppModel.shared
        if model.recorder.isActive { model.endRide() }
        model.savePendingRide()
        return .result()
    }
}

struct GoSkiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRideIntent(), phrases: ["Start a ride in \(.applicationName)", "Start \(.applicationName)"],
                    shortTitle: "Start Ride", systemImageName: "water.waves")
        AppShortcut(intent: FinishRideIntent(), phrases: ["Finish my ride in \(.applicationName)", "Finish \(.applicationName)"],
                    shortTitle: "Finish Ride", systemImageName: "flag.checkered")
    }
}
