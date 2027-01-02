import Foundation

/// Turns raw GPS, motion and heart-rate samples into a ride. No Apple frameworks, so it can be tested anywhere.
/// Not thread-safe: feed it from one thread.
public final class RideEngine {
    static let movingSpeed = 1.5
    static let maxAccuracy = 30.0
    static let maxPlausibleSpeed = 65.0
    static let maxPlausibleAcceleration = 12.0

    public let settings: RideSettings
    private var summary: RideSummary
    private var track: [TrackPoint] = []
    private var live = LiveSnapshot()

    private var segment = 0
    private var segmentStart: Date?
    private var accumulated: TimeInterval = 0
    private var previous: TrackPoint?
    private var rejected = 0
    /// Includes fixes while paused, which aren't recorded.
    private var lastFix: Date?
    private var recentSpeeds: [Double] = []

    private var jumpDetector = JumpDetector()
    private var turnDetector = TurnDetector()
    private var fallDetector = FallDetector()
    private var launchTimer: LaunchTimer
    private var slowZoneMonitor = SlowZoneMonitor()
    private var lapTimer: LapTimer
    private var towDetector = TowDetector()
    private var autoPauser = AutoPauser()
    /// Paused by standing still rather than by the rider, so moving off ends it.
    public private(set) var isAutoPaused = false
    /// The last reading at rest and those since. Recorded once the ski is clearly off, so a standing start is timed from standstill.
    private var heldFixes: [LocationFix] = []

    private var recentG: [Double] = []
    private var heldG = HeldGMeter()
    private var roughnessSum = 0.0
    private var roughnessCount = 0

    private var lastHeartRate: (time: Date, bpm: Double)?
    private var heartRateWeighted = 0.0
    private var heartRateSeconds = 0.0

    private var startingFuel: Double
    private var earlierEnergy = 0.0
    private var alerts: [RideAlert] = []
    private var raised: Set<RideAlert> = []

    public init(settings: RideSettings, source: RideSummary.Source, start: Date, fuelFraction: Double = 1) {
        self.settings = settings
        launchTimer = LaunchTimer(targets: settings.launchTargets)
        lapTimer = LapTimer(course: settings.mode == .laps ? settings.course : nil)
        startingFuel = settings.craft.tankCapacity * min(1, max(0, fuelFraction))
        summary = RideSummary(title: RideName.partOfDay(start), craftName: settings.craft.name, source: source, start: start, end: start)
        summary.mode = settings.mode
        summary.turnRule = RideSummary.currentTurnRule
        summary.skiID = settings.ski.id
        live.mode = settings.mode
        segmentStart = start
        live.fuelRemaining = startingFuel
        live.fuelFraction = fuelFraction
    }

    /// Carries on a ride that was cut off when the app stopped. Short gaps are bridged: the clock kept running and the
    /// next position shows how far the ski went. After a longer one the ride goes on as after a pause.
    public convenience init?(resuming checkpoint: Checkpoint, settings: RideSettings, at now: Date, hasWorkout: Bool = true) {
        guard let progress = checkpoint.progress else { return nil }
        let (saved, track) = (checkpoint.ride.summary, checkpoint.ride.track)
        var settings = settings
        settings.mode = saved.mode ?? .free
        if let id = saved.skiID, settings.skis.contains(where: { $0.id == id }) { settings.skiID = id }
        self.init(settings: settings, source: saved.source, start: saved.start)
        summary = saved
        self.track = track
        lapTimer = LapTimer(course: settings.mode == .laps ? saved.course ?? settings.course : nil, laps: saved.laps ?? [])
        startingFuel = progress.startingFuel
        heartRateWeighted = progress.heartRateWeighted
        heartRateSeconds = progress.heartRateSeconds
        roughnessSum = progress.roughnessSum
        roughnessCount = progress.roughnessCount
        accumulated = saved.activeDuration
        // A new workout counts calories from nothing.
        earlierEnergy = hasWorkout ? 0 : saved.activeEnergy ?? 0
        segment = progress.segment
        live.launchPoint = track.first?.coordinate
        live.position = track.last?.coordinate
        live.overboard = progress.overboard
        heldG = HeldGMeter(highest: saved.heldG3 ?? 0)
        // Already said before the interruption.
        let used = startingFuel > 0 ? saved.fuelUsed / startingFuel : 0
        if used >= 1.0 / 3 { raised.insert(.fuelTurnBack) }
        if used >= 2.0 / 3 { raised.insert(.fuelReserve) }
        if let place = live.position, let sunset = Sun.nextSunset(after: saved.end, at: place) {
            live.sunset = sunset
            if sunset.timeIntervalSince(saved.end) < 30 * 60 { raised.insert(.sunsetSoon) }
        }

        segmentStart = nil
        isAutoPaused = progress.isAutoPaused
        if !progress.isPaused {
            if now.timeIntervalSince(saved.end) <= Checkpoint.bridgedGap {
                segmentStart = saved.end
                // Cut off right after a pause, the last point is from before it: what lies between wasn't ridden.
                if track.last?.segment == segment { previous = track.last }
            } else {
                resume(at: now)
            }
        }
        alerts.append(.resumed)
    }

