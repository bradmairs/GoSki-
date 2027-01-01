import Foundation

/// Notices when the rider has stopped for a while, and when they're off again. Only readings with a GPS fix count:
/// a wrist under water says nothing about the ski.
struct AutoPauser {
    /// Waiting at a buoy or swapping riders shouldn't stop the clock.
    static let patience = 30.0
    /// Faster than a ski drifts in wind and current.
    static let startSpeed = 2.0
    /// Readings in a row needed to go on, so one stray position isn't a start.
    static let startReadings = 2
    static let maxGap = 10.0

    private var stillSince: Date?
    private var last: Date?
    private var moving = 0

    /// True once still for long enough.
    mutating func shouldPause(time: Date, speed: Double) -> Bool {
        defer { last = time }
        if let last, time.timeIntervalSince(last) > Self.maxGap { stillSince = nil }
        guard speed < RideEngine.movingSpeed else {
            stillSince = nil
            return false
        }
        guard let stillSince else {
            self.stillSince = time
            return false
        }
        return time.timeIntervalSince(stillSince) >= Self.patience
    }

    /// True once clearly under way again.
    mutating func shouldResume(speed: Double) -> Bool {
        moving = speed >= Self.startSpeed && speed <= RideEngine.maxPlausibleSpeed ? moving + 1 : 0
        return moving >= Self.startReadings
    }

    mutating func reset() { self = AutoPauser() }
}
