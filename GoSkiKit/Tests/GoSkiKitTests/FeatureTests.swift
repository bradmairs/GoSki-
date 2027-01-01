import XCTest
@testable import GoSkiKit

private let t0 = Date(timeIntervalSince1970: 1_750_000_000)
private let dock = Coordinate(latitude: 25.76, longitude: -80.14)

/// Feeds 1 Hz fixes along straight legs, each (speed, seconds, course).
private func drive(_ engine: RideEngine, _ legs: [(Double, Int, Double)], from start: Coordinate = dock) {
    var (p, t) = (start, 0)
    for (speed, seconds, course) in legs {
        for _ in 0..<seconds {
            if t > 0 { p = p.moved(metres: speed, bearing: course) }
            engine.ingest(LocationFix(time: t0.addingTimeInterval(Double(t)), coordinate: p, speed: speed, course: course, horizontalAccuracy: 5))
            t += 1
        }
    }
}

private func engine(_ mode: RideMode = .free, _ change: (inout RideSettings) -> Void = { _ in }) -> RideEngine {
    var s = RideSettings()
    s.mode = mode
    s.fuelAlerts = false
    s.sunsetAlert = false
    change(&s)
    return RideEngine(settings: s, source: .watch, start: t0)
}

final class SlowZoneTests: XCTestCase {
    func testHoveringAroundTheLimitDoesNotBuzzNonStop() {
        var monitor = SlowZoneMonitor()
        let zones = [SlowZone(name: "Marina", center: dock, radius: 100, limit: 3)]
        let warnings = (0..<17).filter { monitor.ingest(time: t0.addingTimeInterval(Double($0)), place: dock, speed: $0 % 2 == 0 ? 3.1 : 2.9, zones: zones).warn }
        XCTAssertEqual(warnings, [0, 8, 16])
    }

    func testBuzzesRepeatedlyWhileSpeedingInsideOnly() {
        let zone = SlowZone(name: "Marina", center: dock.moved(metres: 500, bearing: 90), radius: 100, limit: 3)
        let e = engine { $0.slowZones = [zone] }
        // Through the 200 m zone at 10 m/s: about 20 s inside.
        drive(e, [(10, 100, 90)])
        XCTAssertEqual(e.drainAlerts(), Array(repeating: .slowZone(name: "Marina"), count: 3))
        XCTAssertNil(e.snapshot(at: t0.addingTimeInterval(99)).slowZone)

        let slow = engine { $0.slowZones = [zone] }
        drive(slow, [(2.5, 30, 90)], from: zone.center)
        XCTAssertTrue(slow.drainAlerts().isEmpty)
        let s = slow.snapshot(at: t0.addingTimeInterval(29))
        XCTAssertEqual(s.slowZone?.name, "Marina")
        XCTAssertFalse(s.isOverZoneLimit)
    }

    func testStrictestOverlappingZoneWins() {
        var monitor = SlowZoneMonitor()
        let zones = [SlowZone(name: "Bay", center: dock, radius: 500, limit: 8), SlowZone(name: "Swimmers", center: dock, radius: 50, limit: 2)]
        XCTAssertEqual(monitor.ingest(time: t0, place: dock, speed: 5, zones: zones).zone?.name, "Swimmers")
        XCTAssertFalse(monitor.ingest(time: t0.addingTimeInterval(1), place: dock.moved(metres: 200, bearing: 0), speed: 5, zones: zones).warn)
    }
}

final class LapTests: XCTestCase {
    /// A 400 m × 100 m rectangle at 10 m/s, starting mid-side: 100 s a lap.
    private func rectangle(_ speed: Double, laps: Int) -> [(Double, Int, Double)] {
        let s = { (metres: Double) in Int(metres / speed) }
        return (0..<laps).flatMap { _ in [(speed, s(200), 0.0), (speed, s(100), 90), (speed, s(400), 180), (speed, s(100), 270), (speed, s(200), 0)] }
    }

