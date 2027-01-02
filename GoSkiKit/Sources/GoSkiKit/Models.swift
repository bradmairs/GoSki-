import Foundation

// MARK: - Sensor input

public struct LocationFix: Sendable {
    public var time: Date
    public var coordinate: Coordinate
    /// m/s; negative when the GPS has no Doppler speed.
    public var speed: Double
    /// Degrees from true north; negative when unknown.
    public var course: Double
    public var horizontalAccuracy: Double

    public init(time: Date, coordinate: Coordinate, speed: Double, course: Double, horizontalAccuracy: Double) {
        self.time = time
        self.coordinate = coordinate
        self.speed = speed
        self.course = course
        self.horizontalAccuracy = horizontalAccuracy
    }
}

public struct MotionSample: Sendable {
    public var time: Date
    /// Magnitude of total acceleration in g: 1 at rest, near 0 in free fall.
    public var g: Double

    public init(time: Date, g: Double) {
        self.time = time
        self.g = g
    }
}

// MARK: - Recorded ride

public struct TrackPoint: Codable, Hashable, Sendable {
    public var time: Date
    public var coordinate: Coordinate
    public var speed: Double
    public var course: Double?
    public var heartRate: Double?
    /// Increments after each pause so the map doesn't draw a line across the gap.
    public var segment: Int

    public init(time: Date, coordinate: Coordinate, speed: Double, course: Double?, heartRate: Double?, segment: Int) {
        self.time = time
        self.coordinate = coordinate
        self.speed = speed
        self.course = course
        self.heartRate = heartRate
        self.segment = segment
    }
}

public struct Jump: Codable, Hashable, Sendable {
    public var time: Date
    public var airtime: TimeInterval
    public var landingG: Double
    public var speed: Double
    public var coordinate: Coordinate?

    /// Ballistic estimate assuming takeoff and landing at the same height.
    public var height: Double { 9.80665 * airtime * airtime / 8 }
}

public struct Turn: Codable, Hashable, Sendable {
    public var time: Date
    /// Total heading change in degrees; positive is to starboard (right).
    public var angle: Double
    public var peakLateralG: Double
    public var entrySpeed: Double

    /// A full circle or more.
    /// Full circles, each allowed to fall 30 degrees short.
    public var donuts: Int { Int((abs(angle) + 30) / 360) }
}

public struct Launch: Codable, Hashable, Sendable {
    public var time: Date
    /// Speed reached, in m/s.
    public var target: Double
    public var duration: TimeInterval
}

public struct Waypoint: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case overboard, possibleFall, pin }

    public var id = UUID()
    public var kind: Kind
    public var time: Date
    public var coordinate: Coordinate

    public init(kind: Kind, time: Date, coordinate: Coordinate) {
        self.kind = kind
        self.time = time
        self.coordinate = coordinate
    }

    public var name: String {
        switch kind {
        case .overboard: "Overboard"
        case .possibleFall: "Possible fall"
        case .pin: "Pin"
        }
    }
}

public enum WaterFeel: String, Codable, Sendable {
    case glassy = "Glassy", light = "Light chop", choppy = "Choppy", rough = "Rough"

    init(roughness: Double) {
        switch roughness {
        case ..<0.12: self = .glassy
        case ..<0.25: self = .light
        case ..<0.45: self = .choppy
        default: self = .rough
        }
    }
}

