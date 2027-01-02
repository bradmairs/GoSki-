import XCTest
@testable import GoSkiKit

private let t0 = Date(timeIntervalSince1970: 1_750_000_000)
private let dock = Coordinate(latitude: 25.76, longitude: -80.14)

final class GeoTests: XCTestCase {
    func testDistanceBearingAndMoveAgree() {
        let there = dock.moved(metres: 1000, bearing: 135)
        XCTAssertEqual(dock.distance(to: there), 1000, accuracy: 0.5)
        XCTAssertEqual(dock.bearing(to: there), 135, accuracy: 0.1)
    }

    func testMapsURL() {
        XCTAssertEqual(dock.mapsURL.absoluteString, "https://maps.apple.com/?ll=25.76000,-80.14000&q=25.76000,-80.14000")
    }

    func testAngleDifferenceWrapsThroughNorth() {
        XCTAssertEqual(Angle.difference(from: 350, to: 10), 20)
        XCTAssertEqual(Angle.difference(from: 10, to: 350), -20)
        XCTAssertEqual(Angle.compassPoint(359), "N")
    }

    func testSunset() throws {
        let iso = ISO8601DateFormatter()
        let cases: [(String, Coordinate, String)] = [
            ("2024-06-21T12:00:00Z", Coordinate(latitude: 51.5, longitude: -0.12), "2024-06-21T20:21:00Z"),
            ("2024-12-21T03:00:00Z", Coordinate(latitude: -33.87, longitude: 151.21), "2024-12-21T09:05:00Z"),
            // Local afternoon whose sunset falls on the next UTC day.
            ("2024-07-04T20:00:00Z", Coordinate(latitude: 25.76, longitude: -80.19), "2024-07-05T00:15:00Z"),
            // Just after sunset the answer is tomorrow's.
            ("2024-06-21T21:00:00Z", Coordinate(latitude: 51.5, longitude: -0.12), "2024-06-22T20:22:00Z"),
        ]
        for (now, place, expected) in cases {
            let set = try XCTUnwrap(Sun.nextSunset(after: iso.date(from: now)!, at: place))
            XCTAssertEqual(set.timeIntervalSince(iso.date(from: expected)!), 0, accuracy: 240, now)
        }
        XCTAssertNil(Sun.nextSunset(after: iso.date(from: "2024-06-21T12:00:00Z")!, at: Coordinate(latitude: 78, longitude: 15)))
    }

    func testUnits() {
        XCTAssertEqual(RideSettings().units, .metric)
        XCTAssertEqual(UnitSystem.imperial.speed(10), 22.37, accuracy: 0.01)
        XCTAssertEqual(UnitSystem.nautical.metresPerSecond(fromSpeed: 1), 0.5144, accuracy: 0.001)
        XCTAssertEqual(Format.duration(3723), "1:02:03")
        XCTAssertEqual(Format.duration(59.9), "0:59")
    }
}

final class EngineTests: XCTestCase {
    /// Rides for `speeds.count` seconds at 1 Hz.
    private func drive(_ engine: RideEngine, from start: Coordinate = dock, at: Date = t0, speeds: [Double], course: (Int) -> Double = { _ in 90 }) -> Coordinate {
        var p = start
        for (i, v) in speeds.enumerated() {
            if i > 0 { p = p.moved(metres: v, bearing: course(i)) }
            engine.ingest(LocationFix(time: at.addingTimeInterval(Double(i)), coordinate: p, speed: v, course: course(i), horizontalAccuracy: 5))
        }
        return p
    }

    private func engine(_ change: (inout RideSettings) -> Void = { _ in }) -> RideEngine {
        var s = RideSettings()
        change(&s)
        return RideEngine(settings: s, source: .watch, start: t0)
    }

