import ActivityKit
import Foundation
import GoSkiKit
import UIKit

/// Keeps the ride on the Lock Screen up to date. Turned off per app in the Settings app, like any Live Activity.
@MainActor
final class LockScreenRide {
    private var activity: Activity<RideActivity>?
    private var lastUpdate = Date.distantPast
    /// What the rider swiped away stays away for the rest of that ride.
    private var isDismissed = false

    /// nil when there's no ride, which also clears one left behind by a crash.
    func show(_ live: LiveSnapshot?, units: UnitSystem, isWatch: Bool) {
        guard let live else {
            isDismissed = false
            activity = nil
            guard !Activity<RideActivity>.activities.isEmpty else { return }
            Task { for old in Activity<RideActivity>.activities { await old.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        // The phone redraws it every time, so not for every reading.
        guard Date.now.timeIntervalSince(lastUpdate) >= 1.9 else { return }
        let content = ActivityContent(state: RideActivity.ContentState(live, at: .now), staleDate: .now.addingTimeInterval(45))
        if let activity {
            switch activity.activityState {
            case .active, .stale:
                lastUpdate = .now
                Task { await activity.update(content) }
            case .dismissed: isDismissed = true; self.activity = nil
            default: self.activity = nil
            }
            return
        }
        // iOS only lets one start while the app is open.
        guard !isDismissed, UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        lastUpdate = .now
        let old = Activity<RideActivity>.activities
        Task { for left in old { await left.end(nil, dismissalPolicy: .immediate) } }
        activity = try? Activity.request(attributes: RideActivity(units: units, isWatch: isWatch), content: content)
    }
}
