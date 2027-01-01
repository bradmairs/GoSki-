import Foundation

/// Round-number marks covering a range of values, in whatever unit is being shown.
public struct ChartAxis: Equatable, Sendable {
    public var marks: [Double]
    public var lower: Double { marks.first ?? 0 }
    public var upper: Double { marks.last ?? 1 }

    static let steps: [Double] = [1, 2, 5, 10, 20, 25, 50, 100, 200, 500, 1000]

    /// Whole-number marks that take in every value, with at most `maxIntervals` gaps between them.
    public static func covering(_ values: [Double], startsAtZero: Bool, maxIntervals: Int) -> ChartAxis {
        let values = values.filter(\.isFinite)
        let low = startsAtZero ? 0 : max(0, values.min() ?? 0)
        let high = max(values.max() ?? 0, low)
        for step in steps {
            let first = (low / step).rounded(.down) * step
            var last = (high / step).rounded(.up) * step
            if last <= first { last = first + step }
            let count = Int(((last - first) / step).rounded())
            if count <= max(1, maxIntervals) { return ChartAxis(marks: (0...count).map { first + Double($0) * step }) }
        }
        return ChartAxis(marks: [0, high.rounded(.up)])
    }

    /// Marks along a ride's length, in seconds for a very short one and minutes otherwise.
    /// They stop before the end, where a label would be cut off.
    public static func time(length: TimeInterval, maxMarks: Int) -> (marks: [TimeInterval], secondsPerUnit: Double, unit: String) {
        let isShort = length < 120
        let (size, unit) = isShort ? (1.0, "s") : (60.0, "min")
        let choices: [Double] = isShort ? [1, 2, 5, 10, 15, 20, 30, 60] : [1, 2, 5, 10, 15, 20, 30, 60, 120, 240, 480]
        let usable = max(0, length) * 0.96
        let step = (choices.first { usable / ($0 * size) < Double(max(1, maxMarks)) } ?? 960) * size
        return (Array(stride(from: 0, through: usable, by: step)), size, unit)
    }
}

public struct ChartPoint: Hashable, Sendable {
    /// Seconds since the ride started.
    public var time: TimeInterval
    public var value: Double
    /// Points with the same run are joined by a line.
    public var run: Int
}

extension Analysis {
    /// About `limit` points for a graph. Keeps the highs and lows of speed that even thinning would skip.
    /// Single readings above the ride's top speed are GPS noise, so they're held to it and the graph agrees with the figures.
    public static func charted(_ ride: Ride, limit: Int) -> [TrackPoint] {
        let track = ride.track
        let top = ride.summary.topSpeed
        var kept: [TrackPoint]
        if track.count > limit, limit >= 4 {
            let size = Int((Double(track.count) / Double(limit) * 2).rounded(.up))
            var indices: Set<Int> = [0, track.count - 1]
            if let peak = track.indices.max(by: { (track[$0].heartRate ?? 0) < (track[$1].heartRate ?? 0) }) { indices.insert(peak) }
            for start in stride(from: 0, to: track.count, by: size) {
                let part = start..<min(start + size, track.count)
                indices.insert(part.max { track[$0].speed < track[$1].speed }!)
                indices.insert(part.min { track[$0].speed < track[$1].speed }!)
            }
            for i in track.indices.dropFirst() where track[i].segment != track[i - 1].segment { indices.formUnion([i - 1, i]) }
            kept = indices.sorted().map { track[$0] }
        } else {
            kept = track
        }
        if top > 0 { for i in kept.indices { kept[i].speed = min(kept[i].speed, top) } }
        return kept
    }

    /// One line of a graph. Breaks wherever nothing was recorded, rather than drawing across it.
    public static func series(_ points: [TrackPoint], since start: Date, value: (TrackPoint) -> Double?) -> [ChartPoint] {
        let gaps = zip(points, points.dropFirst()).map { $1.time.timeIntervalSince($0.time) }.sorted()
        let longest = max(20, (gaps.isEmpty ? 0 : gaps[gaps.count / 2]) * 5)
        var result: [ChartPoint] = []
        var run = 0
        var previous: TrackPoint?
        for point in points {
            guard let y = value(point), y.isFinite else {
                previous = nil
                continue
            }
            if !result.isEmpty {
                let joins = previous.map { $0.segment == point.segment && point.time.timeIntervalSince($0.time) <= longest } ?? false
                if !joins { run += 1 }
            }
            result.append(ChartPoint(time: point.time.timeIntervalSince(start), value: y, run: run))
            previous = point
        }
        return result
    }
}
