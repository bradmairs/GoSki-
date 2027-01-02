import XCTest
@testable import GoSkiKit

final class ProTests: XCTestCase {
    func testFreeOnlyUntilTheAppStoreVersion() {
        for version in ["0.1.0", "0.9.9", "0.12"] { XCTAssertTrue(Pro.isUnlocked(purchased: false, version: version), version) }
        for version in ["1.0.0", "1.0", "1", "2.3.0", "10.0.0", ""] { XCTAssertFalse(Pro.isUnlocked(purchased: false, version: version), version) }
    }

    func testTheTestersSwitch() {
        XCTAssertFalse(Pro.isUnlocked(purchased: false, version: "0.1.0", isOff: true))
        XCTAssertTrue(Pro.isUnlocked(purchased: true, version: "0.1.0", isOff: true), "what's bought is never off")
        XCTAssertTrue(Pro.isUnlocked(purchased: true, version: "1.0.0"))
    }

    func testTheWatchGoesByTheIPhone() {
        XCTAssertFalse(Pro.isUnlocked(purchased: false, version: "0.1.0", phoneSays: false))
        XCTAssertTrue(Pro.isUnlocked(purchased: false, version: "1.0.0", phoneSays: true))
        XCTAssertTrue(Pro.isUnlocked(purchased: true, version: "1.0.0", phoneSays: false), "bought, and the iPhone hasn't heard")
    }

    func testWhatIsInPro() {
        XCTAssertEqual(Set(Pro.Feature.allCases), [.graphs, .rideMap, .allRides, .bests, .seasons, .groups, .slowZones, .spots, .courses, .checklist, .skis])
        XCTAssertEqual(Set(Pro.Feature.allCases.map(\.title)).count, Pro.Feature.allCases.count)
    }

    func testACourseIsKeptWithProAndASavedOneStillGetsItsBest() {
        let line = Coordinate(latitude: -34.9, longitude: 138.5)
        var settings = RideSettings()
        var course = Course(name: "Bay", line: line, heading: 0)
        settings.keep(course, isPro: false)
        XCTAssertTrue(settings.courses.isEmpty)
        settings.keep(course, isPro: true)
        XCTAssertEqual(settings.courses.count, 1)
        course.name = "Bay 2"
        settings.keep(course, isPro: false)
        XCTAssertEqual(settings.courses.map(\.name), ["Bay 2"])
    }
}