    func testTimesLapsOnlyInTheRightDirection() throws {
        // The line is crossed on the near side; the far side passes 100 m away going the other way.
        let course = Course(name: "Test", line: dock.moved(metres: 5, bearing: 0), heading: 0)
        let e = engine(.laps) { $0.courses = [course]; $0.courseID = course.id }
        drive(e, rectangle(10, laps: 3) + [(10, 3, 0)])
        let s = e.ride(endingAt: t0.addingTimeInterval(303)).summary
        let laps = try XCTUnwrap(s.laps)
        XCTAssertEqual(laps.count, 3)
        for lap in laps {
            XCTAssertEqual(lap.duration, 100, accuracy: 0.3)
            XCTAssertEqual(lap.distance, 1000, accuracy: 5)
        }
        XCTAssertEqual(s.course?.best?.splits.first, 0)
        XCTAssertEqual(s.course?.best?.splits.last ?? 0, s.course?.best?.duration ?? -1, accuracy: 0.01)
    }

    func testRacingTheBestLap() {
        var course = Course(name: "Test", line: dock.moved(metres: 5, bearing: 0), heading: 0)
        course.best = Course.Best(duration: 100, date: t0, splits: [0, 100], distance: 1000)
        let e = engine(.laps) { $0.courses = [course]; $0.courseID = course.id }
        drive(e, Array(rectangle(20, laps: 1).prefix(3)))
        // At twice the speed, 30-odd seconds in, we're as far ahead as the time taken.
        let live = e.snapshot(at: t0.addingTimeInterval(34))
        XCTAssertEqual(live.lapDelta ?? 0, -34, accuracy: 1)
        XCTAssertEqual(live.bestLap, 100)
    }

    func testDemoLapsImproveAndAreAnnounced() throws {
        let e = DemoRide.laps(start: t0)
        let s = e.ride(endingAt: t0.addingTimeInterval(400)).summary
        let laps = try XCTUnwrap(s.laps)
        XCTAssertGreaterThan(laps.count, 4)
        XCTAssertEqual(s.course?.best?.duration, laps.map(\.duration).min())
        let announced = e.drainAlerts().filter { if case .lap = $0 { true } else { false } }
        XCTAssertEqual(announced.count, laps.count)
    }

    func testStartLineNeedsMovement() {
        let e = engine(.laps)
        drive(e, [(0, 5, 0)])
        XCTAssertFalse(e.setStartLine(at: t0.addingTimeInterval(4)))
        XCTAssertFalse(engine(.free).setStartLine(at: t0))
    }

    func testPauseAbandonsTheLap() {
        let course = Course(name: "Test", line: dock.moved(metres: 5, bearing: 0), heading: 0)
        let e = engine(.laps) { $0.courses = [course]; $0.courseID = course.id }
        drive(e, [(10, 20, 0)])
        XCTAssertNotNil(e.snapshot(at: t0.addingTimeInterval(20)).lapElapsed)
        e.pause(at: t0.addingTimeInterval(20))
        e.resume(at: t0.addingTimeInterval(60))
        XCTAssertNil(e.snapshot(at: t0.addingTimeInterval(61)).lapElapsed)
    }

    func testKeepingACourseNeverLosesAFasterBest() {
        var s = RideSettings()
        var course = Course(name: "Bay", line: dock, heading: 0)
        course.best = .init(duration: 50, date: t0, splits: [0, 50], distance: 800)
        s.keep(course)
        XCTAssertEqual(s.course?.best?.duration, 50)
        course.best?.duration = 60
        s.keep(course)
        XCTAssertEqual(s.courses.count, 1)
        XCTAssertEqual(s.course?.best?.duration, 50)
    }
}

