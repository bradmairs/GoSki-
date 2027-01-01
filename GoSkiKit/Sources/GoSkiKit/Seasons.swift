import Foundation

public struct RideTotals: Hashable, Sendable {
    public var rides = 0
    public var duration: TimeInterval = 0
    public var distance = 0.0
    public var topSpeed = 0.0

    mutating func add(_ ride: RideSummary) {
        rides += 1
        duration += ride.activeDuration
        distance += ride.distance
        topSpeed = max(topSpeed, ride.topSpeed)
    }
}

/// A year of riding, month by month, split in winter so that a summer stays in one piece.
public struct Season: Identifiable, Hashable, Sendable {
    public struct Month: Identifiable, Hashable, Sendable {
        /// The first moment of the month.
        public let start: Date
        public var totals = RideTotals()
        public var id: Date { start }
    }

    public let start: Date
    /// "2026/27", or "2026" where summer falls inside one calendar year.
    public let name: String
    public private(set) var totals = RideTotals()
    /// All twelve, in order, ridden or not.
    public private(set) var months: [Month]
    public var id: Date { start }

    /// Newest first, leaving out years without rides.
    public static func all(_ rides: [RideSummary], isSouthern: Bool, calendar: Calendar = .current) -> [Season] {
        let firstMonth = isSouthern ? 7 : 1
        var seasons: [Int: Season] = [:]
        for ride in rides {
            let date = calendar.dateComponents([.year, .month], from: ride.start)
            guard let year = date.year, let month = date.month else { continue }
            let startYear = month >= firstMonth ? year : year - 1
            guard var season = seasons[startYear] ?? Season(year: startYear, firstMonth: firstMonth, calendar: calendar) else { continue }
            season.totals.add(ride)
            season.months[(month - firstMonth + 12) % 12].totals.add(ride)
            seasons[startYear] = season
        }
        return seasons.values.sorted { $0.start > $1.start }
    }

    private init?(year: Int, firstMonth: Int, calendar: Calendar) {
        guard let start = calendar.date(from: DateComponents(year: year, month: firstMonth)) else { return nil }
        self.start = start
        name = firstMonth == 1 ? "\(year)" : "\(year)/\(String(format: "%02d", (year + 1) % 100))"
        months = (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: start).map { Month(start: $0) } }
    }

    /// Whether a region has its summer over New Year.
    public static func isSouthern(region: String?) -> Bool {
        ["AU", "NZ", "ZA", "AR", "CL", "UY", "PY", "BR", "BO", "PE", "NA", "BW", "ZW", "MZ", "MG", "MU", "RE", "FJ", "NC", "PF", "LS", "SZ"].contains(region ?? "")
    }
}