    func testSteadyRun() {
        let e = engine()
        _ = drive(e, speeds: Array(repeating: 10, count: 61))
        let s = e.ride(endingAt: t0.addingTimeInterval(60)).summary
        XCTAssertEqual(s.distance, 600, accuracy: 1)
        XCTAssertEqual(s.topSpeed, 10)
        XCTAssertEqual(s.averageMovingSpeed, 10, accuracy: 0.1)
        XCTAssertEqual(s.bestTenSeconds, 10, accuracy: 0.05)
        XCTAssertEqual(s.activeDuration, 60)
        XCTAssertEqual(e.snapshot(at: t0.addingTimeInterval(60)).averageSpeed, 10, accuracy: 0.1)
    }

    func testBadFixesDoNotCorruptTheRide() {
        let e = engine()
        let p = drive(e, speeds: Array(repeating: 10, count: 10))
        // Position leap, Doppler spike, poor accuracy, stale timestamp.
        e.ingest(LocationFix(time: t0.addingTimeInterval(10), coordinate: p.moved(metres: 5000, bearing: 0), speed: 10, course: 90, horizontalAccuracy: 5))
        e.ingest(LocationFix(time: t0.addingTimeInterval(11), coordinate: p.moved(metres: 20, bearing: 90), speed: 55, course: 90, horizontalAccuracy: 5))
        e.ingest(LocationFix(time: t0.addingTimeInterval(12), coordinate: p.moved(metres: 300, bearing: 0), speed: 10, course: 90, horizontalAccuracy: 200))
        e.ingest(LocationFix(time: t0.addingTimeInterval(5), coordinate: p, speed: 10, course: 90, horizontalAccuracy: 5))
        let ride = e.ride(endingAt: t0.addingTimeInterval(12))
        XCTAssertEqual(ride.summary.distance, 110, accuracy: 1)
        XCTAssertEqual(ride.summary.topSpeed, 10, accuracy: 0.1)
        XCTAssertEqual(ride.track.count, 11)
    }

    func testReanchorsWhenFirstFixWasWrong() {
        let e = engine()
        e.ingest(LocationFix(time: t0, coordinate: dock.moved(metres: 50_000, bearing: 0), speed: 0, course: -1, horizontalAccuracy: 5))
        _ = drive(e, at: t0.addingTimeInterval(1), speeds: Array(repeating: 10, count: 14))
        XCTAssertEqual(e.ride(endingAt: t0.addingTimeInterval(15)).summary.distance, 100, accuracy: 1)
    }

    func testDriftingAddsNoDistance() {
        let e = engine()
        for i in 0..<120 {
            e.ingest(LocationFix(time: t0.addingTimeInterval(Double(i)), coordinate: dock.moved(metres: 3, bearing: Double(i * 77)), speed: 0.1, course: -1, horizontalAccuracy: 5))
        }
        XCTAssertEqual(e.ride(endingAt: t0.addingTimeInterval(120)).summary.distance, 0)
    }

    func testPauseExcludesTimeAndDistance() {
        let e = engine()
        let p = drive(e, speeds: Array(repeating: 10, count: 11))
        e.pause(at: t0.addingTimeInterval(10))
        e.ingest(LocationFix(time: t0.addingTimeInterval(50), coordinate: p.moved(metres: 400, bearing: 0), speed: 10, course: 0, horizontalAccuracy: 5))
        e.resume(at: t0.addingTimeInterval(110))
        _ = drive(e, from: p.moved(metres: 1000, bearing: 0), at: t0.addingTimeInterval(110), speeds: Array(repeating: 10, count: 11))
        let ride = e.ride(endingAt: t0.addingTimeInterval(120))
        XCTAssertEqual(ride.summary.distance, 200, accuracy: 1)
        XCTAssertEqual(ride.summary.activeDuration, 20)
        XCTAssertEqual(Set(ride.track.map(\.segment)), [0, 1])
    }

    private func motion(_ e: RideEngine, from: Double, _ parts: [(g: Double, seconds: Double)]) {
        var t = from
        for part in parts {
            for _ in 0..<Int((part.seconds * 50).rounded()) {
                e.ingest(MotionSample(time: t0.addingTimeInterval(t), g: part.g))
                t += 0.02
            }
        }
    }

