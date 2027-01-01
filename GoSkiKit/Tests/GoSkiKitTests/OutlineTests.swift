import XCTest
@testable import GoSkiKit

final class OutlineTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    private let dock = Coordinate(latitude: -34.98, longitude: 138.51)

    private func track(_ places: [Coordinate], segment: Int = 0) -> [TrackPoint] {
        places.enumerated().map { TrackPoint(time: t0.addingTimeInterval(Double($0)), coordinate: $1, speed: 10, course: nil, heartRate: nil, segment: segment) }
    }

    func testSmallAndTrueToTheRoute() throws {
        let ride = DemoRide.make(start: t0, settings: RideSettings(), minutes: 60, seed: 3)
        let outline = RouteOutline(ride.track)
        XCTAssertLessThanOrEqual(outline.lines.reduce(0) { $0 + $1.count }, 150)
        XCTAssertLessThan(try RideStore.encoder().encode([outline]).count, 1200)
        for point in ride.track { XCTAssertLessThan(outline.distance(to: point.coordinate), 60) }
        XCTAssertEqual(outline.start, ride.track.first?.coordinate)
    }

    func testSurvivesSaving() throws {
        let places = [dock, dock.moved(metres: 400, bearing: 200), Coordinate(latitude: 51.5, longitude: -179.99999)]
        let outline = RouteOutline(track(places) + track([dock.moved(metres: 90, bearing: 10)], segment: 1))
        let back = try RideStore.decoder().decode([RouteOutline].self, from: RideStore.encoder().encode([outline]))[0]
        XCTAssertEqual(back.lines.map(\.count), [3, 1])
        for (a, b) in zip(outline.lines.joined(), back.lines.joined()) { XCTAssertLessThan(a.distance(to: b), 1) }
    }

    func testBadTextDoesNoHarm() throws {
        for text in ["", ";", ";;;", "_", "~~~~~~~~~~~~~~~~~~~~~~~~~", "abc def", "é"] {
            let data = try JSONEncoder().encode([text])
            XCTAssertNoThrow(try JSONDecoder().decode([RouteOutline].self, from: data))
        }
        XCTAssertTrue(RouteOutline([]).isEmpty)
        XCTAssertEqual(RouteOutline([]).distance(to: dock), .infinity)
    }

    func testDistanceIsToTheLineNotItsPoints() {
        let outline = RouteOutline(track([dock, dock.moved(metres: 2000, bearing: 90)]))
        XCTAssertEqual(outline.distance(to: dock.moved(metres: 1000, bearing: 90).moved(metres: 50, bearing: 0)), 50, accuracy: 1)
        XCTAssertEqual(outline.distance(to: dock.moved(metres: 30, bearing: 270)), 30, accuracy: 1)
        // Either side of the 180th meridian.
        let fiji = Coordinate(latitude: -17, longitude: 179.999)
        XCTAssertEqual(RouteOutline(track([fiji])).distance(to: fiji.moved(metres: 500, bearing: 90)), 500, accuracy: 2)
    }
}

final class RideNameTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    private let dock = Coordinate(latitude: -34.98, longitude: 138.51)

    private func ride(_ title: String, at place: Coordinate) -> RideSummary {
        var ride = RideSummary(title: title, source: .watch, start: t0, end: t0)
        ride.outline = RouteOutline([TrackPoint(time: t0, coordinate: place, speed: 0, course: nil, heartRate: nil, segment: 0)])
        return ride
    }

    func testPartsOfTheDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let midnight = calendar.startOfDay(for: t0)
        let names = [0, 4, 8, 12, 17, 21].map { RideName.partOfDay(midnight.addingTimeInterval($0 * 3600), calendar: calendar) }
        XCTAssertEqual(names, ["Night ride", "Dawn ride", "Morning ride", "Afternoon ride", "Evening ride", "Night ride"])
        XCTAssertTrue(Set(names).isSubset(of: RideName.automatic))
    }

    func testPlaceIsAddedOnce() {
        var a = ride("Morning ride", at: dock)
        XCTAssertTrue(a.needsPlace)
        a.setPlace("Glenelg")
        a.setPlace("Brighton")
        XCTAssertEqual(a.title, "Morning ride, Glenelg")
        XCTAssertEqual(a.titleWithoutPlace, "Morning ride")
        XCTAssertFalse(a.needsPlace)
    }

    func testATypedNameStays() {
        var a = ride("Race day, Glenelg", at: dock)
        XCTAssertFalse(a.needsPlace)
        a.setPlace("Glenelg")
        XCTAssertEqual(a.title, "Race day, Glenelg")
        XCTAssertEqual(a.titleWithoutPlace, "Race day, Glenelg")
        var b = ride("Morning ride", at: dock)
        b.setPlace("Glenelg")
        b.rename("  Race day ")
        XCTAssertEqual(b.title, "Race day")
        XCTAssertFalse(b.needsPlace)
        b.rename(" ")
        XCTAssertTrue(b.title.hasSuffix(" ride, Glenelg"))
    }

    func testNowhereWithANameIsAskedOnce() {
        var a = ride("Night ride", at: dock)
        a.setPlace("")
        XCTAssertEqual(a.title, "Night ride")
        XCTAssertFalse(a.needsPlace)
        // No GPS: nothing to look up.
        XCTAssertFalse(RideSummary(title: "Night ride", source: .watch, start: t0, end: t0).needsPlace)
    }

    func testSameRampSamePlace() {
        var known = ride("Morning ride", at: dock)
        known.setPlace("Glenelg")
        XCTAssertEqual(ride("Dawn ride", at: dock.moved(metres: 300, bearing: 0)).knownPlace(from: [known]), "Glenelg")
        XCTAssertNil(ride("Dawn ride", at: dock.moved(metres: 900, bearing: 0)).knownPlace(from: [known]))
    }

    func testBestName() {
        XCTAssertEqual(RideName.place(water: "Lake Eildon", town: "Eildon", suburb: nil, district: nil, sea: nil, region: "VIC"), "Lake Eildon")
        XCTAssertEqual(RideName.place(water: nil, town: " ", suburb: "Glenelg", district: nil, sea: nil, region: "SA"), "Glenelg")
        XCTAssertNil(RideName.place(water: nil, town: nil, suburb: nil, district: nil, sea: nil, region: nil))
    }

    func testRenamingWithoutRewritingTheRide() throws {
        let store = try RideStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var old = DemoRide.make(start: t0, settings: RideSettings(), minutes: 5, seed: 1)
        old.summary.title = "Morning ride"
        old.summary.outline = nil
        try store.save(old)
        XCTAssertEqual(store.summaries().first?.isIncomplete, true)
        var listed = try store.load(old.id).summary
        XCTAssertFalse(listed.isIncomplete)
        listed.setPlace("Glenelg")
        try store.save(listed)
        XCTAssertEqual(try store.load(old.id).summary.title, "Morning ride, Glenelg")
        XCTAssertEqual(store.summaries().first?.title, "Morning ride, Glenelg")
        XCTAssertEqual(try store.load(old.id).summary.outline?.lines.count, listed.outline?.lines.count)
    }
}
