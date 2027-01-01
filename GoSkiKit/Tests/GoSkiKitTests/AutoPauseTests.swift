import XCTest
@testable import GoSkiKit

final class AutoPauseTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    let launch = Coordinate(latitude: 25.76, longitude: -80.14)

    /// One fix a second at each speed in turn. Returns the engine and how far it went.
    func ride(_ legs: [(seconds: Int, speed: Double)], _ change: (inout RideSettings) -> Void = { _ in }) -> RideEngine {
        var settings = RideSettings()
        change(&settings)
        let engine = RideEngine(settings: settings, source: .watch, start: t0)
        var (second, metres) = (0, 0.0)
        for leg in legs {
            for _ in 0..<leg.seconds {
                metres += leg.speed
                engine.ingest(LocationFix(time: t0.addingTimeInterval(Double(second)), coordinate: launch.moved(metres: metres, bearing: 90),
                                          speed: leg.speed, course: 90, horizontalAccuracy: 5))
                second += 1
            }
        }
        return engine
    }

    func testStopsWhileDriftingAndGoesOn() {
        let drifting = ride([(120, 10), (300, 0.8)])
        XCTAssertTrue(drifting.isPaused)
        XCTAssertTrue(drifting.isAutoPaused)
        XCTAssertEqual(drifting.snapshot(at: t0.addingTimeInterval(420)).elapsed, 150, accuracy: 2)

        let engine = ride([(120, 10), (300, 0.8), (60, 10)])
        XCTAssertFalse(engine.isPaused)
        let result = engine.ride(endingAt: t0.addingTimeInterval(479))
        XCTAssertEqual(result.summary.activeDuration, 208, accuracy: 3)
        // The drift isn't ridden distance, and the map doesn't join the two parts.
        XCTAssertEqual(result.summary.distance, 1800, accuracy: 50)
        XCTAssertEqual(Set(result.track.map(\.segment)), [0, 1])
    }

    func testStandingStartAfterAStopIsStillTimed() {
        let speedUp = (1...12).map { (seconds: 1, speed: Double($0) * 1.5) }
        let engine = ride([(60, 10), (90, 0)] + speedUp + [(20, 18)])
        let launch = engine.ride(endingAt: t0.addingTimeInterval(182)).summary.launches.first
        XCTAssertEqual(launch?.duration ?? 0, 8, accuracy: 1)
    }

    func testShortStopsDontCount() {
        XCTAssertFalse(ride([(60, 10), (25, 0), (10, 5), (25, 0)]).isPaused)
    }

    func testOneStrayReadingIsntAStart() {
        XCTAssertTrue(ride([(60, 10), (60, 0), (1, 9), (20, 0)]).isAutoPaused)
    }

    func testOffInSettingsAndInLapRacing() {
        XCTAssertFalse(ride([(60, 10), (300, 0)]) { $0.autoPause = false }.isPaused)
        XCTAssertFalse(ride([(60, 10), (300, 0)]) { $0.mode = .laps }.isPaused)
    }

    func testRidersOwnPauseStays() {
        let engine = ride([(60, 10)])
        engine.pause(at: t0.addingTimeInterval(60))
        for i in 61..<90 {
            engine.ingest(LocationFix(time: t0.addingTimeInterval(Double(i)), coordinate: launch.moved(metres: Double(i) * 10, bearing: 90),
                                      speed: 10, course: 90, horizontalAccuracy: 5))
        }
        XCTAssertTrue(engine.isPaused)
        XCTAssertFalse(engine.isAutoPaused)
    }

    func testNoSignalNeverPauses() {
        let engine = ride([(60, 10), (20, 0)])
        // Two minutes under water, then still standing.
        for i in 200..<210 {
            engine.ingest(LocationFix(time: t0.addingTimeInterval(Double(i)), coordinate: launch.moved(metres: 600, bearing: 90),
                                      speed: 0, course: -1, horizontalAccuracy: 5))
        }
        XCTAssertFalse(engine.isPaused)
    }

    func testSurvivesACrash() throws {
        let engine = ride([(60, 10), (60, 0)])
        let now = t0.addingTimeInterval(130)
        let again = try XCTUnwrap(RideEngine(resuming: engine.checkpoint(at: t0.addingTimeInterval(120)), settings: RideSettings(), at: now))
        XCTAssertTrue(again.isAutoPaused)
        for i in 131..<135 {
            again.ingest(LocationFix(time: t0.addingTimeInterval(Double(i)), coordinate: launch.moved(metres: 600 + Double(i - 130) * 10, bearing: 90),
                                     speed: 10, course: 90, horizontalAccuracy: 5))
        }
        XCTAssertFalse(again.isPaused)
    }
}