    public var isPaused: Bool { segmentStart == nil }

    // MARK: Input

    public func ingest(_ fix: LocationFix) {
        // One number that isn't one would make the whole ride impossible to save.
        guard [fix.coordinate.latitude, fix.coordinate.longitude, fix.speed, fix.course].allSatisfy(\.isFinite),
              fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= Self.maxAccuracy,
              fix.time >= summary.start.addingTimeInterval(-2),
              // A reading from before a pause can still turn up after it.
              fix.time > (track.last?.time ?? .distantPast) else { return }

        if isPaused {
            lastFix = fix.time
            // Navigation still works while paused; nothing is recorded.
            live.position = fix.coordinate
            live.course = fix.course >= 0 ? fix.course : nil
            live.hasGPS = true
            guard isAutoPaused, fix.time > heldFixes.last?.time ?? .distantPast else { return }
            if fix.speed < AutoPauser.startSpeed { heldFixes = [] }
            heldFixes.append(fix)
            guard autoPauser.shouldResume(speed: fix.speed) else { return }
            let held = heldFixes
            resume(at: held[0].time)
            held.forEach(ingest)
            return
        }

        var step = 0.0
        var dt = 0.0
        if let previous {
            dt = fix.time.timeIntervalSince(previous.time)
            step = previous.coordinate.distance(to: fix.coordinate)
            if step / dt > Self.maxPlausibleSpeed {
                rejected += 1
                guard rejected > 3 else { return }
                // It was the old position that was wrong: re-anchor without counting the leap.
                step = 0
            }
        }
        rejected = 0
        lastFix = fix.time

        var speed = fix.speed
        let isSpike = previous.map { dt < 5 && speed - $0.speed > Self.maxPlausibleAcceleration * dt } ?? false
        let isMeasured = speed >= 0 && speed <= Self.maxPlausibleSpeed && !isSpike
        if !isMeasured {
            speed = dt > 0 ? step / dt : 0
        } else if let previous, dt <= 3 {
            // With poor reception the position wanders far more than the speed does. Don't count the wandering.
            step = min(step, (speed + previous.speed) / 2 * dt * 1.1 + 0.5)
        }

        // Rounded well below what GPS can tell, which makes ride files about a fifth smaller.
        speed = speed.rounded(places: 2)
        let place = fix.coordinate.rounded
        let course = Analysis.course(fix.course >= 0 ? fix.course : nil, from: previous, to: place, speed: speed)
        let point = TrackPoint(time: fix.time, coordinate: place, speed: speed, course: course?.rounded(places: 1),
                               heartRate: currentHeartRate(at: fix.time), segment: segment)
        track.append(point)
        previous = point

        // Ridden without reception: the ground covered and the time it took both count, whatever the speed is now.
        let crossedGap = dt > 10 && step / dt >= Self.movingSpeed
        // Below this GPS wander would add phantom distance while drifting.
        if speed >= 0.5 || crossedGap { summary.distance += step }
        if speed >= Self.movingSpeed || crossedGap { summary.movingDuration += crossedGap ? dt : min(dt, 10) }
        // A time gap still burned fuel, but don't extrapolate one fast reading over minutes.
        summary.fuelUsed = min(startingFuel, summary.fuelUsed + settings.craft.burnPerHour(at: speed) * min(dt, 60) / 3600)

        // Median of three so one bad reading can't set a top speed. Nor can a position still settling after a start:
        // only speeds the GPS measured count.
        if isMeasured { recentSpeeds = recentSpeeds.suffix(2) + [speed] }
        if recentSpeeds.count == 3 { summary.topSpeed = max(summary.topSpeed, recentSpeeds.sorted()[1]) }

        if live.launchPoint == nil { live.launchPoint = fix.coordinate }
        let fromLaunch = live.launchPoint!.distance(to: fix.coordinate)
        summary.furthestFromLaunch = max(summary.furthestFromLaunch, fromLaunch)

        if let turn = turnDetector.ingest(time: point.time, course: point.course, speed: point.speed) { summary.turns.append(turn) }
        summary.launches += launchTimer.ingest(time: fix.time, speed: speed)
        if fallDetector.ingest(time: fix.time, speed: speed) {
            noteFall(at: fix.coordinate, time: fix.time)
        }

        let zone = slowZoneMonitor.ingest(time: fix.time, place: fix.coordinate, speed: speed, zones: settings.slowZones)
        live.slowZone = zone.zone
        live.isOverZoneLimit = zone.zone.map { speed > $0.limit } ?? false
        if zone.warn, let name = zone.zone?.name { alerts.append(.slowZone(name: name)) }

        switch settings.mode {
        case .free: break
        case .laps:
            if let (lap, isBest) = lapTimer.ingest(time: fix.time, place: fix.coordinate, speed: speed, step: step) {
                alerts.append(.lap(number: lapTimer.laps.count, duration: lap.duration, isBest: isBest))
            }
        case .tow:
            if let run = towDetector.ingest(time: fix.time, speed: speed, step: step) { addTowRun(run) }
        }

        live.position = fix.coordinate
        live.course = course
        live.speed = speed
        live.hasGPS = true
        if live.sunset == nil { live.sunset = Sun.nextSunset(after: fix.time, at: fix.coordinate) }
        checkAlerts(time: fix.time, speed: speed, fromLaunch: fromLaunch)

        // A race clock never stops.
        if settings.autoPause, settings.mode != .laps, autoPauser.shouldPause(time: fix.time, speed: speed) {
            pause(at: fix.time)
            isAutoPaused = true
            // Already recorded at this moment, so a hair later.
            var rest = fix
            rest.time.addTimeInterval(0.01)
            heldFixes = [rest]
            autoPauser.reset()
        }
    }

