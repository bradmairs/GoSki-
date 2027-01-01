import XCTest
@testable import GoSkiKit

final class HeldGTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Plays G readings at 50 a second.
    private func ride(_ parts: [(g: (Int) -> Double, seconds: Double)]) -> RideSummary {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        var n = 0
        for part in parts {
            for _ in 0..<Int((part.seconds * 50).rounded()) {
                engine.ingest(MotionSample(time: start.addingTimeInterval(Double(n) / 50), g: part.g(n)))
                n += 1
            }
        }
        return engine.ride(endingAt: start.addingTimeInterval(Double(n) / 50)).summary
    }

    func testAWaveSlapDoesNotCount() throws {
        let summary = ride([({ _ in 1 }, 3), ({ _ in 7.9 }, 0.1), ({ _ in 1 }, 3)])
        XCTAssertEqual(try XCTUnwrap(summary.heldG), 1, accuracy: 0.01)
        XCTAssertEqual(summary.maxG, 7.9, accuracy: 0.01)
    }

    func testRepeatedSlapsDoNotCount() throws {
        // A hard slap every half second for ten seconds.
        let summary = ride([({ $0 % 25 < 4 ? 8 : 1 }, 10)])
        XCTAssertEqual(try XCTUnwrap(summary.heldG), 1, accuracy: 0.01)
    }

    func testAHardTurnHeldThroughChopCounts() throws {
        let summary = ride([({ _ in 1 }, 2), ({ $0 % 5 == 0 ? 0.6 : 2.2 }, 1.5), ({ _ in 1 }, 2)])
        XCTAssertEqual(try XCTUnwrap(summary.heldG), 2.2, accuracy: 0.01)
    }

    func testReadingsEitherSideOfAPauseAreNotJoined() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        for i in 0..<30 { engine.ingest(MotionSample(time: start.addingTimeInterval(Double(i) / 50), g: 4)) }
        engine.pause(at: start.addingTimeInterval(0.6))
        engine.resume(at: start.addingTimeInterval(0.7))
        for i in 35..<65 { engine.ingest(MotionSample(time: start.addingTimeInterval(Double(i) / 50), g: 4)) }
        XCTAssertNil(engine.ride(endingAt: start.addingTimeInterval(1.3)).summary.heldG)
    }

    func testRidesSavedBeforeThisStillOpen() throws {
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: RideStore.encoder().encode(ride([({ _ in 1 }, 2)]))) as? [String: Any])
        old["heldG"] = nil
        old["maxG"] = 7.9
        let summary = try RideStore.decoder().decode(RideSummary.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(summary.heldG)
        XCTAssertEqual(summary.maxG, 7.9)
    }
}
