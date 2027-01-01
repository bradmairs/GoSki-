import XCTest
@testable import GoSkiKit

final class ComparisonTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    let launch = Coordinate(latitude: -33.85, longitude: 151.25)

    /// A 400 m square, ridden at a speed that depends on the side.
    func square(_ speeds: [Double], laps: Int = 1, offset: Double = 0, day: Double = 0) -> Ride {
        var track: [TrackPoint] = []
        var place = launch.moved(metres: offset, bearing: 45)
        var time = t0.addingTimeInterval(day * 86400)
        for _ in 0..<laps {
            for side in 0..<4 {
                let heading = Double(side * 90)
                let speed = speeds[side]
                for _ in 0..<Int(400 / speed) {
                    place = place.moved(metres: speed, bearing: heading)
                    time += 1
                    track.append(TrackPoint(time: time, coordinate: place, speed: speed, course: heading, heartRate: nil, segment: 0))
                }
            }
        }
        return Ride(summary: RideSummary(title: "", source: .watch, start: t0, end: time), track: track)
    }

    func testFindsWhereItWasFaster() {
        let result = RideComparison(square([20, 10, 10, 10]), with: square([10, 10, 20, 10], offset: 12))
        XCTAssertTrue(result.isSameRoute)
        XCTAssertEqual(result.sharedDistance, 1600, accuracy: 120)
        XCTAssertEqual(result.fasterDistance, 400, accuracy: 60)
        XCTAssertEqual(result.time, 140, accuracy: 10)
        XCTAssertEqual(result.otherTime, 140, accuracy: 12)
        let verdicts = result.sections().map(\.verdict)
        XCTAssertEqual(verdicts.first, .faster)
        XCTAssertTrue(verdicts.contains(.slower))
        XCTAssertTrue(verdicts.contains(.same))
    }

    func testSameRideHasNoDifference() {
        let ride = square([15, 12, 18, 9], laps: 3)
        let result = RideComparison(ride, with: ride)
        XCTAssertEqual(result.time, result.otherTime, accuracy: 2)
        XCTAssertEqual(result.sections().map(\.verdict), [.same])
    }

    func testLapsFollowThePassTheyreOn() {
        // The other ride's second lap is quicker: each lap should be held against its own.
        var other = square([10, 10, 10, 10])
        let quick = square([20, 20, 20, 20], day: 0.01)
        other.track += quick.track
        let result = RideComparison(square([10, 10, 10, 10]), with: other)
        XCTAssertEqual(result.fasterDistance, 0)
        XCTAssertEqual(result.otherTime, 160, accuracy: 12)
    }

    func testOtherWayRoundOrElsewhereIsntTheSameRoute() {
        var back = square([10, 10, 10, 10])
        let places = back.track.map(\.coordinate)
        for i in back.track.indices {
            back.track[i].coordinate = places[places.count - 1 - i]
            back.track[i].course = Angle.normalized(Double((3 - i / 40) * 90) + 180)
        }
        XCTAssertFalse(RideComparison(square([10, 10, 10, 10]), with: back).isSameRoute)
        XCTAssertFalse(RideComparison(square([10, 10, 10, 10]), with: square([10, 10, 10, 10], offset: 5000)).isSameRoute)
        let empty = Ride(summary: RideSummary(title: "", source: .watch, start: t0, end: t0), track: [])
        XCTAssertFalse(RideComparison(empty, with: square([10, 10, 10, 10])).isSameRoute)
        XCTAssertTrue(RideComparison(square([10, 10, 10, 10]), with: empty).samples.isEmpty)
    }

    func testThinningKeepsStretchEnds() {
        let (a, b) = (DemoRide.make(start: t0, minutes: 24, seed: 1), DemoRide.make(start: t0, minutes: 24, seed: 2))
        let result = RideComparison(a, with: b)
        let thin = result.thinned(limit: 50)
        XCTAssertEqual(thin.first, result.samples.first)
        XCTAssertEqual(thin.last, result.samples.last)
        XCTAssertEqual(Set(thin.map(\.stretch)), Set(result.samples.map(\.stretch)))
        for stretch in Set(result.samples.map(\.stretch)) { XCTAssertGreaterThan(result.samples.filter { $0.stretch == stretch }.count, 1) }
    }

    func testLongRidesAreQuick() {
        let (a, b) = (DemoRide.make(start: t0, minutes: 240, seed: 1), DemoRide.make(start: t0, minutes: 240, seed: 2))
        let began = Date.now
        XCTAssertTrue(RideComparison(a, with: b).isSameRoute)
        XCTAssertLessThan(Date.now.timeIntervalSince(began), 5)
    }
}
