import XCTest
@testable import GoSkiKit

final class CarryOnTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    private let dock = Coordinate(latitude: -32.05, longitude: 115.74)

    private func drive(_ engine: RideEngine, from start: Date, seconds: Int, at place: Coordinate, speed: Double = 15) {
        for s in 0...seconds {
            engine.ingest(LocationFix(time: start.addingTimeInterval(Double(s)), coordinate: place.moved(metres: speed * Double(s), bearing: 0),
                                      speed: speed, course: 0, horizontalAccuracy: 5))
        }
    }

    func testCarriedOnRideAddsUpAndReplacesItsFirstPart() {
        let first = RideEngine(settings: RideSettings(), source: .watch, start: t0, fuelFraction: 0.8)
        drive(first, from: t0, seconds: 300, at: dock)
        first.ingest(heartRate: 120, at: t0.addingTimeInterval(10))
        first.ingest(heartRate: 120, at: t0.addingTimeInterval(20))
        first.update(activeEnergy: 50)
        let part = first.ride(endingAt: t0.addingTimeInterval(300))

        // Ten minutes later and 5 km away: neither the gap nor the leap counts.
        let back = t0.addingTimeInterval(900)
        let left = 0.8 - part.summary.fuelUsed / 70
        let second = RideEngine(carryingOn: part, settings: RideSettings(), at: back, fuelFraction: left)
        // A late fix from before it was carried on.
        second.ingest(LocationFix(time: back.addingTimeInterval(-60), coordinate: dock, speed: 15, course: 0, horizontalAccuracy: 5))
        XCTAssertEqual(second.snapshot(at: back).elapsed, 300, accuracy: 0.01)
        XCTAssertEqual(second.snapshot(at: back).fuelFraction, left, accuracy: 0.001)
        XCTAssertEqual(second.snapshot(at: back).launchPoint, part.track.first?.coordinate)
        drive(second, from: back, seconds: 100, at: dock.moved(metres: 5000, bearing: 90))
        second.update(activeEnergy: 20)
        let whole = second.ride(endingAt: back.addingTimeInterval(100)).summary

        XCTAssertNotEqual(whole.id, part.id)
        XCTAssertEqual(whole.replaces, [part.id])
        XCTAssertEqual(whole.start, t0)
        XCTAssertEqual(whole.activeDuration, 400, accuracy: 0.01)
        XCTAssertEqual(whole.distance, 6000, accuracy: 30)
        XCTAssertEqual(whole.activeEnergy, 70)
        XCTAssertEqual(whole.averageHeartRate ?? 0, 120, accuracy: 0.01)
        XCTAssertEqual(whole.fuelUsed, part.summary.fuelUsed * 4 / 3, accuracy: 0.1)
        XCTAssertEqual(Set(second.ride(endingAt: back).track.map(\.segment)), [0, 1])
    }

    func testSecondCrashReplacesEveryPart() {
        let one = RideEngine(settings: RideSettings(), source: .phone, start: t0).ride(endingAt: t0.addingTimeInterval(60))
        let two = RideEngine(carryingOn: one, settings: RideSettings(), at: t0.addingTimeInterval(90)).ride(endingAt: t0.addingTimeInterval(120))
        let three = RideEngine(carryingOn: two, settings: RideSettings(), at: t0.addingTimeInterval(150)).ride(endingAt: t0.addingTimeInterval(160))
        XCTAssertEqual(three.summary.replaces, [one.id, two.id])
        XCTAssertEqual(three.summary.activeDuration, 100, accuracy: 0.01)
    }

    func testHoursOfACarriedOnRideCountOnce() {
        var s = RideSettings()
        let other = s.addSki(at: t0)
        var part = RideSummary(title: "", source: .watch, start: t0, end: t0)
        part.skiID = Ski.firstID
        part.activeDuration = 3600
        s.countHours(of: part)
        var whole = part
        whole.id = UUID()
        whole.activeDuration = 7200
        whole.replaces = [part.id]
        var moved = s
        s.countHours(of: whole, carryingOn: part)
        XCTAssertEqual(s[ski: Ski.firstID].service.totalHours, 2, accuracy: 0.001)
        // Put on the other ski before saving: all of it goes there.
        whole.skiID = other.id
        moved.countHours(of: whole, carryingOn: part)
        XCTAssertEqual(moved[ski: Ski.firstID].service.totalHours, 0, accuracy: 0.001)
        XCTAssertEqual(moved[ski: other.id].service.totalHours, 2, accuracy: 0.001)
    }

    func testLapsSurviveCarryingOn() {
        var settings = RideSettings()
        settings.mode = .laps
        let part = DemoRide.laps(start: t0, settings: settings, seconds: 290).ride(endingAt: t0.addingTimeInterval(290))
        XCTAssertFalse((part.summary.laps ?? []).isEmpty)
        let whole = RideEngine(carryingOn: part, settings: RideSettings(), at: t0.addingTimeInterval(400)).ride(endingAt: t0.addingTimeInterval(410))
        XCTAssertEqual(whole.summary.laps, part.summary.laps)
        XCTAssertEqual(whole.summary.course?.id, part.summary.course?.id)
        XCTAssertEqual(whole.summary.mode, .laps)
    }
}