public struct RideSummary: Codable, Hashable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable { case watch, phone }

    public var id = UUID()
    public var title: String
    public var notes = ""
    public var craftName = ""
    /// nil on rides from before there was a choice of ski.
    public var skiID: UUID?
    public var source: Source
    public var start: Date
    public var end: Date

    public var activeDuration: TimeInterval = 0
    public var movingDuration: TimeInterval = 0
    public var distance: Double = 0
    public var topSpeed: Double = 0
    public var bestTenSeconds: Double = 0
    public var furthestFromLaunch: Double = 0
    /// The hardest hit, however brief.
    public var maxG: Double = 0
    /// The most G held for three seconds. nil on rides from before this was measured: up to build 9 a second was enough,
    /// saved as `heldG`, and that isn't the same thing.
    public var heldG3: Double?
    public var waterFeel: WaterFeel?
    public var fuelUsed: Double = 0

    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    public var zoneSeconds: [TimeInterval] = Array(repeating: 0, count: HeartRateZones.count)
    public var activeEnergy: Double?

    public var jumps: [Jump] = []
    public var turns: [Turn] = []
    /// Which way of counting turns was used. nil is the first, which missed wide ones.
    public var turnRule: Int?
    public var launches: [Launch] = []
    public var waypoints: [Waypoint] = []

    // Optional so that rides saved before these existed still open.
    public var mode: RideMode?
    public var laps: [Lap]?
    /// The course ridden, with its best lap as of this ride.
    public var course: Course?
    public var towRuns: [TowRun]?
    /// Earlier parts of this ride, filed when the app closed unexpectedly. This ride holds all of them, so they go once it's saved.
    /// Only build 5 split rides this way; now the same ride carries on. Kept for the rides it made.
    public var replaces: [UUID]?
    /// The route, roughly, for the logbook's pictures and the map of all rides.
    public var outline: RouteOutline?
    /// Where the ride started, as looked up for its name. "" if that has no name.
    public var place: String?

    public static let currentTurnRule = 2
    public var needsRecount: Bool { (turnRule ?? 1) < Self.currentTurnRule }
    /// Saved by a version that knew less. Opening the ride works out what's missing.
    public var isIncomplete: Bool { needsRecount || outline == nil }

    /// Never above the top speed, as it could be on a ride of a few seconds with poor GPS.
    public var averageMovingSpeed: Double {
        let average = movingDuration > 0 ? distance / movingDuration : 0
        return topSpeed > 0 ? min(average, topSpeed) : average
    }
    public var longestJump: Jump? { jumps.max { $0.airtime < $1.airtime } }
    public var hardestTurn: Turn? { turns.max { $0.peakLateralG < $1.peakLateralG } }
    public var donuts: Int { turns.reduce(0) { $0 + $1.donuts } }

    public func bestLaunch(to target: Double) -> Launch? {
        launches.filter { abs($0.target - target) < 0.01 }.min { $0.duration < $1.duration }
    }
}

public struct Ride: Codable, Identifiable, Sendable {
    public var summary: RideSummary
    public var track: [TrackPoint]
    public var id: UUID { summary.id }

    public init(summary: RideSummary, track: [TrackPoint]) {
        self.summary = summary
        self.track = track
    }

    /// Works out whatever the version that recorded the ride didn't.
    public mutating func complete() {
        if summary.outline == nil { summary.outline = RouteOutline(track) }
        guard summary.needsRecount else { return }
        summary.turns = Analysis.turns(track)
        summary.turnRule = RideSummary.currentTurnRule
    }
}

// MARK: - Live data

/// What the ride screens show; also sent from the watch to the phone once a second.
public struct LiveSnapshot: Codable, Sendable {
    public var isPaused = false
    /// Stopped by standing still; goes on by itself.
    public var isAutoPaused: Bool?
    public var elapsed: TimeInterval = 0
    public var speed: Double = 0
    public var topSpeed: Double = 0
    /// Average while moving, so idling doesn't drag it down.
    public var averageSpeed: Double = 0
    public var distance: Double = 0
    public var heartRate: Double?
    public var zone: Int?
    public var activeEnergy: Double?
    public var jumpCount = 0
    public var lastJump: Jump?
    public var turnCount = 0
    public var donutCount = 0
    public var maxG: Double = 0
    public var fuelRemaining: Double = 0
    public var fuelFraction: Double = 0
    public var course: Double?
    public var position: Coordinate?
    public var launchPoint: Coordinate?
    public var overboard: Waypoint?
    /// The fuel left only just covers the way back, as far as can be estimated.
    public var isFuelTight: Bool?
    /// Fell and didn't respond.
    public var needsHelp: Bool?
    public var sunset: Date?
    public var hasGPS = false

