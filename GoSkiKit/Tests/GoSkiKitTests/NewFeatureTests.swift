import XCTest
@testable import GoSkiKit

private let t0 = Date(timeIntervalSince1970: 1_780_000_000)
private let launch = Coordinate(latitude: -34.98, longitude: 138.51)

final class NewFeatureTests: XCTestCase {
    // MARK: Turn back

    /// Rides straight out, then back, one reading a second. Returns the metres from launch at each turn back alert, and the engine.
    private func ride(out metres: Double, speed: Double = 15, fuel: Double = 1, settings: RideSettings = RideSettings()) -> (alerts: [Double], engine: RideEngine) {
        let engine = RideEngine(settings: settings, source: .watch, start: t0, fuelFraction: fuel)
        var (alerts, time, distance) = ([Double](), 0.0, 0.0)
        func step(_ course: Double) {
            time += 1
            engine.ingest(LocationFix(time: t0.addingTimeInterval(time), coordinate: launch.moved(metres: distance, bearing: 90), speed: speed, course: course, horizontalAccuracy: 5))
            if engine.drainAlerts().contains(.turnBack) { alerts.append(distance) }
        }
        while distance < metres { distance += speed; step(90) }
        while distance > 50 { distance -= speed; step(270) }
        return (alerts, engine)
    }

    func testTurnBackComesWhileThereIsStillFuelForTheWayBack() throws {
        let (alerts, engine) = ride(out: 9000, fuel: 0.06)
        XCTAssertEqual(alerts.count, 1, "said once")
        let warned = try XCTUnwrap(alerts.first)
        XCTAssertGreaterThan(warned, 1000)
        XCTAssertLessThan(warned, 9000)
        // Turning round there gets you home, with something left.
        let back = ride(out: warned, fuel: 0.06).engine.snapshot(at: t0.addingTimeInterval(5000))
        XCTAssertGreaterThan(back.fuelRemaining, 0)
        XCTAssertEqual(back.isFuelTight, false, "quiet again at the launch")
        XCTAssertNotNil(engine.snapshot(at: t0).isFuelTight)
    }

    func testTurnBackStaysQuietWithPlentyOrCloseByOrOff() {
        XCTAssertEqual(ride(out: 3000).alerts, [])
        XCTAssertEqual(ride(out: 250, fuel: 0.01).alerts, [], "the gauge matters more than the distance")
        var off = RideSettings()
        off.turnBackAlert = false
        XCTAssertEqual(ride(out: 9000, fuel: 0.06, settings: off).alerts, [])
        XCTAssertNil(ride(out: 9000, fuel: 0.06, settings: off).engine.snapshot(at: t0).isFuelTight)
    }

    func testFuelNeededGrowsWithDistanceAndNeverBreaksOnOddSkis() {
        var craft = Craft()
        let near = FuelRange.needed(metres: 1000, averageSpeed: 12, craft: craft)
        XCTAssertEqual(FuelRange.needed(metres: 5000, averageSpeed: 12, craft: craft), near * 5, accuracy: 1e-9)
        XCTAssertEqual(FuelRange.needed(metres: 1000, averageSpeed: 0.1, craft: craft), FuelRange.needed(metres: 1000, averageSpeed: 0, craft: craft), "drifting about doesn't count")
        craft.maxSpeed = 0
        XCTAssertEqual(FuelRange.needed(metres: 1000, averageSpeed: 0, craft: craft), 0)
    }

    // MARK: Spots, checklist and papers

