import Foundation

/// Everything in GoSkiKit is SI (metres, seconds, m/s). This is the only place values become display units.
public enum UnitSystem: String, Codable, CaseIterable, Sendable {
    case metric, imperial, nautical

    public var name: String {
        switch self {
        case .imperial: "Miles (mph)"
        case .metric: "Kilometres (km/h)"
        case .nautical: "Nautical (knots)"
        }
    }

    public var speedLabel: String {
        switch self {
        case .imperial: "mph"
        case .metric: "km/h"
        case .nautical: "kn"
        }
    }

    public var distanceLabel: String {
        switch self {
        case .imperial: "mi"
        case .metric: "km"
        case .nautical: "nm"
        }
    }

    var metresPerDistanceUnit: Double {
        switch self {
        case .imperial: 1609.344
        case .metric: 1000
        case .nautical: 1852
        }
    }

    public func speed(_ metresPerSecond: Double) -> Double {
        metresPerSecond * 3600 / metresPerDistanceUnit
    }

    public func metresPerSecond(fromSpeed value: Double) -> Double {
        value * metresPerDistanceUnit / 3600
    }

    public func distance(_ metres: Double) -> Double {
        metres / metresPerDistanceUnit
    }

    public func metres(fromDistance value: Double) -> Double {
        value * metresPerDistanceUnit
    }

    public func speedText(_ metresPerSecond: Double) -> String {
        String(format: "%.1f %@", speed(metresPerSecond), speedLabel)
    }

    public func distanceText(_ metres: Double) -> String {
        String(format: "%.2f %@", distance(metres), distanceLabel)
    }

    public func heightText(_ metres: Double) -> String {
        self == .metric ? String(format: "%.1f m", metres) : String(format: "%.1f ft", metres * 3.28084)
    }
}

public enum Format {
    /// 2.2 g, or a dash when nothing beyond gravity's own 1 g was held.
    public static func heldG(_ g: Double) -> String { g < 1.15 ? "–" : String(format: "%.1f g", g) }

    /// 1:02.3
    public static func lap(_ seconds: TimeInterval) -> String {
        let tenths = Int((max(0, seconds.isFinite ? seconds : 0) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    /// 1:02:03, or 2:03 under an hour.
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
