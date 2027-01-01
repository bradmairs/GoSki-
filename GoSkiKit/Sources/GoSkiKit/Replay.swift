import Foundation

/// Squeezes a ride into a few seconds of video. Works out what each frame shows; drawing is up to the app.
public struct Replay: Sendable {
    public struct Frame: Sendable {
        public var coordinate: Coordinate
        public var speed: Double
        public var topSpeedSoFar: Double
        public var distance: Double
        /// Ride time, leaving out pauses.
        public var elapsed: TimeInterval
        public var jumpCount: Int
        /// The latest jump, for about a second of video after it happens.
        public var jump: Jump?
        /// Track points up to this index have been passed.
        public var index: Int
    }

    public let frameCount: Int
    private let track: [TrackPoint]
    private let jumps: [Jump]
    /// Ride time, distance and top speed at each track point.
    private let clock: [TimeInterval]
    private let travelled: [Double]
    private let top: [Double]
    private let framesPerSecond: Int

    /// nil when there isn't enough track to animate.
    public init?(_ ride: Ride, seconds: Double = 12, framesPerSecond: Int = 30) {
        guard ride.track.count >= 2 else { return nil }
        track = ride.track
        jumps = ride.summary.jumps.sorted { $0.time < $1.time }
        self.framesPerSecond = framesPerSecond
        var (clock, travelled, top) = ([0.0], [0.0], [track[0].speed])
        for (a, b) in zip(track, track.dropFirst()) {
            let joined = a.segment == b.segment
            clock.append(clock.last! + (joined ? b.time.timeIntervalSince(a.time) : 0))
            travelled.append(travelled.last! + (joined ? a.coordinate.distance(to: b.coordinate) : 0))
            top.append(max(top.last!, b.speed))
        }
        guard clock.last! > 0 else { return nil }
        (self.clock, self.travelled, self.top) = (clock, travelled, top)
        frameCount = max(2, Int(seconds * Double(framesPerSecond)))
    }

    public func frame(_ number: Int) -> Frame {
        let progress = Double(min(frameCount - 1, max(0, number))) / Double(frameCount - 1)
        let elapsed = clock.last! * progress
        var (low, high) = (0, clock.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if clock[middle] <= elapsed { low = middle } else { high = middle - 1 }
        }
        let next = min(low + 1, track.count - 1)
        let span = clock[next] - clock[low]
        let share = span > 0 ? (elapsed - clock[low]) / span : 0
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
        let (a, b) = (track[low], track[next])
        let now = a.time.addingTimeInterval(elapsed - clock[low])
        let passed = jumps.prefix { $0.time <= now }
        let rideSecondsPerVideoSecond = clock.last! / (Double(frameCount) / Double(framesPerSecond))
        return Frame(
            coordinate: Coordinate(latitude: mix(a.coordinate.latitude, b.coordinate.latitude), longitude: mix(a.coordinate.longitude, b.coordinate.longitude)),
            speed: mix(a.speed, b.speed), topSpeedSoFar: top[low], distance: mix(travelled[low], travelled[next]), elapsed: elapsed,
            jumpCount: passed.count, jump: passed.last.flatMap { now.timeIntervalSince($0.time) <= rideSecondsPerVideoSecond ? $0 : nil }, index: low)
    }
}
