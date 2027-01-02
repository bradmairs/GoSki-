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
        XCTAssertEqual(try XCTUnwrap(summary.heldG3), 1, accuracy: 0.01)
        XCTAssertEqual(summary.maxG, 7.9, accuracy: 0.01)
    }

    func testRepeatedSlapsDoNotCount() throws {
        // A hard slap every half second for ten seconds.
        let summary = ride([({ $0 % 25 < 4 ? 8 : 1 }, 10)])
        XCTAssertEqual(try XCTUnwrap(summary.heldG3), 1, accuracy: 0.01)
    }

    func testOnlyThreeSecondsCounts() throws {
        for (seconds, expected) in [(1.0, 1.0), (2, 1), (2.7, 1), (3.1, 3), (5, 3)] {
            let summary = ride([({ _ in 1 }, 4), ({ _ in 3 }, seconds), ({ _ in 1 }, 4)])
            XCTAssertEqual(try XCTUnwrap(summary.heldG3), expected, accuracy: 0.01, "\(seconds) s")
        }
    }

    func testWavesInARowDoNotAddUp() throws {
        // Most of ten seconds is hard, in bursts of 1.5 s with a calm second between.
        let summary = ride([({ $0 % 125 < 75 ? 4 : 1 }, 10)])
        XCTAssertEqual(try XCTUnwrap(summary.heldG3), 1, accuracy: 0.01)
    }

    func testWhatWasHeldIsTheLowestOfTheThreeSeconds() throws {
        let summary = ride([({ _ in 1 }, 2), ({ _ in 4 }, 1.5), ({ _ in 2 }, 2), ({ _ in 1 }, 2)])
        XCTAssertEqual(try XCTUnwrap(summary.heldG3), 2, accuracy: 0.01)
    }

    func testUnevenReadings() throws {
        // 30 to 60 a second, as a busy watch gives them.
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        var t = 0.0, n = 0
        while t < 12 {
            engine.ingest(MotionSample(time: start.addingTimeInterval(t), g: (4..<7.2).contains(t) ? 2.5 : 1))
            t += [0.016, 0.033, 0.021, 0.028][n % 4]
            n += 1
        }
        XCTAssertEqual(try XCTUnwrap(engine.ride(endingAt: start.addingTimeInterval(12)).summary.heldG3), 2.5, accuracy: 0.01)
    }

    func testNothingHeldShowsADash() {
        for g in [0, 1, 1.14] { XCTAssertEqual(Format.heldG(g), "–") }
        XCTAssertEqual(Format.heldG(2.24), "2.2 g")
    }

    func testAHardTurnHeldThroughChopCounts() throws {
        let summary = ride([({ _ in 1 }, 2), ({ $0 % 5 == 0 ? 0.6 : 2.2 }, 3.5), ({ _ in 1 }, 2)])
        XCTAssertEqual(try XCTUnwrap(summary.heldG3), 2.2, accuracy: 0.01)
    }

    func testReadingsEitherSideOfAPauseAreNotJoined() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: start)
        for i in 0..<100 { engine.ingest(MotionSample(time: start.addingTimeInterval(Double(i) / 50), g: 4)) }
        engine.pause(at: start.addingTimeInterval(2))
        engine.resume(at: start.addingTimeInterval(2.1))
        for i in 105..<205 { engine.ingest(MotionSample(time: start.addingTimeInterval(Double(i) / 50), g: 4)) }
        XCTAssertNil(engine.ride(endingAt: start.addingTimeInterval(4.1)).summary.heldG3)
    }

    func testRidesSavedBeforeThisStillOpen() throws {
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: RideStore.encoder().encode(ride([({ _ in 1 }, 4)]))) as? [String: Any])
        XCTAssertNotNil(old["heldG3"])
        old["heldG3"] = nil
        old["heldG"] = 4.2  // held for one second, by builds 4 to 9
        old["maxG"] = 7.9
        let summary = try RideStore.decoder().decode(RideSummary.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(summary.heldG3)
        XCTAssertEqual(summary.maxG, 7.9)
    }
}