    public func ingest(_ sample: MotionSample) {
        guard !isPaused, sample.g.isFinite else { return }
        let speed = previous?.speed ?? 0

        heldG.ingest(sample)
        if heldG.highest > 0 { summary.heldG3 = heldG.highest }
        // The hardest split-second hit, kept with the ride.
        recentG = recentG.suffix(2) + [sample.g]
        if recentG.count == 3 { summary.maxG = max(summary.maxG, recentG.reduce(0, +) / 3) }
        if speed >= Self.movingSpeed {
            roughnessSum += pow(sample.g - 1, 2)
            roughnessCount += 1
        }

        if fallDetector.ingest(sample, speed: speed), let position = live.position { noteFall(at: position, time: sample.time) }
        if let hit = jumpDetector.ingest(sample, speed: speed) {
            let jump = Jump(time: hit.time, airtime: hit.airtime, landingG: hit.landingG, speed: hit.speed, coordinate: previous?.coordinate)
            summary.jumps.append(jump)
            if settings.jumpHaptics { alerts.append(.jump(airtime: jump.airtime)) }
        }
    }

    public func ingest(heartRate bpm: Double, at time: Date) {
        guard bpm > 0, bpm.isFinite else { return }
        defer { lastHeartRate = (time, bpm) }
        live.heartRate = bpm
        live.zone = HeartRateZones.zone(for: bpm, max: settings.maxHeartRate)
        guard !isPaused else { return }
        summary.maxHeartRate = max(summary.maxHeartRate ?? 0, bpm)
        if let last = lastHeartRate, time > last.time {
            let dt = min(15, time.timeIntervalSince(last.time))
            summary.zoneSeconds[HeartRateZones.zone(for: bpm, max: settings.maxHeartRate)] += dt
            heartRateWeighted += bpm * dt
            heartRateSeconds += dt
        }
        if settings.highHeartRateAlert { raise(.highHeartRate, when: bpm >= settings.maxHeartRate * 0.95, clearWhen: bpm < settings.maxHeartRate * 0.9) }
    }

