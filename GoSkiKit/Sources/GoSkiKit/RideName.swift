import Foundation

/// Names a ride after the part of day and, once it's known, the place: "Morning ride, Glenelg".
public enum RideName {
    static func partOfDay(_ date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 4..<8: "Dawn ride"
        case 8..<12: "Morning ride"
        case 12..<17: "Afternoon ride"
        case 17..<21: "Evening ride"
        default: "Night ride"
        }
    }

    static let automatic: Set = ["Dawn ride", "Morning ride", "Afternoon ride", "Evening ride", "Night ride"]

    /// The best-known name for a launch spot. A lake or river says more than the town beside it.
    public static func place(water: String?, town: String?, suburb: String?, district: String?, sea: String?, region: String?) -> String? {
        [water, town, suburb, district, sea, region].lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }
}

extension RideSummary {
    /// Still has the name it started with, though its place could be looked up.
    public var needsPlace: Bool { place == nil && outline?.start != nil && RideName.automatic.contains(title) }

    /// Adds where the ride started to its name. "" if that place has no name, so as not to ask again.
    /// Never touches a name the rider typed.
    public mutating func setPlace(_ name: String) {
        guard needsPlace else { return }
        place = name
        if !name.isEmpty { title += ", \(name)" }
    }

    /// The name without a place the app added, for sharing.
    public var titleWithoutPlace: String {
        guard let place, !place.isEmpty, title.hasSuffix(", \(place)") else { return title }
        let rest = String(title.dropLast(place.count + 2))
        return RideName.automatic.contains(rest) ? rest : title
    }

    /// Takes the rider's name for the ride. Left empty, it goes back to an automatic one.
    public mutating func rename(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.isEmpty else {
            title = name
            return
        }
        title = RideName.partOfDay(start)
        if let known = place {
            place = nil
            setPlace(known)
        }
    }

    /// The place found for an earlier ride from the same spot, to save asking again.
    public func knownPlace(from rides: [RideSummary]) -> String? {
        guard let start = outline?.start else { return nil }
        return rides.filter { $0.place != nil && ($0.outline?.start?.distance(to: start) ?? .infinity) < 500 }
            .min { $0.outline!.start!.distance(to: start) < $1.outline!.start!.distance(to: start) }?.place
    }
}