final class TowTests: XCTestCase {
    func testCountsRuns() throws {
        let e = engine(.tow)
        // A run with a brief dip, a fall, a false start, then a run still going at the end.
        drive(e, [(1, 10, 0), (9, 40, 0), (2, 2, 0), (9, 20, 0), (0.5, 30, 0), (6, 4, 0), (0.5, 20, 0), (10, 30, 0)])
        let runs = try XCTUnwrap(e.ride(endingAt: t0.addingTimeInterval(156)).summary.towRuns)
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs[0].duration, 62, accuracy: 1)
        XCTAssertEqual(runs[0].topSpeed, 9)
        XCTAssertEqual(runs[0].averageSpeed, 8.7, accuracy: 0.3)
        XCTAssertEqual(runs[1].duration, 29, accuracy: 1)
        XCTAssertEqual(e.drainAlerts().count, 1)
    }

    func testOtherModesDontCount() {
        let e = engine()
        drive(e, [(9, 40, 0), (0, 10, 0)])
        XCTAssertNil(e.ride(endingAt: t0).summary.towRuns)
    }
}

final class ServiceTests: XCTestCase {
    private func ride(_ source: RideSummary.Source, hours: Double) -> RideSummary {
        var r = RideSummary(title: "", source: source, start: t0, end: t0)
        r.activeDuration = hours * 3600
        return r
    }

    func testHoursAndDueDates() {
        var log = ServiceLog()
        log.setTotal(40)
        log.add(ride(.watch, hours: 4))
        log.add(ride(.phone, hours: 2))
        XCTAssertEqual(log.totalHours, 46)
        XCTAssertEqual(log.status(at: t0), .soon)
        log.add(ride(.watch, hours: 5))
        XCTAssertEqual(log.status(at: t0), .due)
        log.markServiced(at: t0, note: "Oil")
        XCTAssertEqual(log.hoursLeft, 50)
        XCTAssertEqual(log.status(at: t0), .fine)
        XCTAssertEqual(log.status(at: t0.addingTimeInterval(345 * 86400)), .soon)
        XCTAssertEqual(log.status(at: t0.addingTimeInterval(370 * 86400)), .due)
        log.setTotal(60)
        XCTAssertEqual(log.totalHours, 60)
        log.isOn = false
        XCTAssertEqual(log.status(at: .distantFuture), .fine)
    }

    func testMergeKeepsBothDevicesHours() {
        var phone = RideSettings(), watch = RideSettings()
        phone.modified = t0
        phone.service.phoneHours = 3
        phone.maxHeartRate = 170
        watch.modified = t0.addingTimeInterval(10)
        watch.service.watchHours = 5
        for merged in [phone.merged(with: watch), watch.merged(with: phone)] {
            XCTAssertEqual(merged.service.totalHours, 8)
            XCTAssertEqual(merged.maxHeartRate, 190)
            XCTAssertEqual(merged, merged.merged(with: merged))
        }
    }
}

final class CompatibilityTests: XCTestCase {
    func testOldSettingsKeepTheirValues() throws {
        let old = Data(#"{"units":"imperial","craft":{"name":"Spark","tankCapacity":30},"maxHeartRate":180}"#.utf8)
        let s = try RideSettings.decode(old)
        XCTAssertEqual(s.units, .imperial)
        XCTAssertEqual(s.craft.name, "Spark")
        XCTAssertEqual(s.craft.idleBurn, 3)
        XCTAssertEqual(s.service.intervalHours, 50)
        var full = RideSettings()
        full.slowZones = [SlowZone(name: "A", center: dock, radius: 50, limit: 2)]
        full.speedLimit = 10
        XCTAssertEqual(try RideSettings.decode(RideStore.encoder().encode(full)), full)
    }

    func testOldRidesStillOpen() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: RideStore.encoder().encode(DemoRide.make(start: t0, minutes: 4).summary)) as? [String: Any])
        for key in ["mode", "laps", "course", "towRuns"] { json[key] = nil }
        let old = try RideStore.decoder().decode(RideSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.laps)
    }
}

