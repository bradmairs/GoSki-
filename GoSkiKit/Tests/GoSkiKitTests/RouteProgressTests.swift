import XCTest
@testable import GoSkiKit

final class RouteProgressTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let launch = Coordinate(latitude: -31.95, longitude: 115.85)

    /// Ten points 20 m apart heading east, paused and moved 500 m after the fifth.
    private func ride() -> Ride {
        let track = (0..<10).map { (i: Int) -> TrackPoint in
            let metres: Double = Double(i) * 20 + (i >= 5 ? 500 : 0)
            let speed: Double = i == 3 ? 90 : 20
            return TrackPoint(time: start.addingTimeInterval(Double(i)), coordinate: launch.moved(metres: metres, bearing: 90),
                              speed: speed, course: 90, heartRate: nil, segment: i < 5 ? 0 : 1)
        }
        var summary = RideSummary(title: "Test", source: .watch, start: start, end: start.addingTimeInterval(9))
        summary.topSpeed = 21
        summary.distance = 160
        return Ride(summary: summary, track: track)
    }

    func testDistanceSkipsPausesAndEndsAtTheTotal() {
        let route = RouteProgress(ride())
        XCTAssertEqual(route.distances.count, 10)
        XCTAssertEqual(route.distances[0], 0)
        XCTAssertEqual(route.distances[4], 80, accuracy: 0.5)
        XCTAssertEqual(route.distances[5], 80, accuracy: 0.5)
        XCTAssertEqual(route.distances[9], 160, accuracy: 0.001)
    }

    func testSpeedNeverExceedsTheRidesTopSpeed() {
        XCTAssertEqual(RouteProgress(ride()).points.map(\.speed).max(), 21)
    }

    func testFindsThePointUnderATap() {
        let route = RouteProgress(ride())
        XCTAssertEqual(route.index(nearest: launch.moved(metres: 62, bearing: 90).moved(metres: 30, bearing: 0)), 3)
        XCTAssertEqual(route.index(nearest: launch.moved(metres: 5000, bearing: 90)), 9)
    }

    func testEmptyRide() {
        var empty = ride()
        empty.track = []
        let route = RouteProgress(empty)
        XCTAssertNil(route.index(nearest: launch))
        XCTAssertTrue(route.distances.isEmpty)
    }

    func testALongRideIsQuick() {
        let long = DemoRide.make(start: start, settings: RideSettings(), minutes: 240, seed: 1)
        let clock = Date.now
        let route = RouteProgress(long)
        for _ in 0..<20 { _ = route.index(nearest: launch) }
        XCTAssertLessThan(Date.now.timeIntervalSince(clock), 3)
    }
}