    public func update(activeEnergy kilocalories: Double) {
        if kilocalories.isFinite { summary.activeEnergy = earlierEnergy + kilocalories }
    }

    public func pause(at time: Date) {
        guard let segmentStart else { return }
        accumulated += max(0, time.timeIntervalSince(segmentStart))
        self.segmentStart = nil
        if let turn = turnDetector.finish() { summary.turns.append(turn) }
        if let run = towDetector.finish() { addTowRun(run) }
        lapTimer.cancelLap()
        live.speed = 0
    }

    public func resume(at time: Date) {
        guard isPaused else { return }
        segmentStart = time
        isAutoPaused = false
        heldFixes = []
        autoPauser.reset()
        segment += 1
        previous = nil
        lastHeartRate = nil
        recentSpeeds = []
        recentG = []
        heldG.reset()
        jumpDetector = JumpDetector()
        turnDetector = TurnDetector()
        fallDetector = FallDetector()
        launchTimer.reset()
    }

    /// Drops a marker at the latest position. Returns nil without a GPS fix.
    @discardableResult
    public func mark(_ kind: Waypoint.Kind, at time: Date) -> Waypoint? {
        guard let position = live.position else { return nil }
        return addWaypoint(kind, at: position, time: time)
    }

    /// Makes this spot and direction of travel the start/finish line. Returns false if there's no usable heading.
    @discardableResult
    public func setStartLine(at time: Date) -> Bool {
        guard settings.mode == .laps, !isPaused, let point = previous, let course = point.course,
              point.speed >= Self.movingSpeed, time.timeIntervalSince(point.time) < 5 else { return false }
        lapTimer.setLine(at: point.coordinate, heading: course, time: point.time, name: "Course \(settings.courses.count + 1)")
        return true
    }

    public func clearOverboard() { live.overboard = nil }

    // MARK: Output

    public func snapshot(at time: Date) -> LiveSnapshot {
        var s = live
        s.isPaused = isPaused
        s.isAutoPaused = isAutoPaused
        s.elapsed = elapsed(at: time)
        s.topSpeed = summary.topSpeed
        s.averageSpeed = summary.averageMovingSpeed
        s.distance = summary.distance
        s.activeEnergy = summary.activeEnergy
        s.jumpCount = summary.jumps.count
        s.lastJump = summary.jumps.last
        // Counts the turn being made too, so donuts add up as they're ridden.
        let turning = turnDetector.inProgress
        s.turnCount = summary.turns.count + (turning == nil ? 0 : 1)
        s.donutCount = summary.donuts + (turning?.donuts ?? 0)
        s.maxG = summary.heldG3 ?? 0
        s.fuelRemaining = startingFuel - summary.fuelUsed
        s.fuelFraction = settings.craft.tankCapacity > 0 ? s.fuelRemaining / settings.craft.tankCapacity : 0
        s.hasCourse = lapTimer.course != nil
        s.lapCount = lapTimer.laps.count
        s.lastLap = lapTimer.laps.last?.duration
        s.bestLap = lapTimer.course?.best?.duration
        s.lapElapsed = isPaused ? nil : lapTimer.start.map { max(0, time.timeIntervalSince($0)) }
        s.lapDelta = lapTimer.current?.delta
        s.towCount = summary.towRuns?.count ?? 0
        s.lastTow = summary.towRuns?.last
        s.towElapsed = towDetector.current.map { max(0, time.timeIntervalSince($0.start)) }
        // A wrist under water loses GPS: don't keep showing the last speed.
        if let last = lastFix, time.timeIntervalSince(last) > 8 {
            s.speed = 0
            s.hasGPS = false
        }
        if let last = lastHeartRate?.time, time.timeIntervalSince(last) > 30 {
            s.heartRate = nil
            s.zone = nil
        }
        return s
    }

    public func drainAlerts() -> [RideAlert] {
        defer { alerts = [] }
        return alerts
    }

