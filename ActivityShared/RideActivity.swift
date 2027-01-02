import ActivityKit
import Foundation
import GoSkiKit

/// The ride shown on the Lock Screen and in the Dynamic Island.
struct RideActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var speed: Double
        var topSpeed: Double
        var distance: Double
        /// When the clock would have started had it never stopped, so the screen can count by itself.
        var clockStart: Date
        /// Set while paused, when the clock stands still.
        var stoppedAt: TimeInterval?
        var fuelFraction: Double
        var isFuelTight: Bool
        var needsHelp: Bool

        init(_ live: LiveSnapshot, at now: Date) {
            speed = live.speed
            topSpeed = live.topSpeed
            distance = live.distance
            clockStart = now.addingTimeInterval(-live.elapsed)
            stoppedAt = live.isPaused ? live.elapsed : nil
            fuelFraction = live.fuelFraction
            isFuelTight = live.isFuelTight == true
            needsHelp = live.needsHelp == true
        }
    }

    var units: UnitSystem
    var isWatch: Bool
}
