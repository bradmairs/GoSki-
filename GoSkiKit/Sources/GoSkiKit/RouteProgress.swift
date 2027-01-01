import Foundation

/// A ride's track with the distance covered by each point, for looking up any moment on a map.
public struct RouteProgress: Sendable {
    public let points: [TrackPoint]
    /// Metres ridden by each point. Ground covered while paused doesn't count.
    public let distances: [Double]

    /// Single readings above the ride's top speed are GPS noise, so they're held to it, as on the graphs.
    public init(_ ride: Ride) {
        let top = ride.summary.topSpeed
        var points = ride.track
        if top > 0 { for i in points.indices { points[i].speed = min(points[i].speed, top) } }
        var total = 0.0
        var distances: [Double] = []
        distances.reserveCapacity(points.count)
        for i in points.indices {
            if i > 0, points[i].segment == points[i - 1].segment { total += points[i - 1].coordinate.distance(to: points[i].coordinate) }
            distances.append(total)
        }
        // The summary's distance leaves out drifting while stopped. Match it, so the last point agrees with the total.
        if total > 0, ride.summary.distance > 0 {
            let scale = ride.summary.distance / total
            distances = distances.map { $0 * scale }
        }
        self.points = points
        self.distances = distances
    }

    /// The point closest to a place on the map.
    public func index(nearest place: Coordinate) -> Int? {
        // Flat-earth distance is plenty for comparing, and far quicker over a long ride.
        let shrink = cos(place.latitude * .pi / 180)
        func gap(_ i: Int) -> Double {
            let (y, x) = (points[i].coordinate.latitude - place.latitude, (points[i].coordinate.longitude - place.longitude) * shrink)
            return x * x + y * y
        }
        return points.indices.min { gap($0) < gap($1) }
    }
}