    /// The ride so far. Doesn't change state, so it also serves for crash-recovery checkpoints.
    public func ride(endingAt time: Date) -> Ride {
        var s = summary
        s.end = time
        s.activeDuration = elapsed(at: time)
        var turns = turnDetector
        if let turn = turns.finish() { s.turns.append(turn) }
        if settings.mode == .laps {
            s.laps = lapTimer.laps
            s.course = lapTimer.course
        }
        var tow = towDetector
        if let run = tow.finish() { s.towRuns = (s.towRuns ?? []) + [run] }
        // Measured by position, so poor reception could put it above the top speed.
        s.bestTenSeconds = min(s.topSpeed, Analysis.bestAverageSpeed(track, over: 10))
        if heartRateSeconds > 0 { s.averageHeartRate = heartRateWeighted / heartRateSeconds }
        // Ten seconds of motion at 50 Hz is the least worth judging the water on.
        if roughnessCount >= 500 { s.waterFeel = WaterFeel(roughness: (roughnessSum / Double(roughnessCount)).squareRoot()) }
        return Ride(summary: s, track: track)
    }

    public func checkpoint(at time: Date) -> Checkpoint {
        Checkpoint(ride: ride(endingAt: time), progress: Checkpoint.Progress(
            startingFuel: startingFuel, heartRateWeighted: heartRateWeighted, heartRateSeconds: heartRateSeconds,
            roughnessSum: roughnessSum, roughnessCount: roughnessCount, overboard: live.overboard, segment: segment, isPaused: isPaused, isAutoPaused: isAutoPaused))
    }

    // MARK: Helpers

    private func noteFall(at place: Coordinate, time: Date) {
        addWaypoint(.possibleFall, at: place, time: time)
        alerts.append(.possibleFall)
    }

    private func addTowRun(_ run: TowRun) {
        summary.towRuns = (summary.towRuns ?? []) + [run]
        alerts.append(.towRun(number: summary.towRuns?.count ?? 1, duration: run.duration))
    }

    private func elapsed(at time: Date) -> TimeInterval {
        accumulated + (segmentStart.map { max(0, time.timeIntervalSince($0)) } ?? 0)
    }

    private func currentHeartRate(at time: Date) -> Double? {
        guard let last = lastHeartRate, abs(time.timeIntervalSince(last.time)) <= 15 else { return nil }
        return last.bpm
    }

    @discardableResult
    private func addWaypoint(_ kind: Waypoint.Kind, at coordinate: Coordinate, time: Date) -> Waypoint {
        let waypoint = Waypoint(kind: kind, time: time, coordinate: coordinate)
        summary.waypoints.append(waypoint)
        if kind != .pin { live.overboard = waypoint }
        return waypoint
    }

    private func checkAlerts(time: Date, speed: Double, fromLaunch: Double) {
        if let limit = settings.speedLimit {
            raise(.overSpeed, when: speed > limit, clearWhen: speed < limit * 0.9)
        }
        if let limit = settings.maxDistanceFromLaunch {
            raise(.farFromLaunch, when: fromLaunch > limit, clearWhen: fromLaunch < limit * 0.9)
        }
        if settings.turnBackAlert, startingFuel > 0 {
            let needed = FuelRange.needed(metres: fromLaunch, averageSpeed: summary.averageMovingSpeed, craft: settings.craft)
            let left = startingFuel - summary.fuelUsed
            let isTight = FuelRange.isTight(left: left, metres: fromLaunch, averageSpeed: summary.averageMovingSpeed, craft: settings.craft)
            live.isFuelTight = isTight || (live.isFuelTight == true && fromLaunch > FuelRange.nearby && left < needed * FuelRange.margin * 1.25)
            raise(.turnBack, when: isTight, clearWhen: live.isFuelTight == false)
        } else {
            live.isFuelTight = nil
        }
        if settings.fuelAlerts, startingFuel > 0 {
            // Boaters' rule of thirds: a third out, a third back, a third in reserve.
            let used = summary.fuelUsed / startingFuel
            raise(.fuelTurnBack, when: used >= 1.0 / 3, clearWhen: false)
            raise(.fuelReserve, when: used >= 2.0 / 3, clearWhen: false)
        }
        if settings.sunsetAlert, let sunset = live.sunset {
            raise(.sunsetSoon, when: sunset.timeIntervalSince(time) < 30 * 60, clearWhen: false)
        }
    }

    /// Raises once, then stays quiet until the condition has clearly passed.
    private func raise(_ alert: RideAlert, when condition: Bool, clearWhen clear: Bool) {
        if condition {
            if raised.insert(alert).inserted { alerts.append(alert) }
        } else if clear {
            raised.remove(alert)
        }
    }
}
