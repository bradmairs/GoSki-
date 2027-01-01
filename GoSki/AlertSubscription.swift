import SwiftUI
import UIKit
import UserNotifications

/// Lets this phone be notified when someone in the ride group needs help.
struct AlertSubscriptionToggle: View {
    @Environment(AppModel.self) private var model
    @AppStorage("groupAlerts") private var isOn = false
    @State private var isWorking = false

    var body: some View {
        Button {
            isWorking = true
            Task {
                await turnOn()
                isWorking = false
            }
        } label: {
            Label {
                Text(isOn ? "You'll be notified if a mate needs help" : isWorking ? "Turning on…" : "Notify me if a mate needs help")
                if !isOn { Text("When someone falls and doesn't respond").font(.caption).foregroundStyle(.secondary) }
            } icon: {
                Image(systemName: isOn ? "bell.badge.fill" : "bell")
            }
        }
        .disabled(isOn || isWorking)
    }

    private func turnOn() async {
        let isAllowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard isAllowed else {
            model.errorMessage = "Notifications are off for PWC Tracker. Turn them on in Settings › Notifications."
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
        isOn = await model.group.subscribeToAlerts()
        if !isOn { model.errorMessage = "Alerts couldn't be turned on. \(model.group.problem ?? "")" }
    }
}
