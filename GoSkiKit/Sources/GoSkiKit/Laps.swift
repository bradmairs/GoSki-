import Foundation

public struct Lap: Codable, Hashable, Sendable {
    public var start: Date
    public var duration: TimeInterval
    public var distance: Double
    public var topSpeed: Double
}

/// A start/finish line crossed in one direction, and the best lap to race against.
public struct Course: Codable, Hashable, Identifiable, Sendable {
    public struct Best: Codable, Hashable, Sendable {
        public var duration: TimeInterval
        public var date: Date
        /// Seconds into the lap at evenly spaced points along it, first 0 and last `duration`.
        public var splits: [Double]
        public var distance: Double

        /// How long the best lap had taken to get this far.
        func time(at travelled: Double) -> TimeInterval {
            guard distance > 0, splits.count > 1 else { return 0 }
            let position = min(1, max(0, travelled / distance)) * Double(splits.count - 1)
            let index = min(splits.count - 2, Int(position))
            return splits[index] + (splits[index + 1] - splits[index]) * (position - Double(index))
        }
    }

    public var id = UUID()
    public var name: String
    public var line: Coordinate
    /// Direction of travel over the line, in degrees.
    public var heading: Double
    public var best: Best?

    public init(name: String, line: Coordinate, heading: Double) {
        self.name = name
        self.line = line
        self.heading = heading
    }
}

struct LapTimer {
    /// Metres either side of the marked spot that count as the line.
    static let halfWidth = 40.0
    static let minDuration = 10.0
    static let minDistance = 100.0
    static let splitCount = 50

    private(set) var course: Course?
    private(set) var laps: [Lap] = []
    private var last: (time: Date, along: Double, across: Double)?
    private var lapStart: Date?
    private var distance = 0.0
    private var topSpeed = 0.0
    private var trace: [(distance: Double, time: Double)] = []

    init(course: Course?, laps: [Lap] = []) {
        self.course = course
        self.laps = laps
    }

    /// Puts the line here and starts the first lap.
    mutating func setLine(at place: Coordinate, heading: Double, time: Date, name: String) {
        course = Course(name: name, line: place, heading: heading)
        last = (time, 0, 0)
        begin(at: time)
    }

    mutating func cancelLap() {
        last = nil
        lapStart = nil
    }

    var current: (elapsed: TimeInterval, delta: TimeInterval?)? {
        guard let lapStart, let last else { return nil }
        let elapsed = last.time.timeIntervalSince(lapStart)
        return (elapsed, course?.best.map { elapsed - $0.time(at: distance) })
    }

    var start: Date? { lapStart }

    mutating func ingest(time: Date, place: Coordinate, speed: Double, step: Double) -> (lap: Lap, isBest: Bool)? {
        guard let line = course?.line, let heading = course?.heading else { return nil }
        let range = line.distance(to: place)
        let angle = (line.bearing(to: place) - heading).radians
        let (along, across) = (range * cos(angle), range * sin(angle))
        defer { last = (time, along, across) }
        guard let last else { return nil }

        if last.along < 0, along >= 0 {
            let fraction = -last.along / (along - last.along)
            let crossing = last.time.addingTimeInterval(time.timeIntervalSince(last.time) * fraction)
            if abs(last.across + (across - last.across) * fraction) <= Self.halfWidth {
                if let lapStart {
                    let duration = crossing.timeIntervalSince(lapStart)
                    let length = distance + step * fraction
                    if duration >= Self.minDuration, length >= Self.minDistance {
                        let lap = Lap(start: lapStart, duration: duration, distance: length, topSpeed: topSpeed)
                        trace.append((length, duration))
                        let isBest = duration < course?.best?.duration ?? .infinity
                        let best = Course.Best(duration: duration, date: crossing, splits: splits(length), distance: length)
                        if isBest { course?.best = best }
                        laps.append(lap)
                        begin(at: crossing)
                        distance = step * (1 - fraction)
                        topSpeed = speed
                        return (lap, isBest)
                    }
                } else {
                    begin(at: crossing)
                    distance = step * (1 - fraction)
                    topSpeed = speed
                    return nil
                }
            }
        }
        if let lapStart {
            distance += step
            topSpeed = max(topSpeed, speed)
            trace.append((distance, time.timeIntervalSince(lapStart)))
        }
        return nil
    }

    private mutating func begin(at time: Date) {
        lapStart = time
        distance = 0
        topSpeed = 0
        trace = [(0, 0)]
    }

    private func splits(_ length: Double) -> [Double] {
        var index = 0
        return (0..<Self.splitCount).map { i in
            let target = length * Double(i) / Double(Self.splitCount - 1)
            while index < trace.count - 2, trace[index + 1].distance < target { index += 1 }
            let (a, b) = (trace[index], trace[index + 1])
            let share = b.distance > a.distance ? min(1, max(0, (target - a.distance) / (b.distance - a.distance))) : 1
            // Two decimals keep the synced settings small.
            return ((a.time + (b.time - a.time) * share) * 100).rounded() / 100
        }
    }
}
