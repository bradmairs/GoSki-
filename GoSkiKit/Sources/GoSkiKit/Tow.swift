import Foundation

/// One pull of a wakeboarder or tube.
public struct TowRun: Codable, Hashable, Sendable {
    public var start: Date
    public var duration: TimeInterval
    public var distance: Double
    public var topSpeed: Double
    public var averageSpeed: Double { duration > 0 ? distance / duration : 0 }
}

/// A run starts when the ski gets up to towing speed and ends when it drops off the plane, as it does when a rider falls.
struct TowDetector {
    static let startSpeed = 5.0
    static let stopSpeed = 2.5
    static let stopHold = 3.0
    static let minDuration = 8.0

    private(set) var current: TowRun?
    private var slow: (since: Date, run: TowRun)?

    mutating func ingest(time: Date, speed: Double, step: Double) -> TowRun? {
        guard var run = current else {
            if speed >= Self.startSpeed { current = TowRun(start: time, duration: 0, distance: 0, topSpeed: speed) }
            return nil
        }
        run.duration = time.timeIntervalSince(run.start)
        run.distance += step
        run.topSpeed = max(run.topSpeed, speed)
        current = run
        guard speed < Self.stopSpeed else {
            slow = nil
            return nil
        }
        // The run is over as of when it slowed, not when that was confirmed.
        if slow == nil { slow = (time, run) }
        guard let slow, time.timeIntervalSince(slow.since) >= Self.stopHold else { return nil }
        return finish()
    }

    mutating func finish() -> TowRun? {
        defer {
            current = nil
            slow = nil
        }
        guard let run = slow?.run ?? current, run.duration >= Self.minDuration else { return nil }
        return run
    }
}