final class ReplayTests: XCTestCase {
    func testRunsFromStartToFinishSkippingPauses() throws {
        var ride = DemoRide.make(start: t0, minutes: 4)
        for i in 120..<ride.track.count {
            ride.track[i].segment = 1
            ride.track[i].time += 600
        }
        for i in ride.summary.jumps.indices where ride.summary.jumps[i].time >= t0.addingTimeInterval(120) { ride.summary.jumps[i].time += 600 }
        let replay = try XCTUnwrap(Replay(ride, seconds: 10, framesPerSecond: 30))
        XCTAssertEqual(replay.frameCount, 300)
        let (first, last) = (replay.frame(0), replay.frame(299))
        XCTAssertEqual(first.coordinate, ride.track.first?.coordinate)
        XCTAssertEqual(last.coordinate.distance(to: ride.track.last!.coordinate), 0, accuracy: 0.01)
        XCTAssertEqual(last.elapsed, 238, accuracy: 0.01)
        XCTAssertEqual(last.jumpCount, ride.summary.jumps.count)
        XCTAssertEqual(last.topSpeedSoFar, ride.track.map(\.speed).max())
        XCTAssertTrue((0..<300).contains { replay.frame($0).jump != nil })
        XCTAssertFalse((0..<300).allSatisfy { replay.frame($0).jump != nil })
    }

    func testNeedsATrack() {
        XCTAssertNil(Replay(Ride(summary: DemoRide.make(start: t0, minutes: 1).summary, track: [])))
    }
}

final class GroupTests: XCTestCase {
    func testSharingIsOffUntilStartedAndEndsForGood() {
        var s = RideSettings()
        XCTAssertFalse(s.isSharing(at: t0))
        s.shareStarted = t0
        XCTAssertFalse(s.isSharing(at: t0), "needs a group")
        s.groupID = "g"
        XCTAssertTrue(s.isSharing(at: t0.addingTimeInterval(60)))
        XCTAssertFalse(s.isSharing(at: t0.addingTimeInterval(13 * 3600)), "lapses")

        // The watch ends the ride; the phone changes something else later without having heard.
        var watch = s, phone = s
        watch.shareEnded = t0.addingTimeInterval(3600)
        watch.modified = t0.addingTimeInterval(3600)
        phone.maxHeartRate = 175
        phone.modified = t0.addingTimeInterval(3700)
        for merged in [watch.merged(with: phone), phone.merged(with: watch)] {
            XCTAssertEqual(merged.maxHeartRate, 175)
            XCTAssertFalse(merged.isSharing(at: t0.addingTimeInterval(3800)))
        }
        s.shareEnded = t0.addingTimeInterval(3600)
        s.shareStarted = t0.addingTimeInterval(4000)
        XCTAssertTrue(s.isSharing(at: t0.addingTimeInterval(4001)))
    }

    func testPacing() {
        var p = SharePacer()
        let far = dock.moved(metres: 200, bearing: 0)
        XCTAssertTrue(p.shouldSend(at: t0, place: dock, isOverboard: false))
        XCTAssertFalse(p.shouldSend(at: t0.addingTimeInterval(5), place: far, isOverboard: false))
        XCTAssertTrue(p.shouldSend(at: t0.addingTimeInterval(6), place: far, isOverboard: true), "overboard goes at once")
        XCTAssertFalse(p.shouldSend(at: t0.addingTimeInterval(30), place: far, isOverboard: true))
        XCTAssertTrue(p.shouldSend(at: t0.addingTimeInterval(52), place: far, isOverboard: true))
        p.retry(after: 20, from: t0.addingTimeInterval(52))
        XCTAssertFalse(p.shouldSend(at: t0.addingTimeInterval(60), place: dock, isOverboard: true))
        XCTAssertTrue(p.shouldSend(at: t0.addingTimeInterval(73), place: dock, isOverboard: true))
    }

    func testPositionsExpire() {
        var r = Rider(id: "a", name: "Sam", coordinate: dock, speed: 0, updated: t0, isOverboard: false)
        XCTAssertEqual(r.freshness(at: t0.addingTimeInterval(30)), .live)
        XCTAssertEqual(r.freshness(at: t0.addingTimeInterval(300)), .old)
        XCTAssertEqual(r.freshness(at: t0.addingTimeInterval(1200)), .gone)
        r.isOverboard = true
        XCTAssertEqual(r.freshness(at: t0.addingTimeInterval(1200)), .old)
    }
}