    public var mode = RideMode.free
    /// The slow zone the rider is in, and whether they're over its limit.
    public var slowZone: SlowZone?
    public var isOverZoneLimit = false
    public var lapCount = 0
    public var hasCourse = false
    public var lapElapsed: TimeInterval?
    /// Behind (+) or ahead (-) of the best lap at this point on the course.
    public var lapDelta: TimeInterval?
    public var lastLap: TimeInterval?
    public var bestLap: TimeInterval?
    public var towCount = 0
    public var towElapsed: TimeInterval?
    public var lastTow: TowRun?

    public init() {}

    public func distance(to target: Coordinate?) -> Double? {
        guard let position, let target else { return nil }
        return position.distance(to: target)
    }

    public func bearing(to target: Coordinate?) -> Double? {
        guard let position, let target else { return nil }
        return position.bearing(to: target)
    }
}

public enum RideAlert: Hashable, Sendable {
    case overSpeed, farFromLaunch, turnBack, fuelTurnBack, fuelReserve, sunsetSoon, possibleFall, highHeartRate
    case jump(airtime: TimeInterval)
    case slowZone(name: String)
    case lap(number: Int, duration: TimeInterval, isBest: Bool)
    case towRun(number: Int, duration: TimeInterval)
    case resumed

    public var message: String {
        switch self {
        case .overSpeed: "Over your speed limit"
        case .farFromLaunch: "Far from launch"
        case .turnBack: "Turn back: fuel may only just get you to launch"
        case .fuelTurnBack: "A third of fuel used, think about heading back"
        case .fuelReserve: "Fuel estimate is into reserve"
        case .sunsetSoon: "Sunset in 30 minutes"
        case .possibleFall: "Possible fall, location marked"
        case .highHeartRate: "Heart rate is high"
        case .jump(let airtime): String(format: "Jump! %.1fs air", airtime)
        case .slowZone(let name): "Slow down: \(name)"
        case .lap(let number, let duration, let isBest): "\(isBest ? "Best lap!" : "Lap \(number)") \(Format.lap(duration))"
        case .towRun(let number, let duration): "Run \(number): \(Format.duration(duration))"
        case .resumed: "Carrying on with your ride"
        }
    }

    public var isWarning: Bool {
        switch self {
        case .jump, .lap, .towRun, .resumed: false
        default: true
        }
    }
}

// MARK: - Settings

public enum RideMode: String, Codable, CaseIterable, Sendable {
    case free, laps, tow

    public var name: String {
        switch self {
        case .free: "Free ride"
        case .laps: "Lap racing"
        case .tow: "Tow"
        }
    }
}

public struct Craft: Codable, Hashable, Sendable {
    public var name = "My Ski"
    /// Litres.
    public var tankCapacity = 70.0
    /// Litres per hour at idle.
    public var idleBurn = 3.0
    /// Litres per hour flat out.
    public var fullBurn = 60.0
    /// m/s.
    public var maxSpeed = 29.0

    public init() {}

    /// Jet-pump drag rises steeply with speed, so burn is modelled as quadratic between idle and flat out.
    public func burnPerHour(at speed: Double) -> Double {
        let x = min(1, max(0, speed / max(1, maxSpeed)))
        return idleBurn + max(0, fullBurn - idleBurn) * x * x
    }
}

