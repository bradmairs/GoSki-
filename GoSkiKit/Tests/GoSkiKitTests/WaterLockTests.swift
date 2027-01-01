import XCTest
@testable import GoSkiKit

final class WaterLockTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func testAsksOnceAndGivesTheWatchTimeToLock() {
        var keeper = WaterLockKeeper()
        keeper.request(at: start)
        XCTAssertEqual(keeper.update(at: at(1), isLocked: false, blocker: nil), .askForLock)
        XCTAssertEqual(keeper.update(at: at(2), isLocked: false, blocker: nil), .none)
        XCTAssertEqual(keeper.update(at: at(3), isLocked: true, blocker: nil), .locked(after: 3, tries: 1))
        XCTAssertFalse(keeper.isWaiting)
        XCTAssertEqual(keeper.update(at: at(60), isLocked: true, blocker: nil), .none)
        XCTAssertEqual(keeper.update(at: at(61), isLocked: false, blocker: nil), .unlocked)
        XCTAssertEqual(keeper.update(at: at(62), isLocked: false, blocker: nil), .none)
    }

    func testWaitsForTheAppToBeOnScreenAndThenAsks() {
        var keeper = WaterLockKeeper()
        keeper.request(at: start)
        for second in 1...10 { XCTAssertEqual(keeper.update(at: at(Double(second)), isLocked: false, blocker: .notOnScreen), .none) }
        XCTAssertEqual(keeper.update(at: at(11), isLocked: false, blocker: nil), .askForLock)
    }

    func testALockTheWatchDropsIsAskedForAgainNotTakenAsUnlocking() {
        var keeper = WaterLockKeeper()
        keeper.request(at: start)
        XCTAssertEqual(keeper.update(at: at(1), isLocked: false, blocker: nil), .askForLock)
        XCTAssertEqual(keeper.update(at: at(2), isLocked: true, blocker: nil), .locked(after: 2, tries: 1))
        XCTAssertEqual(keeper.update(at: at(3), isLocked: false, blocker: nil), .none)
        XCTAssertTrue(keeper.isWaiting)
        let actions = (4...8).map { keeper.update(at: at(Double($0)), isLocked: false, blocker: nil) }
        XCTAssertEqual(actions.filter { $0 == .askForLock }.count, 1)
    }

    func testSaysOnceWhenTheWatchIgnoresItAndKeepsAsking() {
        var keeper = WaterLockKeeper()
        keeper.request(at: start)
        let actions = (1...60).map { keeper.update(at: at(Double($0)), isLocked: false, blocker: nil) }
        XCTAssertEqual(actions.filter { if case .failed(4, nil, 0) = $0 { true } else { false } }.count, 1)
        XCTAssertGreaterThan(actions.suffix(30).filter { $0 == .askForLock }.count, 5)
    }

    func testDoesNothingUnlessAsked() {
        var keeper = WaterLockKeeper()
        XCTAssertEqual(keeper.update(at: start, isLocked: false, blocker: nil), .none)
        keeper.request(at: start)
        keeper.cancel()
        XCTAssertEqual(keeper.update(at: at(1), isLocked: false, blocker: nil), .none)
    }
}
