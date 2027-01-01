import XCTest
@testable import GoSkiKit

final class WeatherTests: XCTestCase {
    /// 7 am on a whole hour, UTC.
    private let hour = 1_798_786_800.0

    private func conditions(_ speeds: String = "1,2,3,4,5,6,7,8,9,10,11") throws -> Conditions {
        let times = (-2...8).map { String(Int(hour) + $0 * 3600) }.joined(separator: ",")
        let json = """
        {"current":{"time":\(Int(hour)),"interval":900,"temperature_2m":15.2,"wind_speed_10m":1.5,"wind_gusts_10m":3.1,"wind_direction_10m":158,
        "weather_code":0,"is_day":1,"uv_index":1.2},"hourly":{"time":[\(times)],"wind_speed_10m":[\(speeds)]}}
        """
        return try Conditions(weather: Data(json.utf8), marine: nil)
    }

    private func calendar(_ seconds: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: seconds)!
        return calendar
    }

    func testReadsTheWeather() throws {
        let c = try conditions()
        XCTAssertEqual(c.skyCode, 0)
        XCTAssertEqual(c.uvIndex, 1.2)
        XCTAssertTrue(c.isDay)
        XCTAssertEqual(c.windName, "Light air")
        XCTAssertEqual(c.windPoint, "SSE")
        var north = c
        north.windDirection = 355
        XCTAssertEqual(north.windPoint, "N")
        XCTAssertEqual(c.windForecast.count, 11)
    }

    func testHoursStartFromNow() throws {
        let hours = try conditions().hourlyWind(from: Date(timeIntervalSince1970: hour + 1500), calendar: calendar(0))
        XCTAssertEqual(hours.map(\.speed), [3, 4, 5, 6, 7, 8, 9])
        XCTAssertEqual(hours[0].time, Date(timeIntervalSince1970: hour))
    }

    func testHalfHourTimeZone() throws {
        // Adelaide in summer. Both halves of a UTC hour, as they're in different local hours.
        let adelaide = calendar(37800)
        for (minutes, first) in [(10.0, 2.5), (40, 3.5)] {
            let hours = try conditions().hourlyWind(from: Date(timeIntervalSince1970: hour + minutes * 60), calendar: adelaide)
            XCTAssertEqual(hours.count, 7)
            XCTAssertEqual(hours[0].speed, first, accuracy: 0.001)
            XCTAssertTrue(hours.allSatisfy { adelaide.component(.minute, from: $0.time) == 0 })
        }
    }

    func testHolesAndAStaleForecast() throws {
        let c = try conditions("1,2,3,null,5,6,7,8,9,10,11")
        XCTAssertEqual(c.hourlyWind(from: Date(timeIntervalSince1970: hour), calendar: calendar(0)).map(\.speed), [3, 5, 6, 7, 8, 9])
        XCTAssertTrue(c.hourlyWind(from: Date(timeIntervalSince1970: hour + 86400), calendar: calendar(0)).isEmpty)
        // No forecast at all still leaves the current wind.
        XCTAssertEqual(try Conditions(weather: Data(#"{"current":{"wind_speed_10m":4}}"#.utf8), marine: nil).hourlyWind(from: .now), [])
    }

    func testWindNames() {
        let names = [0, 1.5, 2, 4, 6, 9, 12, 15, 40].map { Conditions(windSpeed: $0).windName }
        XCTAssertEqual(names, ["Calm", "Light air", "Light breeze", "Gentle breeze", "Moderate breeze", "Fresh breeze", "Strong breeze", "Near gale", "Hurricane force"])
    }
}
