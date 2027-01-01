import Foundation

/// What the watch face shows, left by the app for its complications to read.
/// watchOS redraws a complication only a few times an hour, so there's no live speed here: a clock runs by itself, a speed doesn't.
public struct RideGlance: Codable, Hashable, Sendable {
    public struct Riding: Codable, Hashable, Sendable {
        public var elapsed: TimeInterval
        public var isPaused: Bool
        public var topSpeed: Double
        public var distance: Double
        public var updated: Date
        /// When the ride would have started had it never been paused, for a clock that counts up from it.
        public var clockStart: Date { updated.addingTimeInterval(-elapsed) }
    }

    public struct Last: Codable, Hashable, Sendable {
        public var date: Date
        public var topSpeed: Double
        public var distance: Double
    }

    public var riding: Riding?
    public var last: Last?
    public var units = UnitSystem.metric

    public init() {}

    public init(live: LiveSnapshot?, rides: [RideSummary], units: UnitSystem, at now: Date) {
        self.units = units
        riding = live.map { Riding(elapsed: $0.elapsed, isPaused: $0.isPaused, topSpeed: $0.topSpeed, distance: $0.distance, updated: now) }
        last = rides.first.map { Last(date: $0.start, topSpeed: $0.topSpeed, distance: $0.distance) }
    }

    /// The app leaves a fresh one this often during a ride. Oftener would use up what watchOS allows in a day.
    public static let refreshInterval = 10 * 60.0
    /// Without news for this long the app must have stopped, and a clock still running would be wrong.
    static let expiry = 3 * refreshInterval

    /// When this stops being true, if it does.
    public var expires: Date? { riding.map { $0.updated.addingTimeInterval(Self.expiry) } }

    public func at(_ now: Date) -> RideGlance {
        guard let expires, now >= expires else { return self }
        var copy = self
        copy.riding = nil
        return copy
    }

    /// Whether it's worth redrawing the watch face for this change.
    public func needsRedraw(after old: RideGlance?) -> Bool {
        guard let old else { return true }
        guard let riding, let before = old.riding else { return old.riding != nil || riding != nil || old.last != last || old.units != units }
        return riding.isPaused != before.isPaused || old.units != units || riding.updated.timeIntervalSince(before.updated) >= Self.refreshInterval
    }
}
