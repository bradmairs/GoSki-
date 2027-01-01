import XCTest
@testable import GoSkiKit

final class TurnTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Rides at a steady speed, changing heading by each amount in turn, one second apart.
    private func turns(speed: Double = 10, _ changes: [Double]) -> [Turn] {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        var (place, course) = (Coordinate(latitude: -31.95, longitude: 115.75), 350.0)
        for (i, change) in changes.enumerated() {
            course = Angle.normalized(course + change)
            place = place.moved(metres: speed, bearing: course)
            engine.ingest(LocationFix(time: start.addingTimeInterval(Double(i)), coordinate: place, speed: speed, course: course, horizontalAccuracy: 5))
        }
        return engine.ride(endingAt: start.addingTimeInterval(Double(changes.count))).summary.turns
    }

    private let straight = Array(repeating: 0.0, count: 10)

    /// Half a circle 70 m in radius at 36 km/h. Counted as nothing before, as it never swings 10 degrees in a second.
    func testAWideTurnCounts() throws {
        let found = turns(straight + Array(repeating: 8.2, count: 22) + straight)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(try XCTUnwrap(found.first).angle, 180, accuracy: 10)
    }

    func testASlowSecondDoesNotSplitATurn() {
        XCTAssertEqual(turns(straight + [12, 15, 15, 2, 15, 15, 1, 14, 15, 12] + straight).count, 1)
    }

    func testLeftThenRightIsTwoTurns() {
        let found = turns(straight + Array(repeating: -15, count: 7) + Array(repeating: 15, count: 7) + straight)
        XCTAssertEqual(found.map { $0.angle < 0 }, [true, false])
    }

    func testWobbleAndSlightBendsDoNotCount() {
        XCTAssertTrue(turns((0..<120).map { $0 % 2 == 0 ? 12 : -12 }).isEmpty)
        XCTAssertTrue(turns(straight + Array(repeating: 10, count: 4) + straight).isEmpty)
        XCTAssertTrue(turns(Array(repeating: 1.5, count: 200)).isEmpty)
    }

    func testStoppingEndsATurn() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        let place = Coordinate(latitude: -31.95, longitude: 115.75)
        for i in 0..<10 {
            engine.ingest(LocationFix(time: start.addingTimeInterval(Double(i)), coordinate: place.moved(metres: Double(i) * 6, bearing: 90), speed: 6, course: Double(i) * 12, horizontalAccuracy: 5))
        }
        engine.ingest(LocationFix(time: start.addingTimeInterval(10), coordinate: place.moved(metres: 56, bearing: 90), speed: 0, course: -1, horizontalAccuracy: 5))
        XCTAssertEqual(engine.snapshot(at: start.addingTimeInterval(10)).turnCount, 1)
    }

    /// Two circles as a phone recorded them: headings arrive in steps and readings are slightly over a second apart. Counted as nothing before.
    func testCirclesWithSteppedHeadingsAndDriftingTimesCount() throws {
        let engine = RideEngine(settings: RideSettings(), source: .phone, start: start)
        var place = Coordinate(latitude: 25.76, longitude: -80.14)
        for i in 0..<78 {
            let course = Angle.normalized(Double((i + 1) / 3) * 30)
            place = place.moved(metres: 14, bearing: course)
            engine.ingest(LocationFix(time: start.addingTimeInterval(Double(i) * 1.01), coordinate: place, speed: 20, course: course, horizontalAccuracy: 5))
        }
        // Still circling: shown live, then saved as the same turn rather than a second one.
        let live = engine.snapshot(at: start.addingTimeInterval(79))
        XCTAssertEqual([live.turnCount, live.donutCount], [1, 2])
        let summary = engine.ride(endingAt: start.addingTimeInterval(79)).summary
        XCTAssertEqual(summary.turns.count, 1)
        XCTAssertEqual(summary.donuts, 2)
    }
}
