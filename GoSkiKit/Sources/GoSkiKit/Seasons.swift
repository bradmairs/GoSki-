import Foundation

/// Totals for a month or a year on the water.
public struct RideTotals: Hashable, Identifiable, Sendable {
    /// First moment of the month or year.
    public var start: Date
    public var rideCount = 0
    public var duration: TimeInterval = 0
    public var distance = 0.0
    public var topSpeed = 0.0
    public var id: Date { start }

    init(start: Date) { self.start = start }

    mutating func add(_ ride: RideSummary) {
        rideCount += 1
        duration += ride.activeDuration
        distance += ride.distance
        topSpeed = max(topSpeed, ride.topSpeed)
    }
}

/// One year, with a total for each of its months. Months without a ride are included, so a graph shows the gaps.
public struct Season: Hashable, Identifiable, Sendable {
    public var total: RideTotals
    public var months: [RideTotals]
    public var id: Date { total.start }

    /// Newest first. Only years with a ride.
    public static func all(_ rides: [RideSummary], calendar: Calendar = .current) -> [Season] {
        let years = Dictionary(grouping: rides) { calendar.dateInterval(of: .year, for: $0.start)?.start ?? $0.start }
        return years.map { year, rides in
            var season = Season(total: RideTotals(start: year), months: (0..<12).compactMap {
                calendar.date(byAdding: .month, value: $0, to: year).map(RideTotals.init(start:))
            })
            for ride in rides {
                season.total.add(ride)
                let month = calendar.component(.month, from: ride.start) - 1
                if season.months.indices.contains(month) { season.months[month].add(ride) }
            }
            return season
        }.sorted { $0.id > $1.id }
    }
}
