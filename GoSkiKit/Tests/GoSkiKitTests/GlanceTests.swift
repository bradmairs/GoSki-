import XCTest
@testable import GoSkiKit

final class GlanceTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    func glance(_ elapsed: TimeInterval?, paused: Bool = false) -> RideGlance {
        var live = LiveSnapshot()
        live.elapsed = elapsed ?? 0
        live.isPaused = paused
        return RideGlance(live: elapsed == nil ? nil : live, rides: [], units: .metric, at: t0.addingTimeInterval(elapsed ?? 0))
    }

    func testRedrawsSparingly() {
        XCTAssertTrue(glance(0).needsRedraw(after: nil))
        XCTAssertTrue(glance(0).needsRedraw(after: glance(nil)))
        XCTAssertFalse(glance(60).needsRedraw(after: glance(0)))
        XCTAssertTrue(glance(60, paused: true).needsRedraw(after: glance(0)))
        XCTAssertTrue(glance(600).needsRedraw(after: glance(0)))
        XCTAssertTrue(glance(nil).needsRedraw(after: glance(600)))
        XCTAssertFalse(glance(nil).needsRedraw(after: glance(nil)))
        // Six an hour at most in a steady ride: a day's allowance is 40 or more.
        var (shown, count) = (glance(0), 0)
        for second in 1...3600 {
            let next = glance(Double(second))
            if next.needsRedraw(after: shown) { (shown, count) = (next, count + 1) }
        }
        XCTAssertEqual(count, 6)
    }

    func testClockStopsIfTheAppDoes() {
        let riding = glance(300)
        XCTAssertEqual(riding.riding?.clockStart, t0)
        XCTAssertNotNil(riding.at(t0.addingTimeInterval(600)).riding)
        XCTAssertNil(riding.at(t0.addingTimeInterval(300 + 1801)).riding)
        XCTAssertNil(glance(nil).expires)
    }
}