final class ParcelTests: XCTestCase {
    func testRideSurvivesBeingSentInPieces() throws {
        let ride = DemoRide.make(start: t0, minutes: 30)
        let data = try RideStore.encoder().encode(ride)
        let pieces = Parcel.split(data)
        XCTAssertGreaterThan(pieces.count, 2)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 50_000 })

        var box = Parcel.Assembler()
        // Broken off part-way, then sent again from the start, with one piece repeated.
        XCTAssertNil(box.add(Data("junk".utf8), number: 0, of: pieces.count, id: "a"))
        XCTAssertNil(box.add(Data("junk".utf8), number: 1, of: pieces.count, id: "a"))
        var result: Data?
        for (i, piece) in pieces.enumerated() {
            XCTAssertNil(result)
            result = box.add(piece, number: i, of: pieces.count, id: "a")
            if i == 1, pieces.count > 2 { XCTAssertNil(box.add(piece, number: i, of: pieces.count, id: "a")) }
        }
        XCTAssertEqual(result, data)
        XCTAssertEqual(try RideStore.decoder().decode(Ride.self, from: XCTUnwrap(result)).track.count, ride.track.count)
        XCTAssertNil(box.add(Data(), number: 3, of: 2, id: "a"))
    }
}

final class ReliabilityTests: XCTestCase {
    func testInterruptedRideIsFiledExactlyOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try RideStore(directory: folder)
        let ride = DemoRide.make(start: t0, minutes: 5)
        try store.saveCheckpoint(Checkpoint(finished: ride))
        XCTAssertEqual(store.recoverCheckpoint()?.id, ride.id)
        XCTAssertNil(store.recoverCheckpoint())

        // Saved by the rider, but the app died before clearing the checkpoint.
        try store.saveCheckpoint(Checkpoint(finished: ride))
        XCTAssertNil(store.recoverCheckpoint())
        XCTAssertEqual(store.summaries().count, 1)

        // A half-written file must not stop the app or hide other rides.
        try Data("{\"summ".utf8).write(to: folder.appendingPathComponent("unfinished"))
        try Data("junk".utf8).write(to: folder.appendingPathComponent("\(UUID().uuidString).ride"))
        XCTAssertNil(store.recoverCheckpoint())
        XCTAssertEqual(store.summaries().count, 1)
    }

    func testGPSStaysOnWhilePaused() {
        let engine = RideEngine(settings: RideSettings(), source: .watch, start: t0)
        func fix(_ t: Double) { engine.ingest(LocationFix(time: t0.addingTimeInterval(t), coordinate: dock, speed: 0, course: -1, horizontalAccuracy: 5)) }
        fix(1)
        engine.pause(at: t0.addingTimeInterval(2))
        fix(60)
        XCTAssertTrue(engine.snapshot(at: t0.addingTimeInterval(61)).hasGPS)
        XCTAssertFalse(engine.snapshot(at: t0.addingTimeInterval(80)).hasGPS)
    }

    func testRoughInputNeverBreaksARide() throws {
        var random = SystemRandomNumberGenerator()
        for mode in RideMode.allCases {
            var settings = RideSettings()
            settings.mode = mode
            let engine = RideEngine(settings: settings, source: .watch, start: t0)
            var time = t0
            for i in 0..<3000 {
                time += Double.random(in: -2...6, using: &random)
                let place = dock.moved(metres: .random(in: 0...3000, using: &random), bearing: .random(in: 0...360, using: &random))
                engine.ingest(LocationFix(time: time, coordinate: place, speed: .random(in: -1...90, using: &random),
                                          course: .random(in: -1...360, using: &random), horizontalAccuracy: .random(in: -1...60, using: &random)))
                engine.ingest(MotionSample(time: time, g: .random(in: 0...8, using: &random)))
                engine.ingest(heartRate: .random(in: -1...230, using: &random), at: time)
                if i % 200 == 50 { engine.pause(at: time) }
                if i % 200 == 70 { engine.resume(at: time) }
                if i % 500 == 0 { engine.setStartLine(at: time) }
                _ = engine.snapshot(at: time)
            }
            let ride = engine.ride(endingAt: time)
            XCTAssertLessThanOrEqual(ride.summary.topSpeed, 65)
            XCTAssertTrue(ride.summary.distance.isFinite && ride.summary.distance >= 0)
            XCTAssertEqual(ride.track.map(\.time), ride.track.map(\.time).sorted())
            // Anything not a real number would make saving fail.
            XCTAssertNoThrow(try RideStore.decoder().decode(Ride.self, from: RideStore.encoder().encode(ride)))
        }
    }
}

