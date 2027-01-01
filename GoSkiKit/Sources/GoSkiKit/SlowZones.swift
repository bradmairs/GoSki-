import Foundation

/// A circle on the water with its own speed limit.
public struct SlowZone: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var center: Coordinate
    /// Metres.
    public var radius: Double
    /// m/s.
    public var limit: Double

    public init(name: String, center: Coordinate, radius: Double, limit: Double) {
        self.name = name
        self.center = center
        self.radius = radius
        self.limit = limit
    }

    public func contains(_ place: Coordinate) -> Bool { center.distance(to: place) <= radius }
}

/// Nags every few seconds for as long as the rider is over a zone's limit, unlike the one-off alerts.
/// Hovering around the limit or along the zone's edge doesn't make it nag more often.
struct SlowZoneMonitor {
    static let repeatInterval = 8.0
    private var last: (time: Date, zone: UUID)?

    /// `zone` is the strictest zone here; `warn` is true when it's time to buzz.
    mutating func ingest(time: Date, place: Coordinate, speed: Double, zones: [SlowZone]) -> (zone: SlowZone?, warn: Bool) {
        guard let zone = zones.filter({ $0.contains(place) }).min(by: { $0.limit < $1.limit }) else { return (nil, false) }
        guard speed > zone.limit else { return (zone, false) }
        if let last, last.zone == zone.id, time.timeIntervalSince(last.time) < Self.repeatInterval { return (zone, false) }
        last = (time, zone.id)
        return (zone, true)
    }
}
