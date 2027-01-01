import XCTest
@testable import GoSkiKit

final class ResumeTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    let launch = Coordinate(latitude: 25.76, longitude: -80.14)

    /// Rides due north at 10 m/s, one fix a second.
    func ride(_ engine: RideEngine, _ seconds: Range<Int>) {
        for i in seconds {
            let time = t0.addingTimeInterval(Double(i))
            engine.ingest(heartRate: 120, at: time)
            engine.ingest(LocationFix(time: time, coordinate: launch.moved(metres: Double(i) * 10, bearing: 0), speed: 10, course: 0, horizontalAccuracy: 5))
        }
    }

    /// Through a file, as it would be after a crash.
    func reloaded(_ checkpoint: Checkpoint) throws -> Checkpoint {
        let store = try RideStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try store.saveCheckpoint(checkpoint)
        return try XCTUnwrap(store.checkpoint())
    }

    func testShortCrashIsInvisibleInTheRide() throws {
        let whole = RideEngine(settings: RideSettings(), source: .watch, start: t0, fuelFraction: 0.8)
        ride(whole, 0..<300)
        let first = RideEngine(settings: RideSettings(), source: .watch, start: t0, fuelFraction: 0.8)
        ride(first, 0..<120)
        let saved = try reloaded(first.checkpoint(at: t0.addingTimeInterval(119)))
        let now = t0.addingTimeInterval(160)
        XCTAssertTrue(saved.canResume(at: now))
        let second = try XCTUnwrap(RideEngine(resuming: saved, settings: RideSettings(), at: now))
        ride(second, 160..<300)

        let end = t0.addingTimeInterval(299)
        let (a, b) = (whole.ride(endingAt: end).summary, second.ride(endingAt: end).summary)
        XCTAssertEqual(saved.ride.id, b.id)
        XCTAssertEqual(a.activeDuration, b.activeDuration, accuracy: 0.1)
        XCTAssertEqual(a.distance, b.distance, accuracy: 15)
        XCTAssertEqual(a.movingDuration, b.movingDuration, accuracy: 2)
        XCTAssertEqual(a.topSpeed, b.topSpeed)
        XCTAssertEqual(a.averageHeartRate ?? 0, b.averageHeartRate ?? 1, accuracy: 0.1)
        XCTAssertEqual(a.furthestFromLaunch, b.furthestFromLaunch, accuracy: 1)
        XCTAssertEqual(second.snapshot(at: end).fuelRemaining, whole.snapshot(at: end).fuelRemaining, accuracy: 0.1)
        XCTAssertEqual(second.drainAlerts(), [.resumed])
    }

    func testLongGapCountsAsAPause() throws {
        let first = RideEngine(settings: RideSettings(), source: .phone, start: t0)
        ride(first, 0..<120)
        let saved = first.checkpoint(at: t0.addingTimeInterval(119))
        let second = try XCTUnwrap(RideEngine(resuming: saved, settings: RideSettings(), at: t0.addingTimeInterval(1200)))
        ride(second, 1200..<1300)
        let result = second.ride(endingAt: t0.addingTimeInterval(1299))
        XCTAssertEqual(result.summary.activeDuration, 218, accuracy: 1)
        XCTAssertEqual(result.summary.distance, 2180, accuracy: 30)
        XCTAssertEqual(Set(result.track.map(\.segment)), [0, 1])
    }

    func testPausedRideStaysPaused() throws {
        let first = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        ride(first, 0..<60)
        first.pause(at: t0.addingTimeInterval(60))
        let saved = try reloaded(first.checkpoint(at: t0.addingTimeInterval(120)))
        let second = try XCTUnwrap(RideEngine(resuming: saved, settings: RideSettings(), at: t0.addingTimeInterval(150)))
        XCTAssertTrue(second.isPaused)
        XCTAssertEqual(second.snapshot(at: t0.addingTimeInterval(400)).elapsed, 60, accuracy: 0.1)
        second.resume(at: t0.addingTimeInterval(400))
        ride(second, 400..<410)
        XCTAssertEqual(second.ride(endingAt: t0.addingTimeInterval(409)).summary.activeDuration, 69, accuracy: 0.1)
    }

    func testCrashJustAfterAPauseDoesntCountThePause() throws {
        let first = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        ride(first, 0..<60)
        first.pause(at: t0.addingTimeInterval(60))
        first.resume(at: t0.addingTimeInterval(1000))
        let saved = try reloaded(first.checkpoint(at: t0.addingTimeInterval(1000)))
        let second = try XCTUnwrap(RideEngine(resuming: saved, settings: RideSettings(), at: t0.addingTimeInterval(1010)))
        ride(second, 1010..<1030)
        let result = second.ride(endingAt: t0.addingTimeInterval(1029)).summary
        XCTAssertEqual(result.movingDuration, 78, accuracy: 3)
        XCTAssertEqual(result.distance, 780, accuracy: 30)
    }

    func testKeepsSkiModeAndCourse() throws {
        var settings = RideSettings()
        let second = settings.addSki(at: t0)
        settings.skiID = second.id
        settings.mode = .laps
        let first = RideEngine(settings: settings, source: .watch, start: t0)
        ride(first, 0..<30)
        XCTAssertTrue(first.setStartLine(at: t0.addingTimeInterval(29)))
        first.mark(.overboard, at: t0.addingTimeInterval(29))
        let saved = try reloaded(first.checkpoint(at: t0.addingTimeInterval(30)))
        settings.skiID = Ski.firstID
        settings.mode = .free
        let engine = try XCTUnwrap(RideEngine(resuming: saved, settings: settings, at: t0.addingTimeInterval(40)))
        let live = engine.snapshot(at: t0.addingTimeInterval(40))
        XCTAssertEqual(engine.settings.skiID, second.id)
        XCTAssertEqual(live.mode, .laps)
        XCTAssertTrue(live.hasCourse)
        XCTAssertNotNil(live.overboard)
    }

    func testCaloriesAddUpWithANewWorkout() throws {
        let first = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        ride(first, 0..<60)
        first.update(activeEnergy: 50)
        let saved = first.checkpoint(at: t0.addingTimeInterval(60))
        for (hasWorkout, total) in [(true, 70.0), (false, 120)] {
            let second = try XCTUnwrap(RideEngine(resuming: saved, settings: RideSettings(), at: t0.addingTimeInterval(70), hasWorkout: hasWorkout))
            second.update(activeEnergy: 70)
            XCTAssertEqual(second.ride(endingAt: t0.addingTimeInterval(80)).summary.activeEnergy, total)
        }
    }

    func testWhenNotToCarryOn() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        ride(engine, 0..<60)
        let end = t0.addingTimeInterval(59)
        var saved = engine.checkpoint(at: end)
        XCTAssertTrue(saved.canResume(at: end.addingTimeInterval(3600)))
        XCTAssertFalse(saved.canResume(at: end.addingTimeInterval(86400)))
        // Carrying on has already ended in a crash twice.
        saved.progress?.attempts = 2
        XCTAssertFalse(saved.canResume(at: end))
        // Ended by the rider.
        XCTAssertFalse(Checkpoint(finished: saved.ride).canResume(at: end))
    }

    func testReadsCheckpointsFromEarlierVersions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try RideStore(directory: directory)
        let ride = DemoRide.make(start: t0, minutes: 3)
        try RideStore.encoder().encode(ride).write(to: directory.appendingPathComponent("unfinished"))
        XCTAssertNil(try XCTUnwrap(store.checkpoint()).progress)
        XCTAssertEqual(store.recoverCheckpoint()?.id, ride.id)
    }
}