final class SkiTests: XCTestCase {
    private func ride(_ hours: Double, skiID: UUID? = nil, source: RideSummary.Source = .watch) -> RideSummary {
        var r = RideSummary(title: "", source: source, start: t0, end: t0.addingTimeInterval(hours * 3600))
        r.activeDuration = hours * 3600
        r.skiID = skiID
        return r
    }

    /// Both devices on build 3, each with what the other may have missed.
    private func oldData(hours: Double, modified: Double) -> Data {
        Data(#"{"units":"metric","craft":{"name":"Spark","tankCapacity":30},"service":{"startingHours":40,"watchHours":\#(hours),"intervalHours":25,"entries":[{"id":"11111111-0000-0000-0000-000000000000","date":1000,"hours":30,"note":""}]},"modified":\#(modified)}"#.utf8)
    }

    func testUpdatingKeepsEverythingOnTheFirstSki() throws {
        let phone = try RideSettings.decode(oldData(hours: 1, modified: 5_000_000))
        let watch = try RideSettings.decode(oldData(hours: 3, modified: 4_000_000))
        XCTAssertEqual(phone.skis.count, 1)
        for merged in [phone.merged(with: watch), watch.merged(with: phone)] {
            XCTAssertEqual(merged.skis.count, 1)
            XCTAssertEqual(merged.craft.name, "Spark")
            XCTAssertEqual(merged.craft.tankCapacity, 30)
            XCTAssertEqual(merged.service.totalHours, 43)
            XCTAssertEqual(merged.service.entries.count, 1)
            XCTAssertEqual(merged.skiName(of: ride(1)), "Spark")
        }
        let again = try RideSettings.decode(phone.encoded())
        XCTAssertEqual(again.skis.map(\.craft), phone.skis.map(\.craft))
    }

    func testDeviceStillOnTheOldVersionCantLoseSkis() throws {
        var new = try RideSettings.decode(oldData(hours: 1, modified: 1_000))
        let before = new
        let second = new.addSki(at: t0)
        new.skiID = second.id
        new.stamp(since: before, at: t0)
        // The old version still sees its ski.
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: new.encoded()) as? [String: Any])
        XCTAssertEqual((sent["craft"] as? [String: Any])?["name"] as? String, "Spark")
        // It records a ride and sends newer settings that know only one ski.
        let old = try RideSettings.decode(oldData(hours: 2, modified: t0.timeIntervalSince1970 * 1000 + 60_000))
        let merged = new.merged(with: old)
        XCTAssertEqual(merged.skis.count, 2)
        XCTAssertEqual(merged.skiID, second.id)
        XCTAssertEqual(merged[ski: Ski.firstID].service.totalHours, 42)
    }

    func testBothDevicesChangingThingsApart() throws {
        let base = RideSettings()
        var phone = base
        let second = phone.addSki(at: t0)
        phone[ski: second.id].craft.name = "Racer"
        phone.service.markServiced(at: t0)
        phone[ski: Ski.firstID].craft.name = "Cruiser"
        phone.stamp(since: base, at: t0)

        // Later, out of range, the watch records a ride and changes a setting.
        var watch = base
        watch.countHours(of: ride(2, skiID: Ski.firstID))
        watch.maxHeartRate = 170
        watch.stamp(since: base, at: t0.addingTimeInterval(600))

        let (a, b) = (phone.merged(with: watch), watch.merged(with: phone))
        XCTAssertEqual(a, b, "both must settle on the same thing")
        XCTAssertEqual(a.merged(with: b), a)
        XCTAssertEqual(a.skis.map(\.name), ["Cruiser", "Racer"])
        XCTAssertEqual(a[ski: Ski.firstID].service.totalHours, 2)
        XCTAssertEqual(a[ski: Ski.firstID].service.entries.count, 1)
        XCTAssertEqual(a.maxHeartRate, 170)
    }

    func testEqualTimesStillSettle() {
        var a = RideSettings(), b = RideSettings()
        a.craft.name = "A"
        b.craft.name = "B"
        a.stamp(since: RideSettings(), at: t0)
        b.stamp(since: RideSettings(), at: t0)
        XCTAssertEqual(a.merged(with: b), b.merged(with: a))
    }

    func testRemovingASkiKeepsItsRides() {
        var s = RideSettings()
        s.removeSki(Ski.firstID)
        XCTAssertEqual(s.activeSkis.count, 1, "the last ski stays")
        let second = s.addSki(at: t0)
        s.skiID = second.id
        let old = s
        s.removeSki(second.id)
        s.stamp(since: old, at: t0)
        XCTAssertEqual(s.skiID, Ski.firstID)
        XCTAssertEqual(s.skiName(of: ride(1, skiID: second.id)), "Ski 2")
        // The other device edits it without having heard.
        var other = old
        other[ski: second.id].craft.name = "New name"
        other.stamp(since: old, at: t0.addingTimeInterval(60))
        XCTAssertEqual(s.merged(with: other).activeSkis.map(\.id), [Ski.firstID])
        XCTAssertEqual(other.merged(with: s).skiID, Ski.firstID)
        // Each removes the other's only ski.
        var x = old, y = old
        x.removeSki(Ski.firstID)
        y.removeSki(second.id)
        XCTAssertEqual(x.merged(with: y).activeSkis.count, 1)
    }

    func testMovingARideMovesItsHours() {
        var s = RideSettings()
        let second = s.addSki(at: t0)
        let r = ride(2, skiID: Ski.firstID)
        s.countHours(of: r)
        let before = s
        s.move(r, to: second.id)
        s.move(r, to: second.id)
        XCTAssertEqual(s[ski: Ski.firstID].service.totalHours, 0)
        XCTAssertEqual(s[ski: second.id].service.totalHours, 2)
        XCTAssertEqual(s.skiName(of: r), "Ski 2")
        s.stamp(since: before, at: t0.addingTimeInterval(5))
        XCTAssertEqual(before.merged(with: s)[ski: Ski.firstID].service.totalHours, 0)
        XCTAssertEqual(before.merged(with: s).skiID(of: r), second.id)
    }

    func testRideIsRecordedOnTheChosenSki() {
        var s = RideSettings()
        let second = s.addSki(at: t0)
        s.skiID = second.id
        s.craft.tankCapacity = 20
        let engine = RideEngine(settings: s, source: .watch, start: t0)
        XCTAssertEqual(engine.ride(endingAt: t0.addingTimeInterval(60)).summary.skiID, second.id)
        XCTAssertEqual(engine.snapshot(at: t0).fuelRemaining, 20)
        XCTAssertEqual(s[ski: Ski.firstID].craft.tankCapacity, 70)
    }
}