final class FuelTankTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    private func setUpRide() -> (Ski, Ski, RideSummary) {
        var ride = RideSummary(title: "", source: .phone, start: t0, end: t0.addingTimeInterval(3600))
        ride.fuelUsed = 14
        return (Ski(name: "A", added: t0), Ski(name: "B", added: t0), ride)
    }

    func testMovingARideMovesItsFuel() {
        let (a, b, ride) = setUpRide()
        var tanks = FuelTanks()
        tanks.use(ride.fuelUsed, from: a)
        XCTAssertEqual(tanks.level(of: a.id), 0.8, accuracy: 0.001)
        tanks.move(ride, from: a, to: b)
        XCTAssertEqual(tanks.level(of: a.id), 1, accuracy: 0.001)
        XCTAssertEqual(tanks.level(of: b.id), 0.8, accuracy: 0.001)
    }

    func testALevelSetSinceTheRideStays() {
        let (a, b, ride) = setUpRide()
        var tanks = FuelTanks()
        tanks.set(0.5, for: a.id, at: ride.end.addingTimeInterval(60))
        tanks.set(0.9, for: b.id, at: ride.start)
        tanks.move(ride, from: a, to: b)
        XCTAssertEqual(tanks.level(of: a.id), 0.5)
        XCTAssertEqual(tanks.level(of: b.id), 0.7, accuracy: 0.001)
    }
}

final class SeasonTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Perth")!
        return c
    }

    private func ride(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, speed: Double) -> RideSummary {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        var ride = RideSummary(title: "", source: .watch, start: date, end: date)
        ride.activeDuration = 3600
        ride.distance = 1000
        ride.topSpeed = speed
        return ride
    }

    func testASouthernSummerStaysInOneSeason() {
        let rides = [ride(2027, 1, 1, hour: 0, speed: 20), ride(2026, 12, 31, hour: 23, speed: 25), ride(2026, 12, 1, speed: 15), ride(2026, 6, 30, speed: 10)]
        let south = Season.all(rides, isSouthern: true, calendar: calendar)
        XCTAssertEqual(south.map(\.name), ["2026/27", "2025/26"])
        XCTAssertEqual(south[0].totals.rides, 3)
        XCTAssertEqual(south[0].totals.topSpeed, 25)
        XCTAssertEqual(south[0].months.count, 12)
        XCTAssertEqual(south[0].months[5].totals.duration, 7200)
        XCTAssertEqual(south[0].months[6].totals.rides, 1)
        XCTAssertEqual(south[1].months[11].totals.rides, 1)
        XCTAssertEqual(Season.all(rides, isSouthern: false, calendar: calendar).map(\.name), ["2027", "2026"])
    }

    func testRegions() {
        XCTAssertTrue(Season.isSouthern(region: "AU"))
        XCTAssertFalse(Season.isSouthern(region: "US"))
        XCTAssertFalse(Season.isSouthern(region: nil))
    }
}
