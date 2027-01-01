import Foundation

/// A ride as it was last written to disk, with what's needed to carry on recording it.
public struct Checkpoint: Codable, Sendable {
    /// What the recording keeps besides the ride itself.
    public struct Progress: Codable, Sendable {
        var startingFuel: Double
        var heartRateWeighted: Double
        var heartRateSeconds: TimeInterval
        var roughnessSum: Double
        var roughnessCount: Int
        var overboard: Waypoint?
        var segment: Int
        public internal(set) var isPaused: Bool
        var isAutoPaused: Bool
        public var hasFallen: Bool { overboard?.kind == .possibleFall }
        /// Times in a row it was carried on without getting as far as another checkpoint.
        public var attempts = 0
    }

    public var ride: Ride
    /// nil once the rider has ended the ride: it only waits to be saved.
    public var progress: Progress?

    public init(finished ride: Ride) { self.ride = ride }

    init(ride: Ride, progress: Progress) {
        self.ride = ride
        self.progress = progress
    }

    /// A gap up to this long is part of the ride. Anything longer counts as a pause.
    public static let bridgedGap = 5 * 60.0
    static let longestGap = 6 * 3600.0
    static let maxAttempts = 2

    /// Whether it makes sense to carry on. Not if that keeps failing: the ride itself could be what stops the app.
    public func canResume(at now: Date) -> Bool {
        guard let progress, progress.attempts < Self.maxAttempts else { return false }
        return (-5...Self.longestGap).contains(now.timeIntervalSince(ride.summary.end))
    }
}