final class ChartTests: XCTestCase {
    func testAxisMarksAreWholeDistinctAndCoverEverything() {
        for units in UnitSystem.allCases {
            for top in stride(from: 0.0, through: 45, by: 0.37) {
                let values = [0, units.speed(top)]
                for intervals in 2...5 {
                    let axis = ChartAxis.covering(values, startsAtZero: true, maxIntervals: intervals)
                    XCTAssertEqual(axis.lower, 0)
                    XCTAssertGreaterThanOrEqual(axis.upper, values[1])
                    XCTAssertTrue((2...intervals + 1).contains(axis.marks.count))
                    XCTAssertEqual(Set(axis.marks.map { Int($0) }).count, axis.marks.count, "labels repeat at \(top)")
                    XCTAssertTrue(axis.marks.allSatisfy { $0 == $0.rounded() })
                }
            }
        }
        let heart = ChartAxis.covering([94, 168], startsAtZero: false, maxIntervals: 4)
        XCTAssertEqual(heart.marks, [75, 100, 125, 150, 175])
        XCTAssertEqual(ChartAxis.covering([84, 168], startsAtZero: false, maxIntervals: 3).marks, [50, 100, 150, 200])
        XCTAssertEqual(ChartAxis.covering([120, 120], startsAtZero: false, maxIntervals: 3).marks, [120, 121])
        XCTAssertEqual(ChartAxis.covering([], startsAtZero: true, maxIntervals: 3).marks, [0, 1])
    }