    func testSpotsSyncAndSortAndSurviveLaterKinds() throws {
        var phone = RideSettings()
        let before = phone
        let ramp = Spot(kind: .ramp, place: launch.moved(metres: 900, bearing: 0)), fuel = Spot(kind: .fuel, place: launch.moved(metres: 100, bearing: 0), name: " ")
        phone.spots = [ramp, fuel]
        phone.stamp(since: before, at: t0)
        XCTAssertEqual(RideSettings().merged(with: phone).spots, [ramp, fuel])
        XCTAssertEqual(phone.spots(from: launch).map(\.title), ["Fuel", "Ramp"])
        XCTAssertEqual(phone.spots(from: nil).map(\.title), ["Fuel", "Ramp"])
        let text = String(decoding: try phone.encoded(), as: UTF8.self).replacingOccurrences(of: "\"ramp\"", with: "\"whirlpool\"")
        XCTAssertEqual(try RideSettings.decode(Data(text.utf8)).spots.map(\.kind), [.other, .fuel])
        phone[spot: UUID()].name = "gone"
        XCTAssertEqual(phone.spots, [ramp, fuel])
    }

    func testOldSettingsGetTheStandardChecklist() throws {
        var object = try JSONSerialization.jsonObject(with: RideSettings().encoded()) as! [String: Any]
        for key in ["spots", "checklist", "usesChecklist", "turnBackAlert"] { object[key] = nil }
        let old = try RideSettings.decode(JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old.checklist, ChecklistItem.standard)
        XCTAssertTrue(old.turnBackAlert)
        XCTAssertFalse(old.usesChecklist, "off until it's asked for")
        XCTAssertFalse(RideSettings().usesChecklist)
        var on = old
        on.usesChecklist = true
        on.stamp(since: old, at: t0)
        XCTAssertTrue(old.merged(with: on).usesChecklist, "turned on for the watch too")
        XCTAssertEqual(Set(old.checklist.map(\.id)).count, 4)
    }

    func testTicksLastOneOuting() {
        var ticks = ChecklistTicks()
        let items = ChecklistItem.standard
        XCTAssertEqual(ticks.left(of: items, at: t0), 4)
        ticks.toggle(items[0], at: t0)
        ticks.toggle(items[1], at: t0)
        ticks.toggle(items[1], at: t0)
        XCTAssertEqual(ticks.left(of: items, at: t0.addingTimeInterval(3600)), 3)
        XCTAssertEqual(ticks.left(of: items, at: t0.addingTimeInterval(7 * 3600)), 4)
        ticks.toggle(items[0], at: t0.addingTimeInterval(7 * 3600))
        XCTAssertTrue(ticks.isTicked(items[0], at: t0.addingTimeInterval(7 * 3600)), "an old tick doesn't turn a new one off")
    }

