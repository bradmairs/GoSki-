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

/// The most G held for three seconds. A wave slap lasts a few hundredths of a second and can read 8 g or more, and a
/// run of them can fill a second. So each half second is judged by its middle reading, which a slap can't move and the
/// dips in chop don't hide, and the lowest of those over three seconds is what was held.
struct HeldGMeter {
    static let hold = 3.0
    static let smoothing = 0.5
    /// Readings arrive 50 times a second. Judging ten times a second is close enough, for a fifth of the work.
    static let interval = 0.1
    /// A longer break than this between readings starts the three seconds again.
    static let maxGap = 0.2

    private(set) var highest: Double
    private var samples: [MotionSample] = []
    private var levels: [(time: Date, g: Double)] = []

    init(highest: Double = 0) { self.highest = highest }

    mutating func ingest(_ sample: MotionSample) {
        if let last = samples.last, !(0...Self.maxGap).contains(sample.time.timeIntervalSince(last.time)) { reset() }
        samples.append(sample)
        // Half a reading's slack throughout, as the times aren't exact.
        guard sample.time.timeIntervalSince(levels.last?.time ?? .distantPast) >= Self.interval - 0.01,
              sample.time.timeIntervalSince(samples[0].time) >= Self.smoothing - 0.03 else { return }
        samples.removeAll { sample.time.timeIntervalSince($0.time) > Self.smoothing }
        levels.append((sample.time, samples.map(\.g).sorted()[samples.count / 2]))
        levels.removeAll { sample.time.timeIntervalSince($0.time) > Self.hold }
        guard let first = levels.first, sample.time.timeIntervalSince(first.time) >= Self.hold - Self.interval - 0.01 else { return }
        highest = max(highest, levels.map(\.g).min() ?? 0)
    }

    /// Starts again, after a break in the readings.
    mutating func reset() {
        samples = []
        levels = []
    }
}

/// Finds turns: the heading swinging one way, tight or wide, until it steadies or comes back.
/// Judged over a few seconds, so one wobble from a wave or the GPS neither ends a turn nor makes one.
struct TurnDetector {
    static let startWindow = 2.0
    static let endWindow = 4.0
    /// Degrees per second. 5 is a 190 m radius at 60 km/h. Once turning, a slower swing still counts.
    static let startRate = 5.0
    static let keepRate = 3.0
    /// Swinging back this far, in degrees, ends a turn at once.
    static let maxReturn = 25.0
    static let wildAngle = 40.0
    static let minAngle = 60.0
    static let minSpeed = 3.5
    static let maxGap = 3.0

    /// `heading` keeps counting past 360.
    private typealias Sample = (time: Date, heading: Double, speed: Double)
    private var raw: [Sample] = []
    private var smooth: [Sample] = []
    private var current: (start: Sample, furthest: Sample, direction: Double, peakLateralG: Double)?

