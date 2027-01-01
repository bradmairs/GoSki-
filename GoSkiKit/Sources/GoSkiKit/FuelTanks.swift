import Foundation

/// Fuel in each ski's tank, 0...1, by ski ID. Full if not listed.
public struct FuelTanks: Equatable, Sendable {
    public var levels: [String: Double]
    /// When the rider last set each tank's level by hand.
    public var setAt: [String: Date]

    public init(levels: [String: Double] = [:], setAt: [String: Date] = [:]) {
        self.levels = levels
        self.setAt = setAt
    }

    public func level(of ski: UUID) -> Double { levels[ski.uuidString] ?? 1 }

    public mutating func set(_ level: Double, for ski: UUID, at time: Date) {
        levels[ski.uuidString] = level
        setAt[ski.uuidString] = time
    }

    /// Takes litres out, or puts them back if negative.
    public mutating func use(_ litres: Double, from ski: Ski) {
        guard ski.craft.tankCapacity > 0 else { return }
        levels[ski.id.uuidString] = min(1, max(0, level(of: ski.id) - litres / ski.craft.tankCapacity))
    }

    /// Takes a saved ride's fuel from the ski it turned out to be on, and gives it back to the other.
    /// A level set by hand since the ride is what's really in the tank, so that one stays.
    public mutating func move(_ ride: RideSummary, from old: Ski, to new: Ski) {
        if (setAt[old.id.uuidString] ?? .distantPast) < ride.end { use(-ride.fuelUsed, from: old) }
        if (setAt[new.id.uuidString] ?? .distantPast) < ride.end { use(ride.fuelUsed, from: new) }
    }
}
