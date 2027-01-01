import Foundation

/// Someone in the ride group who is sharing their position.
public struct Rider: Hashable, Identifiable, Sendable {
    public enum Freshness: Sendable { case live, old, gone }

    public var id: String
    public var name: String
    public var coordinate: Coordinate
    public var speed: Double
    public var updated: Date
    public var isOverboard: Bool
    /// Fell and didn't respond.
    public var needsHelp: Bool

    public init(id: String, name: String, coordinate: Coordinate, speed: Double, updated: Date, isOverboard: Bool, needsHelp: Bool = false) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.speed = speed
        self.updated = updated
        self.isOverboard = isOverboard
        self.needsHelp = needsHelp
    }

    /// Sharing ends by deleting the record, but a dead battery can't do that, so old positions expire.
    /// An overboard mark stays up longer: it's the last thing that should quietly vanish.
    public func freshness(at now: Date) -> Freshness {
        let age = now.timeIntervalSince(updated)
        if age < 90 { return .live }
        return age < (isOverboard ? 6 * 3600 : 15 * 60) ? .old : .gone
    }
}

/// Decides when a position is worth sending, to spare the battery and iCloud.
public struct SharePacer: Sendable {
    static let movingInterval = 12.0
    static let idleInterval = 45.0
    static let movedEnough = 20.0

    private var last: (time: Date, place: Coordinate, isOverboard: Bool, needsHelp: Bool)?
    private var heldUntil = Date.distantPast

    public init() {}

    public mutating func shouldSend(at time: Date, place: Coordinate, isOverboard: Bool, needsHelp: Bool = false) -> Bool {
        guard time >= heldUntil else { return false }
        if let last {
            let age = time.timeIntervalSince(last.time)
            let moved = last.place.distance(to: place) >= Self.movedEnough
            guard isOverboard != last.isOverboard || needsHelp != last.needsHelp || age >= (moved ? Self.movingInterval : Self.idleInterval) else { return false }
        }
        last = (time, place, isOverboard, needsHelp)
        return true
    }

    /// After a failure: wait, then send whatever is current.
    public mutating func retry(after seconds: TimeInterval, from time: Date) {
        last = nil
        heldUntil = time.addingTimeInterval(max(5, seconds))
    }
}
