import XCTest
@testable import GoSkiKit

final class CarriedOnHoursTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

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
