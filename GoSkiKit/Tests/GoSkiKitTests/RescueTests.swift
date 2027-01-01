import XCTest
@testable import GoSkiKit

final class RescueTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    /// Runs a second at a time. Returns when the alarm was raised.
    @discardableResult
    func run(_ monitor: inout RescueMonitor, _ seconds: Range<Int>, speed: Double = 0) -> [Int] {
        seconds.filter { monitor.update(at: t0.addingTimeInterval(Double($0)), speed: speed) == .raiseAlarm }
    }

    func testRaisesTheAlarmOnceWhenNobodyAnswers() {
        var monitor = RescueMonitor()
        monitor.fell(at: t0)
        XCTAssertEqual(run(&monitor, 0..<30), [])
        XCTAssertFalse(monitor.isShowing)
        XCTAssertEqual(run(&monitor, 30..<60), [])
        XCTAssertTrue(monitor.isShowing)
        // Knocked about in the waves: the countdown carries on.
        monitor.fell(at: t0.addingTimeInterval(60))
        XCTAssertEqual(run(&monitor, 60..<400), [90])
        XCTAssertEqual(monitor.state, .alarmed)
    }

    func testAnsweringOrRidingOffStopsIt() {
        for start in [10, 50] {
            var monitor = RescueMonitor()
            monitor.fell(at: t0)
            run(&monitor, 0..<start)
            XCTAssertEqual(run(&monitor, start..<start + 5, speed: 10), [])
            XCTAssertEqual(monitor.state, .idle)
        }
        var monitor = RescueMonitor()
        monitor.fell(at: t0)
        run(&monitor, 0..<50)
        monitor.riderIsOK()
        XCTAssertEqual(run(&monitor, 50..<400), [])
    }

    func testSwimmingOrOneStraySpeedIsntRiding() {
        var monitor = RescueMonitor()
        monitor.fell(at: t0)
        run(&monitor, 0..<40, speed: 1.2)
        run(&monitor, 40..<42, speed: 9)
        XCTAssertEqual(run(&monitor, 42..<200), [90])
    }

    func testBeingPickedUpDoesntCallItOff() {
        var monitor = RescueMonitor()
        monitor.fell(at: t0)
        run(&monitor, 0..<100)
        run(&monitor, 100..<200, speed: 12)
        XCTAssertEqual(monitor.state, .alarmed)
    }

    func testPracticeNeverRaisesTheAlarm() {
        var monitor = RescueMonitor()
        monitor.practise(at: t0)
        XCTAssertTrue(monitor.isShowing)
        XCTAssertEqual(run(&monitor, 0..<600), [])
        XCTAssertEqual(monitor.state, .practised)
        monitor.riderIsOK()
        XCTAssertEqual(monitor.state, .idle)
        XCTAssertFalse(monitor.isPractice)
    }

    func testContactLinks() {
        var contact = EmergencyContact()
        XCTAssertFalse(contact.isUsable)
        XCTAssertNil(contact.callURL)
        contact.phone = "+61 (4) 1234-5678"
        XCTAssertEqual(contact.callURL?.absoluteString, "tel:+61412345678")
        let text = EmergencyContact.message(fallAt: nil, position: Coordinate(latitude: -33.85, longitude: 151.25))
        XCTAssertTrue(text.contains("-33.85000,151.25000"))
        let link = contact.messageURL(text)?.absoluteString ?? ""
        XCTAssertTrue(link.hasPrefix("sms:+61412345678&body=I%20may"))
        // The map link has its own & and ?, which mustn't cut the message short.
        XCTAssertEqual(link.filter { $0 == "&" }.count, 1)
        XCTAssertFalse(link.contains("?"))
    }

    func testGroupHearsAtOnce() {
        let place = Coordinate(latitude: -33.85, longitude: 151.25)
        var pacer = SharePacer()
        XCTAssertTrue(pacer.shouldSend(at: t0, place: place, isOverboard: true))
        XCTAssertFalse(pacer.shouldSend(at: t0.addingTimeInterval(1), place: place, isOverboard: true))
        XCTAssertTrue(pacer.shouldSend(at: t0.addingTimeInterval(2), place: place, isOverboard: true, needsHelp: true))
    }

    func testOffUntilTurnedOn() throws {
        XCTAssertFalse(RideSettings().emergencyCheck)
        XCTAssertFalse(RideSettings().emergencyAlertsGroup)
        var settings = RideSettings()
        settings.emergencyContact.phone = "123"
        XCTAssertEqual(try RideSettings.decode(settings.encoded()).emergencyContact.phone, "123")
    }
}