    func testPapersRunningOut() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Adelaide")!
        func day(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: t0)! }
        var ski = Ski(name: "Blue", added: t0), gone = Ski(name: "Sold", added: t0)
        ski.regoExpires = day(20)
        ski.insuranceExpires = day(-1)
        gone.regoExpires = day(1)
        gone.isRemoved = true
        XCTAssertEqual(Expiry.notices(for: [ski, gone], at: t0, calendar: calendar).map(\.text), ["Insurance ran out yesterday", "Rego runs out in 20 days"])
        XCTAssertEqual(Expiry.notices(for: [ski], at: day(-40), calendar: calendar), [])
        let reminders = Expiry.reminders(for: [ski, gone], at: t0, calendar: calendar)
        XCTAssertEqual(reminders.map(\.text), ["Rego runs out in 7 days", "Rego runs out today"])
        for reminder in reminders { XCTAssertEqual(calendar.component(.hour, from: reminder.fire), 9) }
        XCTAssertEqual(Expiry.reminders(for: [ski, Ski(name: "Red", added: t0)], at: t0, calendar: calendar).first?.text, "Blue: Rego runs out in 7 days")
        XCTAssertEqual(Set(Expiry.reminders(for: [ski], at: day(-60), calendar: calendar).map(\.id)).count, 6)
    }

    func testNewThingsAreInTheBackup() {
        var old = RideSettings(), new = RideSettings()
        let before = old
        old.spots = [Spot(kind: .hazard, place: launch, name: "Old pylons")]
        old.checklist = [ChecklistItem(text: "Sunscreen")]
        old.skis[0].regoExpires = t0
        old.stamp(since: before, at: t0)
        let fresh = new
        new.spots = [Spot(kind: .ramp, place: launch)]
        new.stamp(since: fresh, at: t0.addingTimeInterval(100))
        func info(_ s: RideSettings) -> BackupInfo { BackupInfo(settings: s, fuel: FuelTanks(), rides: [], deleted: [], at: t0) }
        let result = info(new).restored(from: info(old), sharing: new, at: t0.addingTimeInterval(200)).settings
        XCTAssertEqual(Set(result.spots.map(\.title)), ["Old pylons", "Ramp"])
        XCTAssertEqual(result.checklist.map(\.text), ["Sunscreen"])
        XCTAssertEqual(result.skis[0].regoExpires, t0)
    }

    // MARK: Photos

    func testPhotosGoWhereTheyWereTaken() {
        func point(_ seconds: Double, _ metres: Double, segment: Int = 0) -> TrackPoint {
            TrackPoint(time: t0.addingTimeInterval(seconds), coordinate: launch.moved(metres: metres, bearing: 90), speed: 10, course: nil, heartRate: nil, segment: segment)
        }
        let track = [point(0, 0), point(10, 100), point(20, 200), point(600, 1000, segment: 1), point(610, 1100, segment: 1)]
        func photo(_ seconds: Double) -> PhotoPins.Photo { PhotoPins.Photo(id: "\(seconds)", time: t0.addingTimeInterval(seconds)) }
        func metres(_ seconds: Double) -> Double { PhotoPins.place(at: t0.addingTimeInterval(seconds), on: track)!.distance(to: launch) }
        XCTAssertEqual(metres(5), 50, accuracy: 1)
        XCTAssertEqual(metres(-5), 0, accuracy: 1)
        XCTAssertEqual(metres(900), 1100, accuracy: 1)
        XCTAssertEqual(metres(60), 200, accuracy: 1, "in a pause, where it began")
        let pins = PhotoPins.pins([photo(605), photo(6), photo(5)], on: track, within: 30)
        XCTAssertEqual(pins.map { $0.photos.map(\.id) }, [["5.0", "6.0"], ["605.0"]])
        XCTAssertEqual(PhotoPins.pins([photo(5)], on: [], within: 30), [])
    }

    // MARK: Room on the watch

    func testTheWatchKeepsTheNewestAndWhateverThePhoneLacks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try RideStore(directory: folder)
        for day in 0..<25 {
            var summary = RideSummary(title: "\(day)", source: .watch, start: t0.addingTimeInterval(Double(day) * 86400), end: t0.addingTimeInterval(Double(day) * 86400 + 60))
            summary.topSpeed = Double(100 - day)
            summary.distance = 1000
            try store.save(Ride(summary: summary, track: []))
        }
        let rides = store.summaries()
        let unsaved = rides[22]
        let clearable = RideStore.clearable(rides, keeping: 20, saved: Set(rides.map(\.id)).subtracting([unsaved.id]))
        XCTAssertEqual(Set(clearable), Set([rides[20], rides[21], rides[23], rides[24]].map(\.id)))
        XCTAssertEqual(RideStore.clearable(rides, keeping: 20, saved: []), [], "a watch without a phone loses nothing")
        for ride in rides where clearable.contains(ride.id) { try store.clear(ride) }
        XCTAssertEqual(store.summaries().count, 21)
        XCTAssertEqual(store.past().count, 4)
        // Records still know the fastest ride, which was the oldest.
        let bests = PersonalBests(store.summaries() + store.past(), units: .metric)
        XCTAssertEqual(bests.topSpeed?.title, "0")
        XCTAssertEqual(bests.rideCount, 25)
        XCTAssertEqual(bests.totalDistance, 25000)
    }
}
