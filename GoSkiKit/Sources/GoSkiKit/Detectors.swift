import Foundation

/// Finds jumps: a spell of near-weightlessness followed by a landing spike.
struct JumpDetector {
    static let freeFallG = 0.4
    static let landingG = 1.6
    static let minAirtime = 0.3
    static let maxAirtime = 4.0
    static let minSpeed = 4.0
    /// Brief readings above the free-fall level that don't end a jump (arm movement).
    static let glitch = 0.08
    /// How long after weightlessness ends the landing spike may come.
    static let landingWindow = 0.3

    private var airStart: Date?
    private var lastLow: Date?
    private var takeoffSpeed = 0.0

    mutating func ingest(_ sample: MotionSample, speed: Double) -> (airtime: TimeInterval, landingG: Double, speed: Double, time: Date)? {
        if sample.g < Self.freeFallG {
            if let lastLow, sample.time.timeIntervalSince(lastLow) > Self.glitch { airStart = nil }
            if airStart == nil {
                airStart = sample.time
                takeoffSpeed = speed
            }
            lastLow = sample.time
            return nil
        }
        guard let airStart, let lastLow else { return nil }
        let airtime = lastLow.timeIntervalSince(airStart)
        if sample.g >= Self.landingG {
            self.airStart = nil
            guard (Self.minAirtime...Self.maxAirtime).contains(airtime), takeoffSpeed >= Self.minSpeed else { return nil }
            return (airtime, sample.g, takeoffSpeed, airStart)
        }
        if sample.time.timeIntervalSince(lastLow) > Self.landingWindow { self.airStart = nil }
        return nil
    }
}

/// The G-force held for about a second. A wave slap lasts a few hundredths of a second and can read 8 g or more.
/// Takes the middle reading of each second: anything shorter than half of it can't count, and the dips between
/// waves don't hide a hard turn the way needing every reading to be high would.
struct HeldGMeter {
    static let window = 1.0
    /// Readings arrive 50 times a second. Checking five times a second finds the same peak for a tenth of the work.
    static let interval = 0.2

    private(set) var highest = 0.0
    private var samples: [MotionSample] = []
    private var checked = Date.distantPast

    mutating func ingest(_ sample: MotionSample) {
        if let last = samples.last, !(0...Self.interval).contains(sample.time.timeIntervalSince(last.time)) { reset() }
        samples.append(sample)
        guard sample.time.timeIntervalSince(checked) >= Self.interval,
              sample.time.timeIntervalSince(samples[0].time) >= Self.window * 0.95 else { return }
        checked = sample.time
        samples.removeAll { sample.time.timeIntervalSince($0.time) > Self.window }
        highest = max(highest, samples.map(\.g).sorted()[samples.count / 2])
    }

    /// Starts the second again, after a break in the readings.
    mutating func reset() {
        samples = []
        checked = .distantPast
    }
}

/// Groups a sustained one-way heading change into a single turn.
struct TurnDetector {
    static let minRate = 10.0      // degrees per second
    static let minAngle = 60.0
    static let minSpeed = 3.5
    static let maxGap = 3.0

    private var last: (time: Date, course: Double)?
    private var current: Turn?

    mutating func ingest(time: Date, course: Double?, speed: Double) -> Turn? {
        guard let course, speed >= Self.minSpeed else {
            last = nil
            return finish()
        }
        defer { last = (time, course) }
        guard let last else { return nil }
        let dt = time.timeIntervalSince(last.time)
        guard dt > 0, dt <= Self.maxGap else { return finish() }

        let change = Angle.difference(from: last.course, to: course)
        let rate = change / dt
        guard abs(rate) >= Self.minRate else { return finish() }

        var done: Turn?
        if let current, (current.angle > 0) != (change > 0) { done = finish() }
        let lateralG = speed * abs(rate).radians / 9.80665
        var turn = current ?? Turn(time: last.time, angle: 0, peakLateralG: 0, entrySpeed: speed)
        turn.angle += change
        turn.peakLateralG = max(turn.peakLateralG, lateralG)
        current = turn
        return done
    }

    mutating func finish() -> Turn? {
        defer { current = nil }
        guard let current, abs(current.angle) >= Self.minAngle else { return nil }
        return current
    }
}

/// Times standing starts up to each target speed.
struct LaunchTimer {
    static let standstill = 2.0
    static let timeout = 30.0

    let targets: [Double]
    private var start: Date?
    private var reached = 0
    private var last: (time: Date, speed: Double)?

    init(targets: [Double]) { self.targets = targets.sorted() }

    mutating func ingest(time: Date, speed: Double) -> [Launch] {
        defer { last = (time, speed) }
        guard speed >= Self.standstill else {
            start = nil
            reached = 0
            return []
        }
        guard let last, time.timeIntervalSince(last.time) <= 3 else {
            start = nil
            return []
        }
        // Interpolating the crossing beats the 1 Hz GPS interval.
        func crossing(_ target: Double) -> Date {
            let fraction = (target - last.speed) / max(0.01, speed - last.speed)
            return last.time.addingTimeInterval(time.timeIntervalSince(last.time) * min(1, max(0, fraction)))
        }
        if last.speed < Self.standstill {
            start = crossing(Self.standstill)
            reached = 0
        }
        guard let start else { return [] }
        var launches: [Launch] = []
        while reached < targets.count, speed >= targets[reached] {
            let duration = crossing(targets[reached]).timeIntervalSince(start)
            if duration <= Self.timeout {
                launches.append(Launch(time: start, target: targets[reached], duration: duration))
            }
            reached += 1
        }
        return launches
    }

    mutating func reset() {
        start = nil
        last = nil
        reached = 0
    }
}

/// A hard impact at speed followed by an abrupt stop.
struct FallDetector {
    static let impactG = 3.5
    static let minSpeed = 6.0
    static let stoppedSpeed = 1.5
    static let window = 6.0

    private var impact: Date?

    mutating func ingest(_ sample: MotionSample, speed: Double) {
        if sample.g >= Self.impactG, speed >= Self.minSpeed { impact = sample.time }
    }

    mutating func ingest(time: Date, speed: Double) -> Bool {
        guard let impact else { return false }
        if time.timeIntervalSince(impact) > Self.window {
            self.impact = nil
            return false
        }
        guard time > impact, speed <= Self.stoppedSpeed else { return false }
        self.impact = nil
        return true
    }
}
