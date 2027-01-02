import XCTest
@testable import GoSkiKit

private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

final class HarderStressTests: XCTestCase {
    /// Rides along at 15 m/s for 20 s, then hits hard. Returns the time of the hit.
    private func rideAndHit(_ engine: RideEngine) -> Double {
        let dock = Coordinate(latitude: -34.9, longitude: 138.5)
        for t in 1...20 {
            engine.ingest(fix(Double(t), dock.moved(metres: Double(t) * 15, bearing: 0), 15))
            still(engine, from: Double(t), seconds: 1)
        }
        engine.ingest(MotionSample(time: t0.addingTimeInterval(21), g: 5))
        return 21
    }

    private func fix(_ t: Double, _ place: Coordinate, _ speed: Double, accuracy: Double = 5) -> LocationFix {
        LocationFix(time: t0.addingTimeInterval(t), coordinate: place, speed: speed, course: 0, horizontalAccuracy: accuracy)
    }

    private func still(_ engine: RideEngine, from t: Double, seconds: Double) {
        for i in 0..<Int(seconds * 10) { engine.ingest(MotionSample(time: t0.addingTimeInterval(t + Double(i) / 10), g: 1)) }
    }

    private var inWater: Coordinate { Coordinate(latitude: -34.9, longitude: 138.5).moved(metres: 310, bearing: 0) }

