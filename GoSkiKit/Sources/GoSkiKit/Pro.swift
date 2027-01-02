import Foundation

/// PWC Tracker Pro: what it adds, as plain rules. The purchase itself is StoreKit, in the apps.
///
/// Whatever was saved with Pro stays and keeps working without it: only adding more is locked. Nothing that keeps a rider safe is ever locked.
public enum Pro {
    /// The app sells whichever of these App Store Connect has on sale, at the price it gives, so either a one-off or a subscription works.
    public static let lifetime = "com.bradmairs.pwctracker.pro.lifetime"
    public static let yearly = "com.bradmairs.pwctracker.pro.yearly"
    public static let monthly = "com.bradmairs.pwctracker.pro.monthly"
    public static let products = [lifetime, yearly, monthly]

    /// Pro is on for everyone while the app is being tested. Version 1.0.0 is the App Store's, and ends that by itself.
    public static func isFreeForTesting(version: String) -> Bool { version.split(separator: ".").first == "0" }

    /// - Parameters:
    ///   - isOff: a tester turned Pro off to see what's locked.
    ///   - phoneSays: on the watch, what the iPhone last said. It knows of a purchase or the tester's switch first.
    public static func isUnlocked(purchased: Bool, version: String, isOff: Bool = false, phoneSays: Bool? = nil) -> Bool {
        purchased || (phoneSays ?? (isFreeForTesting(version: version) && !isOff))
    }

    /// In the order the Pro screen shows them.
    public enum Feature: String, CaseIterable, Identifiable, Sendable {
        case graphs, rideMap, allRides, bests, seasons, groups, slowZones, spots, courses, checklist, skis

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .graphs: "Ride graphs"
            case .rideMap: "Full screen ride maps"
            case .allRides: "All your rides on one map"
            case .bests: "Personal bests"
            case .seasons: "Seasons"
            case .groups: "Ride groups"
            case .slowZones: "Slow zones"
            case .spots: "Spots"
            case .courses: "Courses"
            case .checklist: "Launch checklist"
            case .skis: "More than one jet ski"
            }
        }

        public var detail: String {
            switch self {
            case .graphs: "Speed and heart rate through the whole ride. Touch any moment to read it."
            case .rideMap: "Open a ride's map, move around it, and see your speed anywhere on the route."
            case .allRides: "Everywhere you've been, on a single map."
            case .bests: "Your fastest, longest and highest, and the ride each came from."
            case .seasons: "Hours, distance and top speed for each season, month by month."
            case .groups: "See your mates on a map while you ride, and let them see you."
            case .slowZones: "A tap on the wrist when you're over the limit in a zone you've set."
            case .spots: "Save ramps, fuel, sandbars and hazards, and follow an arrow to each."
            case .courses: "Keep your start lines and race your own best lap."
            case .checklist: "Tick off what matters before you leave the ramp."
            case .skis: "Fuel, engine hours and service for each one."
            }
        }

        public var symbol: String {
            switch self {
            case .graphs: "chart.xyaxis.line"
            case .rideMap: "arrow.up.left.and.arrow.down.right"
            case .allRides: "map.fill"
            case .bests: "trophy.fill"
            case .seasons: "calendar"
            case .groups: "person.3.fill"
            case .slowZones: "tortoise.fill"
            case .spots: "mappin.and.ellipse"
            case .courses: "flag.checkered"
            case .checklist: "checklist"
            case .skis: "water.waves"
            }
        }
    }
}

extension RideSettings {
    /// Keeps a lap ride's course. Without Pro a new one goes with its ride, but one already saved still gets its best lap.
    public mutating func keep(_ course: Course, isPro: Bool) {
        if isPro || courses.contains(where: { $0.id == course.id }) { keep(course) }
    }
}