public struct RideSettings: Codable, Hashable, Sendable {
    public var units: UnitSystem = .metric
    /// Every ski, removed ones included; see `activeSkis`. `craft` and `service` belong to the chosen one.
    public var skis = [Ski(id: Ski.firstID, added: .distantPast)]
    public var skiID = Ski.firstID
    /// Rides moved to another ski after they were recorded, by ride ID.
    public var rideSkis: [String: UUID] = [:]
    /// Came from a version without a choice of ski.
    var hasOneSki = false
    public var maxHeartRate = 190.0
    /// nil disables the alert.
    public var speedLimit: Double?
    public var maxDistanceFromLaunch: Double?
    public var highHeartRateAlert = false
    public var fuelAlerts = true
    public var sunsetAlert = true
    public var jumpHaptics = true
    public var autoWaterLock = true
    /// Stops the clock while drifting.
    public var autoPause = true
    /// Asks if the rider is OK after a possible fall. Off until they turn it on.
    public var emergencyCheck = false
    /// Shares the rider's position with their group if they don't answer, even when sharing was off.
    public var emergencyAlertsGroup = false
    public var emergencyContact = EmergencyContact()
    public var mode = RideMode.free
    public var slowZones: [SlowZone] = []
    public var spots: [Spot] = []
    /// Off until the rider wants one.
    public var usesChecklist = false
    /// What to check before launching.
    public var checklist = ChecklistItem.standard
    /// Warns when the fuel left only just covers the way back.
    public var turnBackAlert = true
    public var courses: [Course] = []
    /// Course to race next; nil to mark a new line on the water.
    public var courseID: UUID?
    /// Shown to the rider's group.
    public var riderName = ""
    /// The iCloud group positions go to.
    public var groupID: String?
    /// When the rider last turned sharing on, and when it last ended.
    public var shareStarted: Date?
    public var shareEnded: Date?
    /// When anything last changed. Versions before 8 go by this alone.
    public var modified = Date.distantPast
    /// When each part last changed, by the names in `parts`. For each, the newest wins when the phone and watch disagree.
    var changed: [String: Date] = [:]

    public init() {}

    static let shareExpiry = 12 * 3600.0

    /// Sharing covers one outing: it ends with the ride, and lapses if no ride follows.
    public func isSharing(at now: Date) -> Bool {
        guard groupID != nil, let shareStarted, now.timeIntervalSince(shareStarted) < Self.shareExpiry else { return false }
        return shareStarted > shareEnded ?? .distantPast
    }

    public var course: Course? { courses.first { $0.id == courseID } }

    /// Keeps the course just ridden, with any new best lap, and selects it for next time.
    public mutating func keep(_ course: Course) {
        if let index = courses.firstIndex(where: { $0.id == course.id }) {
            let known = courses[index].best
            courses[index] = course
            if let known, known.duration < course.best?.duration ?? .infinity { courses[index].best = known }
        } else {
            courses.append(course)
        }
        courseID = course.id
    }

    /// 0-to-X sprint targets suited to the chosen units: 30/50 mph, 50/80 km/h or 25/45 kn.
    public var launchTargets: [Double] { Self.launchTargets(for: units) }

    public static func launchTargets(for units: UnitSystem) -> [Double] {
        let values: [Double] = switch units {
        case .imperial: [30, 50]
        case .metric: [50, 80]
        case .nautical: [25, 45]
        }
        return values.map(units.metresPerSecond(fromSpeed:))
    }
}

public enum Energy {
    /// Active kilocalories. Riding a jet ski is about 7 METs, of which 1 is resting metabolism.
    public static func jetSkiing(kilograms: Double, duration: TimeInterval) -> Double {
        (7 - 1) * kilograms * duration / 3600
    }
}

public enum HeartRateZones {
    public static let count = 5
    public static let names = ["Warm up", "Easy", "Aerobic", "Threshold", "Max"]

    /// Tanaka formula.
    public static func estimatedMax(age: Int) -> Double { (208 - 0.7 * Double(age)).rounded() }

    /// Zone index 0...4; zone 1 covers everything below 60% of max.
    public static func zone(for bpm: Double, max maxHR: Double) -> Int {
        guard maxHR > 0 else { return 0 }
        return min(count - 1, max(0, Int((bpm / maxHR * 10 - 5).rounded(.down))))
    }
}