    func testTimeMarks() {
        for length in [0, 1, 8, 45, 119, 120, 300, 1079, 3600, 7200, 21600, 43200.0] {
            for most in [3, 5] {
                let axis = ChartAxis.time(length: length, maxMarks: most)
                XCTAssertTrue((1...most).contains(axis.marks.count), "\(length)")
                XCTAssertEqual(axis.marks.first, 0)
                XCTAssertTrue(axis.marks.allSatisfy { $0 == 0 || $0 < length })
                let labels = axis.marks.map { $0 / axis.secondsPerUnit }
                XCTAssertTrue(labels.allSatisfy { $0 == $0.rounded() })
            }
        }
        let hour = ChartAxis.time(length: 3600, maxMarks: 5)
        XCTAssertEqual(hour.marks.map { $0 / hour.secondsPerUnit }, [0, 15, 30, 45])
        XCTAssertEqual(hour.unit, "min")
        XCTAssertEqual(ChartAxis.time(length: 50, maxMarks: 5).unit, "s")
    }

    func testThinnedGraphStillShowsTheFastestMoment() {
        var ride = DemoRide.make(start: t0, minutes: 240)
        ride.track[7001].speed = 31
        ride.summary.topSpeed = 31
        ride.track[9001].speed = 60
        let points = Analysis.charted(ride, limit: 150)
        XCTAssertLessThan(points.count, 200)
        XCTAssertEqual(points.map(\.speed).max(), 31)
        XCTAssertTrue(points.contains { $0.time == ride.track[7001].time })
        XCTAssertEqual(points.map(\.time), points.map(\.time).sorted())
        XCTAssertEqual(points.last?.time, ride.track.last?.time)
        XCTAssertEqual(points.compactMap(\.heartRate).max(), ride.track.compactMap(\.heartRate).max())
        ride.track = []
        XCTAssertTrue(Analysis.charted(ride, limit: 150).isEmpty)
    }

    func testLinesBreakWhereNothingWasRecorded() {
        func point(_ t: Double, _ bpm: Double?, _ segment: Int = 0) -> TrackPoint {
            TrackPoint(time: t0.addingTimeInterval(t), coordinate: dock, speed: 5, course: nil, heartRate: bpm, segment: segment)
        }
        let points = [point(1, 100), point(2, 101), point(3, nil), point(4, 102), point(5, 103), point(90, 104), point(91, 105, 1)]
        let heart = Analysis.series(points, since: t0) { $0.heartRate }
        XCTAssertEqual(heart.map(\.run), [0, 0, 1, 1, 2, 3])
        XCTAssertEqual(heart.map(\.time), [1, 2, 4, 5, 90, 91])
        XCTAssertEqual(Analysis.series(points, since: t0) { $0.speed }.map(\.run), [0, 0, 0, 0, 0, 1, 2])
        XCTAssertTrue(Analysis.series([], since: t0) { $0.speed }.isEmpty)
    }
}
