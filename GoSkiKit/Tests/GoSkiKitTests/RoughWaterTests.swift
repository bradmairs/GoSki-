import XCTest
@testable import GoSkiKit

/// Rides as they really come in: wide turns, chop, poor reception and missing readings.
final class RoughWaterTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let dock = Coordinate(latitude: -33.85, longitude: 151.25)

    /// One reading a second, turning at `rates` degrees a second.
    private func track(_ rates: [Double], speed: Double = 16.7, wobble: (Int) -> Double = { _ in 0 }, hasCourse: Bool = true) -> [TrackPoint] {
        var (course, place) = (10.0, dock)
        return rates.enumerated().map { i, rate in
            course += rate
            place = place.moved(metres: speed, bearing: course)
            return TrackPoint(time: start.addingTimeInterval(Double(i)), coordinate: place, speed: speed,
                              course: hasCourse ? Angle.normalized(course + wobble(i)) : nil, heartRate: nil, segment: 0)
        }
    }

    private func straight(_ seconds: Int) -> [Double] { Array(repeating: 0, count: seconds) }
    private func turn(_ angle: Double, over seconds: Int) -> [Double] { Array(repeating: angle / Double(seconds), count: seconds) }

    func testWideTurnsCount() {
        // 120 m radius at 60 km/h is 8° a second, which the first detector never counted.
        let turns = Analysis.turns(track(straight(10) + turn(90, over: 11) + straight(10) + turn(-180, over: 22) + straight(10)))
        XCTAssertEqual(turns.map { $0.angle.rounded() }, [90, -180])
    }

    func testChopNeitherMakesNorBreaksTurns() {
        let chop: (Int) -> Double = { 7 * sin(Double($0) * 1.9) + 4 * sin(Double($0) * 0.7) }
        XCTAssertEqual(Analysis.turns(track(straight(600), wobble: chop)).count, 0)
        let turns = Analysis.turns(track(straight(20) + turn(120, over: 10) + straight(20) + turn(-90, over: 9) + straight(20), wobble: chop))
        XCTAssertEqual(turns.count, 2)
        guard turns.count == 2 else { return }
        XCTAssertEqual(turns[0].angle, 120, accuracy: 25)
        XCTAssertEqual(turns[1].angle, -90, accuracy: 25)
    }

    func testOneWildReadingIsNotATurn() {
        XCTAssertEqual(Analysis.turns(track(straight(40), wobble: { $0 == 20 ? 120 : 0 })).count, 0)
    }

    func testSlalomCountsEachWay() {
        let rates = straight(5) + (0..<6).flatMap { turn($0 % 2 == 0 ? 90 : -90, over: 4) } + straight(5)
        let turns = Analysis.turns(track(rates))
        XCTAssertEqual(turns.map { $0.angle.rounded() }, [90, -90, 90, -90, 90, -90])
    }

    func testGentleCoastlineIsNotATurn() {
        XCTAssertEqual(Analysis.turns(track(turn(120, over: 80))).count, 0)
    }

    func testTurnsWithoutAHeadingFromTheGPS() {
        let turns = Analysis.turns(track(straight(10) + turn(90, over: 9) + straight(10), hasCourse: false))
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(turns.first?.angle ?? 0, 90, accuracy: 12)
    }

    func testSlowHairpinIsOneTurn() {
        var points = track(straight(10) + turn(180, over: 8) + straight(10), speed: 8)
        for i in 13...14 { points[i].speed = 2.5 }
        XCTAssertEqual(Analysis.turns(points).count, 1)
    }

    func testSavedRideCountsTheSameAsLive() throws {
        let ride = DemoRide.make(start: start, minutes: 40)
        XCTAssertFalse(ride.summary.turns.isEmpty)
        XCTAssertEqual(Analysis.turns(ride.track), ride.summary.turns)
    }

    func testOldRidesAreRecountedWhenOpened() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try RideStore(directory: folder)
        var old = DemoRide.make(start: start, minutes: 20)
        let turns = old.summary.turns
        old.summary.turns = []
        old.summary.turnRule = nil
        old.summary.title = "Mine"
        try store.save(old)
        XCTAssertEqual(store.summaries().first?.needsRecount, true)
        let opened = try store.load(old.id)
        XCTAssertEqual(opened.summary.turns, turns)
        XCTAssertEqual(opened.summary.title, "Mine")
        XCTAssertFalse(opened.summary.needsRecount)
    }

    // MARK: Poor reception

    func testPositionSettlingAtTheStartSetsNoRecord() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        // First fixes leap 30 m at a time with no speed, then the rider idles out.
        for i in 0..<12 {
            let isSettling = i < 6
            engine.ingest(LocationFix(time: start.addingTimeInterval(Double(i)), coordinate: dock.moved(metres: isSettling ? Double(i) * 30 : 150, bearing: 90),
                                      speed: isSettling ? -1 : 1.2, course: -1, horizontalAccuracy: 28))
        }
        let summary = engine.ride(endingAt: start.addingTimeInterval(12)).summary
        XCTAssertLessThan(summary.topSpeed, 2)
        XCTAssertLessThanOrEqual(summary.bestTenSeconds, summary.topSpeed)
    }

    func testWanderingPositionsDoNotAddMuchDistance() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        for i in 0..<600 {
            let place = dock.moved(metres: Double(i) * 10, bearing: 0).moved(metres: 12 * abs(sin(Double(i) * 2.3)), bearing: Double(i * 137 % 360))
            engine.ingest(LocationFix(time: start.addingTimeInterval(Double(i)), coordinate: place, speed: 10, course: 0, horizontalAccuracy: 25))
        }
        let summary = engine.ride(endingAt: start.addingTimeInterval(600)).summary
        XCTAssertEqual(summary.distance, 5990, accuracy: 5990 * 0.12)
        XCTAssertLessThanOrEqual(summary.bestTenSeconds, summary.topSpeed)
    }

    func testLosingGPSForAMinuteDoesNotRaiseTheAverage() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        for i in Array(0..<60) + Array(150..<210) {
            engine.ingest(LocationFix(time: start.addingTimeInterval(Double(i)), coordinate: dock.moved(metres: Double(i) * 12, bearing: 0),
                                      speed: 12, course: 0, horizontalAccuracy: 5))
        }
        let summary = engine.ride(endingAt: start.addingTimeInterval(210)).summary
        XCTAssertEqual(summary.averageMovingSpeed, 12, accuracy: 0.2)
        XCTAssertEqual(summary.distance, 209 * 12, accuracy: 20)
    }

    func testHoveringAtAZoneLimitBuzzesEveryEightSecondsAtMost() {
        var monitor = SlowZoneMonitor()
        let zone = SlowZone(name: "Bay", center: dock, radius: 100, limit: 3)
        let warnings = (0..<40).filter { monitor.ingest(time: start.addingTimeInterval(Double($0)), place: dock, speed: $0 % 2 == 0 ? 3.1 : 2.9, zones: [zone]).warn }
        XCTAssertEqual(warnings.count, 5)
    }
}