    func testJump() throws {
        let e = engine()
        _ = drive(e, speeds: Array(repeating: 15, count: 11))
        motion(e, from: 10, [(1, 0.5), (0.1, 0.4), (0.6, 0.04), (0.1, 0.36), (3, 0.06), (1, 1)])
        let jumps = e.ride(endingAt: t0.addingTimeInterval(13)).summary.jumps
        XCTAssertEqual(jumps.count, 1)
        let jump = try XCTUnwrap(jumps.first)
        XCTAssertEqual(jump.airtime, 0.8, accuracy: 0.05)
        XCTAssertEqual(jump.height, 0.78, accuracy: 0.1)
        XCTAssertEqual(e.drainAlerts().count, 1)
        XCTAssertTrue(e.drainAlerts().isEmpty)
    }

    func testNotJumps() {
        let still = engine()
        _ = drive(still, speeds: Array(repeating: 0, count: 5))
        motion(still, from: 4, [(0.1, 0.8), (3, 0.06)])   // arm flail at the dock
        XCTAssertTrue(still.ride(endingAt: t0).summary.jumps.isEmpty)

        let moving = engine()
        _ = drive(moving, speeds: Array(repeating: 15, count: 5))
        motion(moving, from: 4, [(0.1, 0.1), (3, 0.06), (1, 1), (0.1, 0.8), (1, 1), (3, 0.1)])   // chop, then no landing
        XCTAssertTrue(moving.ride(endingAt: t0).summary.jumps.isEmpty)
    }

    func testTurnsAndDonuts() {
        let e = engine()
        // 90° right, straight, 360° left, straight.
        let rates = Array(repeating: 0.0, count: 5) + Array(repeating: 30.0, count: 3) + Array(repeating: 0, count: 5)
            + Array(repeating: -45.0, count: 8) + Array(repeating: 0, count: 5)
        var (c, courses) = (0.0, [Double]())
        for r in rates { c = Angle.normalized(c + r); courses.append(c) }
        _ = drive(e, speeds: Array(repeating: 10, count: rates.count)) { courses[$0] }
        let s = e.ride(endingAt: t0.addingTimeInterval(30)).summary
        XCTAssertEqual(s.turns.map { $0.angle.rounded() }, [90, -360])
        XCTAssertEqual(s.donuts, 1)
        XCTAssertEqual(s.turns[1].peakLateralG, 0.80, accuracy: 0.01)
    }

    func testLaunchTiming() throws {
        let e = engine { $0.units = .metric }
        // 4 m/s² from rest: 2 m/s at 0.5 s, 50 km/h (13.89 m/s) at 3.47 s.
        _ = drive(e, speeds: [0, 0, 0] + (1...8).map { Double($0) * 4 })
        let s = e.ride(endingAt: t0.addingTimeInterval(11)).summary
        let launch = try XCTUnwrap(s.bestLaunch(to: UnitSystem.metric.metresPerSecond(fromSpeed: 50)))
        XCTAssertEqual(launch.duration, 2.97, accuracy: 0.02)
        XCTAssertEqual(s.launches.count, 2)
    }

    func testRollingAccelerationIsNotALaunch() {
        let e = engine()
        _ = drive(e, speeds: [8, 8, 12, 16, 20, 24])
        XCTAssertTrue(e.ride(endingAt: t0).summary.launches.isEmpty)
    }

    func testFallMarksPosition() {
        let e = engine()
        let p = drive(e, speeds: Array(repeating: 15, count: 11))
        motion(e, from: 10, [(5, 0.06)])
        e.ingest(LocationFix(time: t0.addingTimeInterval(12), coordinate: p.moved(metres: 10, bearing: 90), speed: 0.5, course: -1, horizontalAccuracy: 8))
        XCTAssertEqual(e.drainAlerts(), [.possibleFall])
        XCTAssertEqual(e.snapshot(at: t0.addingTimeInterval(12)).overboard?.kind, .possibleFall)

        // A hard landing that keeps moving is not a fall.
        let ok = engine()
        _ = drive(ok, speeds: Array(repeating: 15, count: 11))
        motion(ok, from: 10, [(5, 0.06)])
        _ = drive(ok, from: p, at: t0.addingTimeInterval(11), speeds: Array(repeating: 15, count: 10))
        XCTAssertTrue(ok.drainAlerts().isEmpty)
    }