    func testAFallIsNoticedWhenTheWatchGoesUnder() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        let hit = rideAndHit(engine)
        // Under water: no positions for 12 s, then one from the surface.
        still(engine, from: hit + 0.1, seconds: 12)
        engine.ingest(fix(hit + 12.5, inWater, 0.3))
        XCTAssertTrue(engine.drainAlerts().contains(.possibleFall))
    }

    func testAFallIsNoticedWhenPositionsAreTooRough() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        let hit = rideAndHit(engine)
        for t in 1...15 {
            still(engine, from: hit + Double(t) - 0.9, seconds: 1)
            engine.ingest(fix(hit + Double(t), inWater, 0.3, accuracy: 80))
        }
        engine.ingest(fix(hit + 16, inWater, 0.3))
        XCTAssertTrue(engine.drainAlerts().contains(.possibleFall))
    }

    func testAFallIsNoticedWithNoPositionEverAgain() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        let hit = rideAndHit(engine)
        still(engine, from: hit + 0.1, seconds: 40)
        XCTAssertTrue(engine.drainAlerts().contains(.possibleFall))
        XCTAssertNotNil(engine.snapshot(at: t0.addingTimeInterval(hit + 40)).overboard)
    }

    func testRidingOnAfterAHitIsntAFall() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        let hit = rideAndHit(engine)
        var place = inWater
        for t in 1...10 {
            place = place.moved(metres: 15, bearing: 0)
            still(engine, from: hit + Double(t) - 0.9, seconds: 1)
            engine.ingest(fix(hit + Double(t), place, 15))
        }
        // Loses reception well after the hit, then stops at the beach.
        still(engine, from: hit + 10.1, seconds: 40)
        engine.ingest(fix(hit + 51, place, 0))
        XCTAssertFalse(engine.drainAlerts().contains(.possibleFall))
    }

    /// Hard hits all day in rough water, with reception coming and going, while riding on.
    func testRoughWaterWithPatchyReceptionRaisesNoFalseFalls() {
        for seed in 1...40 {
            var random = SeededRandom(seed: UInt64(seed))
            let engine = RideEngine(settings: RideSettings(), source: .watch, start: t0)
            var place = Coordinate(latitude: -34.9, longitude: 138.5)
            var lostUntil = 0.0
            for t in 1...1800 {
                place = place.moved(metres: 15, bearing: 0)
                if Double(t) > lostUntil + 5, Int.random(in: 0..<100, using: &random) == 0 { lostUntil = Double(t) + Double.random(in: 3...25, using: &random) }
                if Double(t) > lostUntil { engine.ingest(fix(Double(t), place, 15)) }
                for i in 0..<10 {
                    engine.ingest(MotionSample(time: t0.addingTimeInterval(Double(t) + Double(i) / 10), g: Int.random(in: 0..<40, using: &random) == 0 ? 5 : 1))
                }
            }
            XCTAssertFalse(engine.drainAlerts().contains(.possibleFall), "seed \(seed)")
        }
    }

    /// The app killed at random, for up to a minute at a time. Saved as the recorder does: on starting, after 10 s and every minute.
    func testARideKilledAgainAndAgainKeepsItsFigures() throws {
        for seed in 1...150 {
            var random = SeededRandom(seed: UInt64(seed))
            var settings = RideSettings()
            settings.autoPause = false
            let whole = RideEngine(settings: settings, source: .watch, start: t0)
            var cut = RideEngine(settings: settings, source: .watch, start: t0)
            var saved = cut.checkpoint(at: t0)
            var (place, course, dead, running) = (Coordinate(latitude: -34.9, longitude: 138.5), 0.0, 0, 0)
            for i in 1...900 {
                let now = t0.addingTimeInterval(Double(i))
                course = Angle.normalized(course + Double.random(in: -5...5, using: &random))
                place = place.moved(metres: 12, bearing: course)
                let fix = LocationFix(time: now, coordinate: place, speed: 12, course: course, horizontalAccuracy: 5)
                whole.ingest(fix)
                if dead > 0 {
                    dead -= 1
                    guard dead == 0 || i == 900 else { continue }
                    dead = 0
                    saved = try RideStore.decoder().decode(Checkpoint.self, from: RideStore.encoder().encode(saved))
                    cut = try XCTUnwrap(RideEngine(resuming: saved, settings: settings, at: now))
                    saved = cut.checkpoint(at: now)
                    running = 0
                }
                cut.ingest(fix)
                running += 1
                if running == 10 || running % 60 == 0 { saved = cut.checkpoint(at: now) }
                if i > 10, i < 900, Int.random(in: 0..<150, using: &random) == 0 { dead = Int.random(in: 2...60, using: &random) }
            }
            let end = t0.addingTimeInterval(900)
            let (a, b) = (whole.ride(endingAt: end).summary, cut.ride(endingAt: end).summary)
            XCTAssertEqual(a.activeDuration, b.activeDuration, accuracy: 0.01, "seed \(seed)")
            XCTAssertEqual(a.movingDuration, b.movingDuration, accuracy: 30, "seed \(seed)")
            XCTAssertEqual(a.distance, b.distance, accuracy: a.distance * 0.06, "seed \(seed)")
        }
    }

    /// A phone and a watch edited at random, with messages late, lost or out of order, must end up the same.
    func testPhoneAndWatchAlwaysAgreeInTheEnd() throws {
        for seed in 1...150 {
            var random = SeededRandom(seed: UInt64(seed))
            func pick(_ n: Int) -> Int { Int.random(in: 0..<n, using: &random) }
            var sides = [RideSettings(), RideSettings()]
            var inbox: [Data?] = [nil, nil]
            var now = t0
            var hours = [0.0, 0.0]
            func deliver(to side: Int) throws {
                guard let data = inbox[side] else { return }
                inbox[side] = nil
                let remote = try RideSettings.decode(data)
                sides[side] = sides[side].merged(with: remote)
                if !sides[side].matches(remote) { inbox[1 - side] = try sides[side].encoded() }
            }
            for _ in 0..<60 {
                now.addTimeInterval(Double(pick(3)) * 0.0004 + Double(pick(3)))
                let side = pick(2), old = sides[side]
                let action = pick(12)
                switch action {
                case 0: sides[side].maxHeartRate = Double(150 + pick(50))
                case 1: sides[side].slowZones.append(SlowZone(name: "Z\(pick(9))", center: Coordinate(latitude: 1, longitude: 2), radius: 100, limit: 3))
                case 2: sides[side].addSki(at: now)
                case 3: sides[side].removeSki(sides[side].activeSkis[pick(sides[side].activeSkis.count)].id)
                case 4: sides[side].skiID = sides[side].activeSkis[pick(sides[side].activeSkis.count)].id
                case 5: sides[side].usesChecklist.toggle()
                case 6:
                    var ride = RideSummary(title: "", source: side == 0 ? .phone : .watch, start: now, end: now)
                    ride.activeDuration = 3600
                    ride.skiID = sides[side].skiID
                    sides[side].countHours(of: ride)
                    hours[side] += 1
                case 7: sides[side].craft.name = "N\(pick(99))"
                case 8: sides[side].speedLimit = pick(2) == 0 ? nil : Double(pick(30))
                case 9: try deliver(to: side)
                case 10: inbox[side] = nil
                default: sides[side].emergencyContact.phone = "\(pick(999))"
                }
                if !(9...10).contains(action), sides[side] != old {
                    sides[side].stamp(since: old, at: now)
                    inbox[1 - side] = try sides[side].encoded()
                }
            }
            // Back in range: each sends what it has.
            inbox = [try sides[1].encoded(), try sides[0].encoded()]
            var rounds = 0
            while inbox[0] != nil || inbox[1] != nil {
                try deliver(to: 0)
                try deliver(to: 1)
                rounds += 1
                guard rounds < 10 else { return XCTFail("never settles, seed \(seed)") }
            }
            XCTAssertTrue(sides[0].matches(sides[1]), "seed \(seed)")
            XCTAssertFalse(sides[0].activeSkis.isEmpty)
            XCTAssertTrue(sides[0].activeSkis.contains { $0.id == sides[0].skiID }, "seed \(seed)")
            let counted = sides[0].skis.reduce(0) { $0 + $1.service.phoneHours + $1.service.watchHours }
            XCTAssertEqual(counted, hours[0] + hours[1], accuracy: 0.001, "engine hours, seed \(seed)")
        }
    }

    /// Backups and imports that keep failing part-way must end with every ride, once.
    func testABackupOverABadConnectionLosesNothing() async throws {
        for seed in 1...12 {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let folder = ShakyFolder(PlainFolder(root.appendingPathComponent("cloud")), seed: UInt64(seed))
            let store = try RideStore(directory: root.appendingPathComponent("a"))
            var ledger: Backup.Ledger = [:]
            var rides: [RideSummary] = []
            func tryUntilDone(_ work: () async throws -> Void) async throws {
                for _ in 0..<400 { do { return try await work() } catch is ShakyFolder.Dropped {} }
                XCTFail("never got through")
            }
            for i in 0..<8 {
                var ride = DemoRide.make(start: t0.addingTimeInterval(Double(i) * 86400), minutes: 1, seed: UInt64(i + 1))
                ride.complete()
                try store.save(ride)
                rides.append(ride.summary)
                let info = BackupInfo(settings: RideSettings(), fuel: FuelTanks(levels: [:], setAt: [:]), rides: rides, deleted: [], at: t0)
                try await tryUntilDone { try await Backup.save(info, from: store, install: "one", to: folder, ledger: &ledger) }
            }
            let gone = rides.removeFirst()
            try store.delete(gone.id)
            rides[0].title = "Renamed"
            try store.save(rides[0])
            let info = BackupInfo(settings: RideSettings(), fuel: FuelTanks(levels: [:], setAt: [:]), rides: rides, deleted: [gone.id.uuidString], at: t0)
            try await tryUntilDone { try await Backup.save(info, from: store, install: "one", to: folder, ledger: &ledger) }

            let other = try RideStore(directory: root.appendingPathComponent("b"))
            for _ in 0..<400 {
                let have = Set(other.summaries().map(\.id))
                if have.count == rides.count { break }
                _ = try? await Backup.load(from: folder, into: other, having: have, deleted: [])
            }
            XCTAssertEqual(Set(other.summaries().map(\.id)), Set(rides.map(\.id)), "seed \(seed)")
            XCTAssertEqual(other.summaries().first { $0.id == rides[0].id }?.title, "Renamed")
        }
    }
}

/// Fails about one call in six, sometimes after the work was done.
private actor ShakyFolder: BackupFolder {
    struct Dropped: Error {}
    let folder: PlainFolder
    var random: SeededRandom

    init(_ folder: PlainFolder, seed: UInt64) {
        self.folder = folder
        random = SeededRandom(seed: seed)
    }

    private func drop() throws { if Int.random(in: 0..<12, using: &random) == 0 { throw Dropped() } }

    func names() throws -> Set<String> { try drop(); return try folder.names() }
    func prepare(_ names: [String]) {}
    func read(_ name: String) throws -> Data { try drop(); return try folder.read(name) }
    func write(_ data: Data, to name: String) throws { try drop(); try folder.write(data, to: name); try drop() }
    func remove(_ name: String) throws { try drop(); try folder.remove(name); try drop() }
}
