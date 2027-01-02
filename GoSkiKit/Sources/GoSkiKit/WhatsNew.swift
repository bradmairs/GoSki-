import Foundation

/// What changed in each build, newest first. Goes by build number, as that changes with every TestFlight build.
public struct Release: Identifiable, Hashable, Sendable {
    public enum Picture: Hashable, Sendable {
        /// The weather card itself, with made-up weather, so that it's in the rider's own units.
        case weather
        /// One of the app's assets.
        case image(String)
    }

    public struct Item: Identifiable, Hashable, Sendable {
        public let title: String
        public let text: String
        public let symbol: String
        public let picture: Picture?
        public var id: String { title }

        init(_ title: String, _ text: String, symbol: String, picture: Picture? = nil) {
            self.title = title
            self.text = text
            self.symbol = symbol
            self.picture = picture
        }
    }

    public let build: Int
    public let items: [Item]
    public var id: Int { build }

    /// The last build before this screen existed.
    static let lastWithout = 6

    public static let all = [
        Release(build: 11, items: [
            Item("Pro without a connection", "The Pro screen now says when the App Store can't be reached, and lets you try again.", symbol: "wifi.slash"),
        ]),
        Release(build: 10, items: [
            Item("Falls noticed under water", "The emergency check now also notices a possible fall when your watch goes under or loses GPS.", symbol: "sos"),
            Item("PWC Tracker Pro", "Pro is on for everyone, free, until the App Store release. See what's in it, or turn it off to try the free version, under Garage.", symbol: "star.fill"),
            Item("Max G without the waves", "Max G now only counts G you hold for 3 seconds, so wave hits are left out. Rides from before this update no longer show one.", symbol: "gauge.with.needle"),
        ]),
        Release(build: 9, items: [
            Item("Pause and lock again", "Unlock your watch and tap Pause. When you resume, or ride off after a stop, Water Lock comes back on by itself.", symbol: "drop.fill"),
        ]),
        Release(build: 8, items: [
            Item("iCloud backup", "Keep a copy of your rides, jet skis and settings in your own iCloud, and import it on a new iPhone. Back up by hand or automatically, under Garage.",
                 symbol: "icloud"),
            Item("Turn back alert", "A warning when your fuel may only just cover the trip back to launch. It's an estimate, so always trust your gauge over it.", symbol: "fuelpump.fill"),
            Item("Spots", "Save ramps, fuel stops, sandbars and hazards, then follow an arrow to each from your Apple Watch or iPhone.", symbol: "mappin.and.ellipse"),
            Item("Lock Screen ride", "See speed, time and distance without unlocking your iPhone. For a ride on Apple Watch, open the app on your iPhone once to start it.", symbol: "lock.iphone"),
            Item("Launch checklist", "Life jacket, bung, kill cord and fuel, or your own list. Turn it on under Garage.", symbol: "checklist"),
            Item("Rego and insurance", "Add the dates to your jet ski under Garage, and get a reminder before they run out.", symbol: "doc.text.fill"),
            Item("Photos on rides", "Photos you took on the water, pinned along your route. They stay in your photo library and are never copied or shared.", symbol: "photo.on.rectangle.angled"),
            Item("More room on Apple Watch", "Your watch keeps its last 20 rides once your iPhone has the older ones. Your records still count them all.", symbol: "applewatch"),
        ]),
        Release(build: 7, items: [
            Item("Wind and weather", "Wind, gusts, temperature, UV and the next hours' wind, on the Ride page. Tap \"Show wind and weather here\" to turn it on.",
                 symbol: "wind", picture: .weather),
        ]),
        Release(build: 6, items: [
            Item("All your rides on one map", "Tap the map button in the logbook, then a route to see which rides went there.", symbol: "map", picture: .image("NewAllRides")),
            Item("Rides in sections", "Summary, laps, graphs and jumps, each a tap away.", symbol: "square.split.2x1", picture: .image("NewSections")),
            Item("Names and route pictures", "Rides are named after the part of day and the place. Names you type stay.", symbol: "text.below.photo", picture: .image("NewLogbook")),
            Item("Compare two rides", "See where you were faster on the water they share. Open a ride and tap the arrows.", symbol: "arrow.left.arrow.right", picture: .image("NewCompare")),
            Item("Emergency check", "After a possible fall it asks if you're OK, and can alert your ride group. Off until you turn it on under Garage.", symbol: "sos"),
            Item("Auto-pause", "The clock stops when you drift for 30 seconds, and starts again when you ride off.", symbol: "pause.circle"),
            Item("On your watch face", "Start a ride from the watch face, or see your last one.", symbol: "applewatch", picture: .image("NewWatchFace")),
        ]),
        Release(build: 5, items: [
            Item("Season totals", "Hours, distance and top speed for each month, under Records.", symbol: "calendar", picture: .image("NewSeason")),
            Item("Filter by jet ski", "Show the logbook and records for just one of your skis.", symbol: "line.3.horizontal.decrease.circle"),
            Item("Hold to add a slow zone", "Hold your finger on the slow zones map.", symbol: "tortoise"),
            Item("Countdown and Water Lock", "The watch counts down from 3 and locks its screen when a ride starts.", symbol: "drop"),
        ]),
    ]

    /// What's new to someone who last used `seen`. Nil means they've never had this screen: a new rider has nothing to catch up on,
    /// and anyone else gets what came after the last build without it.
    public static func unseen(since seen: Int?, hasUsedApp: Bool) -> [Release] {
        guard let from = seen ?? (hasUsedApp ? lastWithout : nil) else { return [] }
        return all.filter { $0.build > from }
    }

    /// What to remember once it's been shown, or on a first launch.
    public static func seen(in build: Int) -> Int { max(build, all.first?.build ?? 0) }
}
