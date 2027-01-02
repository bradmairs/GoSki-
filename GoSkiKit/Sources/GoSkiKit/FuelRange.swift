import Foundation

/// Whether the fuel left still covers the way back. Only as good as the ski's burn figures and the level set before the ride.
public enum FuelRange {
    /// Nobody rides back in a dead straight line.
    static let detour = 1.2
    /// For wind, chop and an estimate that's off.
    static let margin = 1.3
    /// Any closer and the gauge, not the distance, is what matters.
    static let nearby = 300.0

    /// Litres to get back at the pace ridden so far.
    public static func needed(metres: Double, averageSpeed: Double, craft: Craft) -> Double {
        // Neither crawling nor flat out all the way, whatever the ride has been like.
        let speed = min(max(averageSpeed, craft.maxSpeed * 0.3), craft.maxSpeed * 0.8)
        guard speed > 0 else { return 0 }
        return craft.burnPerHour(at: speed) / 3600 * metres * detour / speed
    }

    /// True when it only just covers it.
    public static func isTight(left: Double, metres: Double, averageSpeed: Double, craft: Craft) -> Bool {
        metres > nearby && left <= needed(metres: metres, averageSpeed: averageSpeed, craft: craft) * margin
    }
}
