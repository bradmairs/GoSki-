import Foundation

public struct SpeedRun: Hashable, Identifiable, Sendable {
    public var start: Date
    public var duration: TimeInterval
    public var distance: Double
    public var topSpeed: Double
    public var id: Date { start }
}

public struct PersonalBests: Sendable {
    public var rideCount = 0
    public var totalDistance = 0.0
    public var totalDuration: TimeInterval = 0
    public var totalJumps = 0
    public var topSpeed: RideSummary?
    public var bestTenSeconds: RideSummary?
    public var longestRide: RideSummary?
    public var longestJump: RideSummary?
    public var hardestTurn: RideSummary?
    public var bestLaunches: [(target: Double, launch: Launch, ride: RideSummary)] = []

    public init(_ rides: [RideSummary], units: UnitSystem) {
        rideCount = rides.count
        for ride in rides {
            totalDistance += ride.distance
            totalDuration += ride.activeDuration
            totalJumps += ride.jumps.count
        }
        func best(_ value: (RideSummary) -> Double) -> RideSummary? {
            rides.filter { value($0) > 0 }.max { value($0) < value($1) }
        }
        topSpeed = best(\.topSpeed)
        bestTenSeconds = best(\.bestTenSeconds)
        longestRide = best(\.distance)
        longestJump = best { $0.longestJump?.airtime ?? 0 }
        hardestTurn = best { $0.hardestTurn?.peakLateralG ?? 0 }
        bestLaunches = RideSettings.launchTargets(for: units).compactMap { target in
            rides.compactMap { ride in ride.bestLaunch(to: target).map { (target, $0, ride) } }
                .min { $0.1.duration < $1.1.duration }
        }
    }
}

public enum Analysis {
    /// Fastest average held for at least `seconds`, measured along the track within one segment.
    public static func bestAverageSpeed(_ track: [TrackPoint], over seconds: TimeInterval) -> Double {
        var best = 0.0
        var travelled = 0.0
        var tail = 0
        for head in track.indices.dropFirst() {
            let (a, b) = (track[head - 1], track[head])
            // A break in recording can't be part of a continuous effort.
            if a.segment != b.segment || b.time.timeIntervalSince(a.time) > 5 {
                tail = head
                travelled = 0
                continue
            }
            travelled += a.coordinate.distance(to: b.coordinate)
            while tail + 1 < head, b.time.timeIntervalSince(track[tail + 1].time) >= seconds {
                travelled -= track[tail].coordinate.distance(to: track[tail + 1].coordinate)
                tail += 1
            }
            let dt = b.time.timeIntervalSince(track[tail].time)
            if dt >= seconds { best = max(best, travelled / dt) }
        }
        return best
    }

    /// Direction of travel, worked out from the positions when the GPS didn't give one.
    static func course(_ measured: Double?, from previous: TrackPoint?, to place: Coordinate, speed: Double) -> Double? {
        if let measured { return measured }
        guard let previous, speed >= TurnDetector.minSpeed, previous.coordinate.distance(to: place) >= 3 else { return nil }
        return previous.coordinate.bearing(to: place)
    }

    /// Every turn in a saved ride.
    public static func turns(_ track: [TrackPoint]) -> [Turn] {
        var (detector, turns) = (TurnDetector(), [Turn]())
        var previous: TrackPoint?
        for point in track {
            if let last = previous, last.segment != point.segment {
                if let turn = detector.finish() { turns.append(turn) }
                previous = nil
            }
            let course = course(point.course, from: previous, to: point.coordinate, speed: point.speed)
            if let turn = detector.ingest(time: point.time, course: course, speed: point.speed) { turns.append(turn) }
            previous = point
        }
        if let turn = detector.finish() { turns.append(turn) }
        return turns
    }

    /// Stretches held at or above `threshold` for at least `minDuration`, fastest first.
    public static func speedRuns(_ track: [TrackPoint], threshold: Double, minDuration: TimeInterval = 5) -> [SpeedRun] {
        var runs: [SpeedRun] = []
        var current: SpeedRun?
        func close() {
            if let run = current, run.duration >= minDuration { runs.append(run) }
            current = nil
        }
        for (i, point) in track.enumerated() {
            let continuous = i > 0 && track[i - 1].segment == point.segment && point.time.timeIntervalSince(track[i - 1].time) <= 5
            if point.speed < threshold || !continuous { close() }
            guard point.speed >= threshold else { continue }
            if var run = current {
                run.distance += track[i - 1].coordinate.distance(to: point.coordinate)
                run.duration = point.time.timeIntervalSince(run.start)
                run.topSpeed = max(run.topSpeed, point.speed)
                current = run
            } else {
                current = SpeedRun(start: point.time, duration: 0, distance: 0, topSpeed: point.speed)
            }
        }
        close()
        return runs.sorted { $0.topSpeed > $1.topSpeed }
    }

    /// At most `limit` points, keeping segment breaks; for charts and maps.
    public static func thinned(_ track: [TrackPoint], limit: Int) -> [TrackPoint] {
        guard limit > 0, track.count > limit else { return track }
        let stride = Int((Double(track.count) / Double(limit)).rounded(.up))
        return track.enumerated().filter { i, p in
            i % stride == 0 || i == track.count - 1 || track[i - 1].segment != p.segment || track[i + 1].segment != p.segment
        }.map(\.element)
    }

    /// The point recorded closest to `time`. `points` must be in time order.
    public static func nearest(in points: [TrackPoint], to time: Date) -> TrackPoint? {
        var (low, high) = (0, points.count)
        while low < high {
            let middle = (low + high) / 2
            if points[middle].time < time { low = middle + 1 } else { high = middle }
        }
        let candidates = [low - 1, low].filter(points.indices.contains).map { points[$0] }
        return candidates.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
    }

    /// Track split into runs of similar speed, for drawing a coloured route.
    /// `bucket` is 0..<buckets, spread evenly from the ride's slowest speed to its fastest.
    public static func colouredSections(_ track: [TrackPoint], buckets: Int) -> [(bucket: Int, points: [Coordinate])] {
        let slowest = track.map(\.speed).min() ?? 0
        let range = max(0.1, (track.map(\.speed).max() ?? 0) - slowest)
        var sections: [(bucket: Int, points: [Coordinate])] = []
        for i in track.indices.dropFirst() where track[i].segment == track[i - 1].segment {
            let bucket = min(buckets - 1, Int((track[i].speed - slowest) / range * Double(buckets)))
            let joins = i >= 2 && track[i - 2].segment == track[i - 1].segment
            if joins, let last = sections.last, last.bucket == bucket {
                sections[sections.count - 1].points.append(track[i].coordinate)
            } else {
                sections.append((bucket, [track[i - 1].coordinate, track[i].coordinate]))
            }
        }
        return sections
    }
}
