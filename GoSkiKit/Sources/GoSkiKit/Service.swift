import Foundation

public struct ServiceEntry: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var date: Date
    /// Engine hours at the time.
    public var hours: Double
    public var note: String

    public init(date: Date, hours: Double, note: String = "") {
        self.date = date
        self.hours = hours
        self.note = note
    }
}

public struct ServiceLog: Codable, Hashable, Sendable {
    public enum Status: Sendable { case fine, soon, due }

    /// Hours already on the engine before the app started counting.
    public var startingHours = 0.0
    /// Each device only ever adds to its own counter, so the two can be merged without double counting.
    /// Deleting a ride doesn't take hours off: the engine still ran.
    public var phoneHours = 0.0
    public var watchHours = 0.0
    public var intervalHours = 50.0
    public var intervalMonths = 12
    public var entries: [ServiceEntry] = []
    public var isOn = true

    public init() {}

    public var totalHours: Double { startingHours + phoneHours + watchHours }
    public var last: ServiceEntry? { entries.max { $0.date < $1.date } }
    public var hoursLeft: Double { (last?.hours ?? 0) + intervalHours - totalHours }

    /// nil until a first service is logged, since there's no date to count from.
    public func dueDate(calendar: Calendar = .current) -> Date? {
        last.flatMap { calendar.date(byAdding: .month, value: intervalMonths, to: $0.date) }
    }

    public func status(at now: Date, calendar: Calendar = .current) -> Status {
        guard isOn else { return .fine }
        let daysLeft = dueDate(calendar: calendar).map { $0.timeIntervalSince(now) / 86400 } ?? .infinity
        if hoursLeft <= 0 || daysLeft <= 0 { return .due }
        if hoursLeft <= 5 || daysLeft <= 30 { return .soon }
        return .fine
    }

    public mutating func add(_ ride: RideSummary) {
        switch ride.source {
        case .watch: watchHours += ride.activeDuration / 3600
        case .phone: phoneHours += ride.activeDuration / 3600
        }
    }

    public mutating func markServiced(at date: Date, note: String = "") {
        entries.append(ServiceEntry(date: date, hours: totalHours, note: note))
    }

    /// Makes the total match the ski's own hour meter.
    public mutating func setTotal(_ hours: Double) {
        startingHours = hours - phoneHours - watchHours
    }
}
