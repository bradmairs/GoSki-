import Foundation

/// How full each ski's tank is, as far as this device knows. Rides take fuel out; the rider sets the level after filling up.
public struct FuelGauge: Codable, Hashable, Sendable {
    /// 0...1 by ski ID. Full if not listed.
    private var levels: [String: Double]
    /// When the rider last set each level. Rides from before then are already in it.
    private var setAt: [String: Date] = [:]
    /// Nothing before this counts: levels from earlier versions came without a date.
    private let since: Date

    public init(levels: [String: Double] = [:], since: Date) {
        self.levels = levels
        self.since = since
    }

    public func level(of ski: UUID) -> Double { levels[ski.uuidString] ?? 1 }

    public mutating func set(_ level: Double, for ski: UUID, at time: Date) {
        levels[ski.uuidString] = min(1, max(0, level))
        setAt[ski.uuidString] = time
    }

    /// Takes out what a finished ride used.
    public mutating func burn(_ ride: RideSummary, on ski: Ski) { change(ski, by: -ride.fuelUsed) }

    /// A ride was really on another ski: its fuel goes back in one tank and comes out of the other.
    /// A tank filled since the ride is left alone.
    public mutating func move(_ ride: RideSummary, from old: Ski, to new: Ski) {
        if counts(ride, in: old) { change(old, by: ride.fuelUsed) }
        if counts(ride, in: new) { change(new, by: -ride.fuelUsed) }
    }

    private func counts(_ ride: RideSummary, in ski: Ski) -> Bool { ride.end > setAt[ski.id.uuidString] ?? since }

    private mutating func change(_ ski: Ski, by litres: Double) {
        guard ski.craft.tankCapacity > 0 else { return }
        levels[ski.id.uuidString] = min(1, max(0, level(of: ski.id) + litres / ski.craft.tankCapacity))
    }
}
