import XCTest
@testable import GoSkiKit

private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

/// Rides made of whatever the sensors might throw up, in any order.
final class StressTests: XCTestCase {
    func testNoInputBreaksARide() throws {
        for seed in 1...120 {
            var random = SeededRandom(seed: UInt64(seed))
            func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &random) < p }
            var settings = RideSettings()
            settings.mode = RideMode.allCases[seed % 3]
            settings.autoPause = seed % 2 == 0
            settings.slowZones = [SlowZone(name: "Z", center: Coordinate(latitude: 0, longitude: 179.999), radius: 300, limit: 3)]
            settings.craft.tankCapacity = seed % 10 == 0 ? 0 : 60
            var engine = RideEngine(settings: settings, source: .watch, start: t0, fuelFraction: 0.7)
            // Across the equator and the 180th meridian.
            var place = Coordinate(latitude: 0.001, longitude: 179.995)
            var (speed, course) = (0.0, 90.0)
            var now = t0
            for _ in 0..<600 {
                now.addTimeInterval(chance(0.02) ? Double.random(in: 5...400, using: &random) : 1)
                speed = max(0, min(35, speed + Double.random(in: -4...4, using: &random)))
                course = Angle.normalized(course + Double.random(in: -30...30, using: &random))
                place = place.moved(metres: speed, bearing: course)
                place.longitude = Angle.difference(from: 0, to: place.longitude)
                var fix = LocationFix(time: now, coordinate: place, speed: speed, course: course, horizontalAccuracy: 5)
                if chance(0.05) { fix.time.addTimeInterval(Double.random(in: -60...4, using: &random)) }
                if chance(0.03) { fix.coordinate = Coordinate(latitude: 10, longitude: 10) }
                if chance(0.03) { fix.speed = [-1, .nan, .infinity, 900].randomElement(using: &random)! }
                if chance(0.03) { fix.course = [-1, .nan].randomElement(using: &random)! }
                if chance(0.03) { fix.horizontalAccuracy = [-1, .nan, 2000].randomElement(using: &random)! }
                if !chance(0.1) { engine.ingest(fix) }
                for i in 0..<5 { engine.ingest(MotionSample(time: now.addingTimeInterval(Double(i) / 50), g: chance(0.01) ? .nan : Double.random(in: 0...6, using: &random))) }
                if chance(0.3) { engine.ingest(heartRate: [0, 60, 140, 210, .nan].randomElement(using: &random)!, at: now.addingTimeInterval(Double.random(in: -5...1, using: &random))) }
                if chance(0.1) { engine.update(activeEnergy: chance(0.1) ? .nan : 5) }
                if chance(0.01) { engine.pause(at: now) }
                if chance(0.02) { engine.resume(at: now) }
                if chance(0.01) { engine.mark(.overboard, at: now) }
                if chance(0.02) { engine.setStartLine(at: now) }
                if chance(0.005) {
                    let saved = try RideStore.encoder().encode(engine.checkpoint(at: now))
                    now.addTimeInterval(Double.random(in: 1...900, using: &random))
                    engine = try XCTUnwrap(RideEngine(resuming: RideStore.decoder().decode(Checkpoint.self, from: saved), settings: settings, at: now))
                }
                // Encoding fails on anything that isn't a number.
                let live = engine.snapshot(at: now)
                XCTAssertNoThrow(try RideStore.encoder().encode(live))
                XCTAssertTrue((0...RideEngine.maxPlausibleSpeed).contains(live.speed))
            }
            var ride = engine.ride(endingAt: now)
            ride.complete()
            let again = try RideStore.decoder().decode(Ride.self, from: RideStore.encoder().encode(ride))
            XCTAssertEqual(again.track.count, ride.track.count)
            let s = ride.summary
            XCTAssertTrue(zip(ride.track, ride.track.dropFirst()).allSatisfy { $0.time < $1.time && $0.segment <= $1.segment }, "out of order, seed \(seed)")
            XCTAssertLessThanOrEqual(s.topSpeed, 35.01, "seed \(seed)")
            XCTAssertLessThanOrEqual(s.averageMovingSpeed, max(s.topSpeed, 0.001) + 0.001)
            XCTAssertLessThanOrEqual(s.activeDuration, now.timeIntervalSince(t0) + 0.001)
            XCTAssertLessThanOrEqual(s.movingDuration, s.activeDuration + 65, "seed \(seed)")
            XCTAssertLessThanOrEqual(s.fuelUsed, settings.craft.tankCapacity)
            // Everything the screens do with a ride.
            _ = (Analysis.charted(ride, limit: 150), Analysis.colouredSections(ride.track, buckets: 12), GPX.export(ride), RouteProgress(ride))
            let comparison = RideComparison(ride, with: again)
            XCTAssertEqual(Set(comparison.samples.map(\.id)).count, comparison.samples.count, "each point on the graph needs its own ID, seed \(seed)")
            if let replay = Replay(ride) { for n in [0, 100, replay.frameCount - 1] { XCTAssertTrue(replay.frame(n).speed.isFinite) } }
        }
    }

    func testAReadingFromBeforeAPauseDoesntTurnUpAfterIt() {
        let engine = RideEngine(settings: RideSettings(), source: .phone, start: t0)
        let dock = Coordinate(latitude: 1, longitude: 1)
        func fix(_ t: Double) -> LocationFix { LocationFix(time: t0.addingTimeInterval(t), coordinate: dock.moved(metres: t * 10, bearing: 0), speed: 10, course: 0, horizontalAccuracy: 5) }
        (1...10).forEach { engine.ingest(fix(Double($0))) }
        engine.pause(at: t0.addingTimeInterval(10.2))
        engine.resume(at: t0.addingTimeInterval(10.8))
        engine.ingest(fix(9.5))
        (11...14).forEach { engine.ingest(fix(Double($0))) }
        XCTAssertEqual(engine.ride(endingAt: t0.addingTimeInterval(15)).track.count, 14)
    }

    /// Files and messages cut short or scrambled must be turned down, never crash.
    func testDamagedFilesAreTurnedDown() throws {
        let store = try RideStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var random = SeededRandom(seed: 5)
        var ride = DemoRide.make(start: t0, minutes: 2)
        ride.complete()
        try store.save(ride)
        let good = try Data(contentsOf: store.rideURL(ride.id))
        let summary = store.directory.appendingPathComponent("\(ride.id.uuidString).summary")
        for round in 0..<300 {
            var bad = round % 2 == 0 ? good.prefix(Int.random(in: 0..<good.count, using: &random)) : good
            if round % 2 == 1 { for _ in 0..<3 { bad[Int.random(in: 0..<bad.count, using: &random)] = UInt8.random(in: 0...255, using: &random) } }
            try Data(bad).write(to: store.rideURL(ride.id))
            try Data(bad.prefix(400)).write(to: summary)
            try Data(bad).write(to: store.directory.appendingPathComponent("unfinished"))
            _ = (store.summaries(), store.checkpoint(), try? store.load(ride.id), try? RideSettings.decode(Data(bad)))
            if let opened = try? store.load(ride.id) { _ = (GPX.export(opened), RouteProgress(opened), Replay(opened), Analysis.charted(opened, limit: 100)) }
        }
        // And back to normal once the file is good again.
        try good.write(to: store.rideURL(ride.id))
        XCTAssertEqual(store.summaries().map(\.id), [ride.id])
        XCTAssertEqual(try store.load(ride.id).track.count, ride.track.count)
    }

    func testRidePiecesInAnyOrder() {
        var random = SeededRandom(seed: 9)
        for size in [1, 49_999, 50_000, 50_001, 260_000] {
            let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
            let pieces = Parcel.split(data)
            var box = Parcel.Assembler()
            // The first piece starts it off. After that anything goes.
            var result = box.add(pieces[0], number: 0, of: pieces.count, id: "a")
            for i in pieces.indices.dropFirst().shuffled(using: &random) { result = box.add(pieces[i], number: i, of: pieces.count, id: "a") }
            XCTAssertEqual(result, data)
        }
    }

    func testExportedTitleIsAlwaysValid() {
        var ride = DemoRide.make(start: t0, minutes: 1)
        ride.summary.title = "Tom & \u{0}\u{1B}<Jerry>\n"
        XCTAssertTrue(GPX.export(ride).contains("<trk><name>Tom &amp; &lt;Jerry&gt;</name>"))
    }

    /// Opening the app reads every ride's entry. This is a computer, so the limits are loose: they catch only a big slip.
    func testALargeLogbookOpensQuickly() throws {
        let store = try RideStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var ride = DemoRide.make(start: t0, minutes: 60)
        ride.complete()
        try store.save(ride)
        for i in 1...400 {
            var copy = ride.summary
            copy.id = UUID()
            copy.start.addTimeInterval(Double(i) * 86400)
            try Data("{}".utf8).write(to: store.rideURL(copy.id))
            try store.save(copy)
        }
        var began = Date()
        let rides = store.summaries()
        print("400 rides listed in", Date().timeIntervalSince(began))
        XCTAssertEqual(rides.count, 401)
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
        began = Date()
        _ = try store.load(ride.id)
        let size = try Data(contentsOf: store.rideURL(ride.id)).count
        print("1 h ride: \(size) bytes, opened in", Date().timeIntervalSince(began))
    }
}
