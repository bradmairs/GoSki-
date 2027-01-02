import Foundation

/// Two rides side by side, wherever they went the same way over the same water.
public struct RideComparison: Sendable {
    public enum Verdict: Int, Sendable { case faster, same, slower }

    /// One moment of this ride with the speed of the other at the same place.
    public struct Sample: Hashable, Identifiable, Sendable {
        /// Metres along the shared route.
        public var distance: Double
        public var coordinate: Coordinate
        public var speed: Double
        public var otherSpeed: Double
        /// Goes up at each break in the shared route.
        public var stretch: Int
        /// The stretch too, because one starts at the distance the last one ended.
        public var id: [Double] { [Double(stretch), distance] }

        public var verdict: Verdict {
            let gap = speed - otherSpeed
            if abs(gap) < max(0.5, otherSpeed * 0.04) { return .same }
            return gap > 0 ? .faster : .slower
        }
    }

    public var samples: [Sample] = []
    public var sharedDistance = 0.0
    /// Time each ride took over the shared route.
    public var time: TimeInterval = 0
    public var otherTime: TimeInterval = 0

    /// Passing this close, in metres, is the same water: riders don't follow a line, and GPS wanders.
    static let reach = 40.0
    static let maxAngle = 50.0
    /// Less than this in common is chance.
    static let minShared = 300.0

    public var isSameRoute: Bool { sharedDistance >= Self.minShared }
    /// Metres of the shared route ridden faster than the other time.
    public var fasterDistance: Double {
        zip(samples, samples.dropFirst()).reduce(0) { $1.1.stretch == $1.0.stretch && $1.1.verdict == .faster ? $0 + $1.1.distance - $1.0.distance : $0 }
    }

    public init(_ ride: Ride, with other: Ride) {
        let (mine, theirs) = (Self.moving(ride.track), Self.moving(other.track))
        guard let origin = theirs.first?.place else { return }
        // Flat-earth metres from one spot are exact enough here, and quick.
        let perDegree = Coordinate.earthRadius * .pi / 180
        let shrink = cos(origin.latitude.radians)
        func flat(_ place: Coordinate) -> (x: Double, y: Double) {
            ((place.longitude - origin.longitude) * perDegree * shrink, (place.latitude - origin.latitude) * perDegree)
        }
        struct Cell: Hashable { var x: Int; var y: Int }
        func cell(_ p: (x: Double, y: Double)) -> Cell { Cell(x: Int((p.x / Self.reach).rounded(.down)), y: Int((p.y / Self.reach).rounded(.down))) }
        let spots = theirs.map { flat($0.place) }
        var grid: [Cell: [Int]] = [:]
        for (i, spot) in spots.enumerated() { grid[cell(spot), default: []].append(i) }

        /// The reading of the other ride taken here going the same way, staying with the same pass as the last one where it can.
        func match(_ point: Moving, after last: Int?) -> Int? {
            let spot = flat(point.place)
            guard abs(spot.x) < 1e7, abs(spot.y) < 1e7 else { return nil }
            let home = cell(spot)
            var (nearest, following): ((index: Int, gap: Double)?, (index: Int, gap: Double)?) = (nil, nil)
            for x in home.x - 1...home.x + 1 {
                for y in home.y - 1...home.y + 1 {
                    for i in grid[Cell(x: x, y: y)] ?? [] {
                        let gap = hypot(spots[i].x - spot.x, spots[i].y - spot.y)
                        guard gap <= Self.reach, abs(Angle.difference(from: point.course, to: theirs[i].course)) <= Self.maxAngle else { continue }
                        if gap < nearest?.gap ?? .infinity { nearest = (i, gap) }
                        if let last, (last - 2...last + 20).contains(i), gap < following?.gap ?? .infinity { following = (i, gap) }
                    }
                }
            }
            return (following ?? nearest)?.index
        }

        var last: (point: Moving, match: Int)?
        var stretch = -1
        for point in mine {
            guard let index = match(point, after: last?.match) else {
                last = nil
                continue
            }
            let speed = theirs[index].speed
            if let previous = last, previous.point.segment == point.segment, point.time.timeIntervalSince(previous.point.time) <= 5 {
                let step = previous.point.place.distance(to: point.place)
                sharedDistance += step
                let took = point.time.timeIntervalSince(previous.point.time)
                time += took
                // From the speeds alone: positions wander, which would make one ride look slower than it was.
                otherTime += took * (point.speed + previous.point.speed) / (speed + theirs[previous.match].speed)
            } else {
                // A lone reading, as when two routes cross, isn't a stretch.
                if samples.last?.stretch == stretch, samples.dropLast().last?.stretch != stretch { _ = samples.popLast() }
                stretch += 1
            }
            samples.append(Sample(distance: sharedDistance, coordinate: point.place, speed: point.speed, otherSpeed: speed, stretch: stretch))
            last = (point, index)
        }
        if samples.count == 1 || samples.suffix(2).first?.stretch != samples.last?.stretch { _ = samples.popLast() }
    }

    private struct Moving {
        var time: Date
        var place: Coordinate
        var speed: Double
        var course: Double
        var segment: Int
    }

    /// Readings under way: standing still has no direction, and a wait isn't slow riding.
    private static func moving(_ track: [TrackPoint]) -> [Moving] {
        track.indices.compactMap { i in
            let point = track[i]
            let before = i > 0 ? track[i - 1] : nil
            guard point.speed >= TurnDetector.minSpeed,
                  let course = Analysis.course(point.course, from: before, to: point.coordinate, speed: point.speed) else { return nil }
            return Moving(time: point.time, place: point.coordinate, speed: point.speed, course: course, segment: point.segment)
        }
    }

    /// The shared route split where the verdict changes, for a coloured map.
    public func sections() -> [(verdict: Verdict, points: [Coordinate])] {
        var sections: [(verdict: Verdict, points: [Coordinate])] = []
        var end: Int?
        for i in samples.indices.dropFirst() where samples[i].stretch == samples[i - 1].stretch {
            let verdict = samples[i].verdict
            if end == i - 1, sections.last?.verdict == verdict {
                sections[sections.count - 1].points.append(samples[i].coordinate)
            } else {
                sections.append((verdict, [samples[i - 1].coordinate, samples[i].coordinate]))
            }
            end = i
        }
        return sections
    }

    /// At most about `limit` samples, keeping both ends of every stretch; for graphs.
    public func thinned(limit: Int) -> [Sample] {
        guard limit > 0, samples.count > limit else { return samples }
        let stride = Int((Double(samples.count) / Double(limit)).rounded(.up))
        return samples.enumerated().filter { i, s in
            i % stride == 0 || i == samples.count - 1 || samples[i - 1].stretch != s.stretch || samples[i + 1].stretch != s.stretch
        }.map(\.element)
    }
}
