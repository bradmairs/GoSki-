import XCTest
@testable import GoSkiKit

final class LogbookTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    func ride(_ start: Date, hours: Double = 1, distance: Double = 20_000, top: Double = 20, fuel: Double = 0, ski: UUID? = nil) -> RideSummary {
        var ride = RideSummary(title: "", source: .watch, start: start, end: start.addingTimeInterval(hours * 3600))
        ride.activeDuration = hours * 3600
        ride.distance = distance
        ride.topSpeed = top
        ride.fuelUsed = fuel
        ride.skiID = ski
        return ride
    }

    func testFuelMovesWithARide() {
        var settings = RideSettings()
        settings[ski: Ski.firstID].craft.tankCapacity = 50
        var second = settings.addSki(at: t0)
        settings[ski: second.id].craft.tankCapacity = 100
        second = settings[ski: second.id]
        let first = settings[ski: Ski.firstID]

        var fuel = FuelGauge(since: t0)
        fuel.set(0.9, for: first.id, at: t0.addingTimeInterval(1))
        let outing = ride(t0.addingTimeInterval(60), fuel: 20)
        fuel.burn(outing, on: first)
        XCTAssertEqual(fuel.level(of: first.id), 0.5, accuracy: 0.001)
        fuel.move(outing, from: first, to: second)
        XCTAssertEqual(fuel.level(of: first.id), 0.9, accuracy: 0.001)
        XCTAssertEqual(fuel.level(of: second.id), 0.8, accuracy: 0.001)
        // And back again.
        fuel.move(outing, from: second, to: first)
        XCTAssertEqual(fuel.level(of: first.id), 0.5, accuracy: 0.001)
        XCTAssertEqual(fuel.level(of: second.id), 1, accuracy: 0.001)
    }

    func testFuelStaysPutInATankFilledSince() {
        var settings = RideSettings()
        let second = settings.addSki(at: t0)
        let first = settings.ski
        var fuel = FuelGauge(since: t0)
        let outing = ride(t0.addingTimeInterval(60), fuel: 35)
        fuel.burn(outing, on: first)
        fuel.set(0.7, for: first.id, at: outing.end.addingTimeInterval(60))
        fuel.move(outing, from: first, to: second)
        XCTAssertEqual(fuel.level(of: first.id), 0.7, accuracy: 0.001)
        XCTAssertEqual(fuel.level(of: second.id), 0.5, accuracy: 0.001)
        // A ride from before dates were kept moves nothing.
        var old = FuelGauge(levels: [first.id.uuidString: 0.4], since: outing.end.addingTimeInterval(1))
        old.move(outing, from: first, to: second)
        XCTAssertEqual(old.level(of: first.id), 0.4)
        XCTAssertEqual(old.level(of: second.id), 1)
    }

    func testRidesBySki() {
        var settings = RideSettings()
        let second = settings.addSki(at: t0)
        settings.addSki(at: t0)
        let rides = [ride(t0), ride(t0, ski: second.id), ride(t0, ski: Ski.firstID)]
        XCTAssertEqual(settings.skis(riddenIn: rides).map(\.id), [Ski.firstID, second.id])
        XCTAssertEqual(settings.rides(rides, on: nil).count, 3)
        XCTAssertEqual(settings.rides(rides, on: Ski.firstID).count, 2)
        settings.move(rides[0], to: second.id)
        XCTAssertEqual(settings.rides(rides, on: second.id).count, 2)
        // A removed ski keeps its rides.
        settings.removeSki(second.id)
        XCTAssertEqual(settings.skis(riddenIn: rides).count, 2)
    }

    func testSeasons() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        // The first and last hours of a year, in the rider's own time zone.
        let rides = [ride(date(2026, 1, 1, 0), hours: 2, distance: 30_000, top: 25), ride(date(2026, 1, 9), top: 28),
                     ride(date(2026, 12, 31, 23), top: 22), ride(date(2025, 12, 31, 23), top: 30)]
        let seasons = Season.all(rides, calendar: calendar)
        XCTAssertEqual(seasons.map { calendar.component(.year, from: $0.id) }, [2026, 2025])
        let now = seasons[0]
        XCTAssertEqual(now.total.rideCount, 3)
        XCTAssertEqual(now.total.duration, 4 * 3600)
        XCTAssertEqual(now.total.topSpeed, 28)
        XCTAssertEqual(now.months.count, 12)
        XCTAssertEqual(now.months[0].distance, 50_000)
        XCTAssertEqual(now.months[1].rideCount, 0)
        XCTAssertEqual(now.months[11].topSpeed, 22)
        XCTAssertTrue(Season.all([], calendar: calendar).isEmpty)
    }
}