    func testSpeedAlertHasHysteresis() {
        let e = engine { $0.speedLimit = 10 }
        _ = drive(e, speeds: [9, 11, 9.5, 11, 8, 11])
        XCTAssertEqual(e.drainAlerts(), [.overSpeed, .overSpeed])
    }

    func testFuelThirds() {
        let e = engine { $0.craft.tankCapacity = 10; $0.craft.fullBurn = 60; $0.craft.maxSpeed = 20; $0.sunsetAlert = false; $0.turnBackAlert = false }
        _ = drive(e, speeds: Array(repeating: 20, count: 421))   // 1 L a minute
        XCTAssertEqual(e.drainAlerts(), [.fuelTurnBack, .fuelReserve])
        XCTAssertEqual(e.snapshot(at: t0.addingTimeInterval(420)).fuelRemaining, 3, accuracy: 0.01)
    }

    func testHeartRate() {
        let e = engine { $0.maxHeartRate = 200 }
        for (i, bpm) in [110.0, 110, 150, 190].enumerated() { e.ingest(heartRate: bpm, at: t0.addingTimeInterval(Double(i) * 10)) }
        let s = e.ride(endingAt: t0.addingTimeInterval(30)).summary
        XCTAssertEqual(s.zoneSeconds, [10, 0, 10, 0, 10])
        XCTAssertEqual(s.averageHeartRate!, 150, accuracy: 0.01)
        XCTAssertEqual(s.maxHeartRate, 190)
        XCTAssertNotNil(e.snapshot(at: t0.addingTimeInterval(31)).heartRate)
        XCTAssertNil(e.snapshot(at: t0.addingTimeInterval(90)).heartRate)
    }

    func testBodyEstimates() {
        XCTAssertEqual(HeartRateZones.estimatedMax(age: 40), 180)
        XCTAssertEqual(Energy.jetSkiing(kilograms: 80, duration: 1800), 240)
    }

    func testSpeedGoesStaleWithoutGPS() {
        let e = engine()
        _ = drive(e, speeds: Array(repeating: 10, count: 5))
        XCTAssertEqual(e.snapshot(at: t0.addingTimeInterval(6)).speed, 10)
        XCTAssertEqual(e.snapshot(at: t0.addingTimeInterval(20)).speed, 0)
        XCTAssertFalse(e.snapshot(at: t0.addingTimeInterval(20)).hasGPS)
    }
}

final class AnalysisTests: XCTestCase {
    func testSpeedRunsAndThinning() {
        let ride = DemoRide.make(start: t0)
        let runs = Analysis.speedRuns(ride.track, threshold: 15)
        XCTAssertGreaterThan(runs.count, 5)
        XCTAssertEqual(runs.map(\.topSpeed), runs.map(\.topSpeed).sorted(by: >))
        let thin = Analysis.thinned(ride.track, limit: 200)
        XCTAssertLessThanOrEqual(thin.count, 202)
        XCTAssertEqual(thin.last, ride.track.last)
    }

    func testColouredSectionsBreakAtPauses() {
        func p(_ i: Int, _ segment: Int, _ speed: Double) -> TrackPoint {
            TrackPoint(time: t0.addingTimeInterval(Double(i)), coordinate: dock.moved(metres: Double(i) * 10, bearing: 0), speed: speed, course: 0, heartRate: nil, segment: segment)
        }
        let sections = Analysis.colouredSections([p(0, 0, 10), p(1, 0, 10), p(2, 0, 10), p(3, 1, 10), p(4, 1, 10), p(5, 1, 1)], buckets: 5)
        XCTAssertEqual(sections.map(\.bucket), [4, 4, 0])
        XCTAssertEqual(sections.map(\.points.count), [3, 2, 2])
    }