    mutating func ingest(time: Date, course: Double?, speed: Double) -> Turn? {
        var done: Turn?
        if let last = raw.last, time.timeIntervalSince(last.time) > Self.maxGap { done = finish() }
        // Hairpins are slow in the middle: a moment too slow to judge isn't the end of the turn.
        if speed < RideEngine.movingSpeed { return finish() ?? done }
        guard let course, speed >= Self.minSpeed else { return done }

        let heading = raw.last.map { $0.heading + Angle.difference(from: Angle.normalized($0.heading), to: course) } ?? course
        raw = raw.suffix(2) + [(time, heading, speed)]
        guard raw.count == 3 else {
            if smooth.isEmpty { smooth = raw }
            return done
        }
        // A single wild reading, far from those either side, is replaced by the middle of the three.
        let middle = raw.map(\.heading).sorted()[1]
        let now: Sample = (raw[1].time, abs(raw[1].heading - middle) > Self.wildAngle ? middle : raw[1].heading, raw[1].speed)
        smooth.append(now)
        smooth.removeAll { now.time.timeIntervalSince($0.time) > Self.endWindow + 0.1 }
        func rate(over seconds: TimeInterval) -> (base: Sample, rate: Double)? {
            guard let base = smooth.first(where: { now.time.timeIntervalSince($0.time) <= seconds + 0.1 }), now.time > base.time else { return nil }
            return (base, (now.heading - base.heading) / now.time.timeIntervalSince(base.time))
        }
        guard let recent = rate(over: Self.startWindow), let longer = rate(over: Self.endWindow) else { return done }
        let lateralG = now.speed * abs(recent.rate).radians / 9.80665

        var start = recent.base
        if var turn = current {
            if (now.heading - turn.furthest.heading) * turn.direction > 0 { turn.furthest = now }
            if recent.rate * turn.direction > 0 { turn.peakLateralG = max(turn.peakLateralG, lateralG) }
            current = turn
            let isReturning = (turn.furthest.heading - now.heading) * turn.direction >= Self.maxReturn
            guard isReturning || longer.rate * turn.direction < Self.keepRate else { return done }
            done = close() ?? done
            // Straight into a turn the other way: that one starts where this one peaked.
            if isReturning { start = turn.furthest }
        }
        if abs(recent.rate) >= Self.startRate { current = (start, now, recent.rate > 0 ? 1 : -1, lateralG) }
        return done
    }

    /// The turn being made right now, once it's far enough round to count.
    var inProgress: Turn? { current.flatMap(Self.turn) }

    mutating func finish() -> Turn? {
        defer {
            raw = []
            smooth = []
        }
        if let last = raw.last, let turn = current, (last.heading - turn.furthest.heading) * turn.direction > 0 { current?.furthest = last }
        return close()
    }

    private mutating func close() -> Turn? {
        defer { current = nil }
        return inProgress
    }

    private static func turn(_ current: (start: Sample, furthest: Sample, direction: Double, peakLateralG: Double)) -> Turn? {
        let angle = current.furthest.heading - current.start.heading
        guard angle * current.direction >= Self.minAngle else { return nil }
        return Turn(time: current.start.time, angle: angle, peakLateralG: current.peakLateralG, entrySpeed: current.start.speed)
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

/// A hard impact at speed followed by an abrupt stop. A watch that goes under with its rider loses GPS, so time without
/// readings doesn't count as riding on, and a long silence straight after an impact is taken for a stop.
struct FallDetector {
    static let impactG = 3.5
    static let minSpeed = 6.0
    static let stoppedSpeed = 1.5
    static let window = 6.0
    /// Readings further apart than this mean reception was lost.
    static let maxGap = 3.0
    /// Ridden on for longer than this after the impact, losing reception says nothing about a fall.
    static let maxRidden = 2.5
    static let silence = 30.0

    private var impact: Date?
    private var lastReading: Date?
    private var ridden = 0.0

    /// True when nothing has been heard for a while since an impact.
    mutating func ingest(_ sample: MotionSample, speed: Double) -> Bool {
        guard let lastReading else { return false }
        // Without reception the speed is an old one, and a swimmer's arm hits the water hard too.
        if sample.g >= Self.impactG, speed >= Self.minSpeed, sample.time.timeIntervalSince(lastReading) <= Self.maxGap {
            impact = sample.time
            ridden = 0
        }
        guard let impact, ridden <= Self.maxRidden,
              sample.time.timeIntervalSince(max(impact, lastReading)) >= Self.silence else { return false }
        self.impact = nil
        return true
    }

    mutating func ingest(time: Date, speed: Double) -> Bool {
        defer { lastReading = time }
        guard let impact, time > impact else { return false }
        let gap = time.timeIntervalSince(max(impact, lastReading ?? impact))
        if gap <= Self.maxGap { ridden += gap }
        if ridden > Self.window || (gap > Self.maxGap && ridden > Self.maxRidden) {
            self.impact = nil
            return false
        }
        guard speed <= Self.stoppedSpeed else { return false }
        self.impact = nil
        return true
    }
}
