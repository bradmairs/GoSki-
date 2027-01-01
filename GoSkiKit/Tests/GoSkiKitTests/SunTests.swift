import XCTest
@testable import GoSkiKit

final class SunTests: XCTestCase {
    private let perth = Coordinate(latitude: -31.95, longitude: 115.86)

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Perth")!
        return calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: hour, minute: minute))!
    }

    func testSunriseAndSunset() throws {
        let rise = try XCTUnwrap(Sun.nextSunrise(after: time(1), at: perth))
        let set = try XCTUnwrap(Sun.nextSunset(after: time(1), at: perth))
        XCTAssertEqual(rise.timeIntervalSince(time(5, 13)), 0, accuracy: 300)
        XCTAssertEqual(set.timeIntervalSince(time(19, 26)), 0, accuracy: 300)
        XCTAssertGreaterThan(try XCTUnwrap(Sun.nextSunrise(after: time(12), at: perth)), time(23))
    }

    func testAltitude() throws {
        XCTAssertEqual(Sun.altitude(at: time(12, 20), place: perth), 81, accuracy: 1)
        XCTAssertEqual(Sun.altitude(at: try XCTUnwrap(Sun.nextSunset(after: time(12), at: perth)), place: perth), -0.833, accuracy: 0.3)
        XCTAssertLessThan(Sun.altitude(at: time(0), place: perth), -30)
        XCTAssertLessThan(Sun.altitude(at: time(23, 59), place: perth), -30)
    }
}
