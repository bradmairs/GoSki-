import Foundation

/// A place worth finding again: a ramp, a fuel stop, or something to stay clear of.
public struct Spot: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case ramp, fuel, sandbar, hazard, other

        /// One from a later version is still a spot.
        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }

        public var name: String {
            switch self {
            case .ramp: "Ramp"
            case .fuel: "Fuel"
            case .sandbar: "Sandbar"
            case .hazard: "Hazard"
            case .other: "Spot"
            }
        }

        public var symbol: String {
            switch self {
            case .ramp: "road.lanes"
            case .fuel: "fuelpump.fill"
            case .sandbar: "beach.umbrella.fill"
            case .hazard: "exclamationmark.triangle.fill"
            case .other: "mappin"
            }
        }
    }

    public var id = UUID()
    /// "" goes by its kind.
    public var name = ""
    public var kind: Kind
    public var place: Coordinate

    public init(kind: Kind, place: Coordinate, name: String = "") {
        self.kind = kind
        self.place = place
        self.name = name
    }

    public var title: String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? kind.name : typed
    }
}

extension RideSettings {
    /// Like a zone: one that's gone reads as blank and ignores changes.
    public subscript(spot id: UUID) -> Spot {
        get { spots.first { $0.id == id } ?? Spot(kind: .other, place: Coordinate(latitude: 0, longitude: 0)) }
        set { if let index = spots.firstIndex(where: { $0.id == id }) { spots[index] = newValue } }
    }

    /// Nearest first, or by name without a position.
    public func spots(from place: Coordinate?) -> [Spot] {
        guard let place else { return spots.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
        return spots.map { ($0, $0.place.distance(to: place)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }
}