    func testNearestPoint() {
        let track = DemoRide.make(start: t0, minutes: 4).track
        XCTAssertEqual(Analysis.nearest(in: track, to: t0.addingTimeInterval(60.4))?.time, t0.addingTimeInterval(60))
        XCTAssertEqual(Analysis.nearest(in: track, to: t0.addingTimeInterval(60.6))?.time, t0.addingTimeInterval(61))
        XCTAssertEqual(Analysis.nearest(in: track, to: .distantPast), track.first)
        XCTAssertEqual(Analysis.nearest(in: track, to: .distantFuture), track.last)
        XCTAssertNil(Analysis.nearest(in: [], to: t0))
    }

    func testDemoRideExercisesEverything() {
        let s = DemoRide.make(start: t0).summary
        XCTAssertGreaterThan(s.jumps.count, 5)
        XCTAssertGreaterThan(s.donuts, 2)
        XCTAssertFalse(s.launches.isEmpty)
        XCTAssertNotNil(s.waterFeel)
        XCTAssertNotNil(s.averageHeartRate)
        let bests = PersonalBests([s], units: .metric)
        XCTAssertEqual(bests.topSpeed?.id, s.id)
        XCTAssertFalse(bests.bestLaunches.isEmpty)
    }

    func testConditions() throws {
        let weather = Data(#"{"current":{"time":"2025-06-01T12:00","interval":900,"temperature_2m":27.1,"wind_speed_10m":7.0,"wind_gusts_10m":9.0,"wind_direction_10m":90}}"#.utf8)
        let marine = Data(#"{"current":{"time":"2025-06-01T12:00","wave_height":0.4,"wave_period":null}}"#.utf8)
        let c = try Conditions(weather: weather, marine: marine)
        XCTAssertEqual(c.waveHeight, 0.4)
        XCTAssertNil(c.wavePeriod)
        XCTAssertEqual(c.rating, .caution)
        XCTAssertNil(try Conditions(weather: weather, marine: Data(#"{"error":true}"#.utf8)).waveHeight)
        XCTAssertThrowsError(try Conditions(weather: Data("{}".utf8), marine: nil))
    }
}

final class StorageTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    func testRoundTripRebuildAndDelete() throws {
        let store = try RideStore(directory: directory)
        let old = DemoRide.make(start: t0, minutes: 4)
        let new = DemoRide.make(start: t0.addingTimeInterval(9000), minutes: 4)
        try store.save(old)
        try store.save(new)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("\(old.id).summary"))
        XCTAssertEqual(store.summaries().map(\.id), [new.id, old.id])
        XCTAssertEqual(try store.load(old.id).track.count, old.track.count)
        try store.delete(new.id)
        XCTAssertEqual(store.summaries().map(\.id), [old.id])
    }

    func testCheckpointRecovery() throws {
        let store = try RideStore(directory: directory)
        XCTAssertNil(store.recoverCheckpoint())
        let ride = DemoRide.make(start: t0, minutes: 4)
        try store.saveCheckpoint(Checkpoint(finished: ride))
        XCTAssertTrue(store.summaries().isEmpty)
        XCTAssertEqual(store.recoverCheckpoint()?.id, ride.id)
        XCTAssertEqual(store.summaries().count, 1)
        XCTAssertNil(store.recoverCheckpoint())
    }

    func testGPX() throws {
        var ride = DemoRide.make(start: t0, minutes: 4)
        ride.summary.title = "Dawn & <friends>"
        ride.track[100...].indices.forEach { ride.track[$0].segment = 1 }
        ride.summary.waypoints = [Waypoint(kind: .overboard, time: t0, coordinate: dock)]
        let gpx = GPX.export(ride)
        XCTAssertTrue(gpx.contains("Dawn &amp; &lt;friends&gt;"))
        XCTAssertEqual(gpx.components(separatedBy: "<trkseg>").count, 3)
        XCTAssertEqual(gpx.components(separatedBy: "</trkseg>").count, 3)
        XCTAssertEqual(gpx.components(separatedBy: "<trkpt ").count, ride.track.count + 1)
    }
}
