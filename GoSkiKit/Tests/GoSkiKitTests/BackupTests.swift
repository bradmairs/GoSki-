import XCTest
@testable import GoSkiKit

private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

/// Stands in for one iPhone with the app on it.
private final class Phone {
    let store: RideStore
    let install = UUID().uuidString
    var settings = RideSettings()
    var fuel = FuelTanks(levels: [Ski.firstID.uuidString: 1])
    var deleted: [String] = []
    var ledger: Backup.Ledger = [:]
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try RideStore(directory: folder)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    var info: BackupInfo { BackupInfo(settings: settings, fuel: fuel, rides: store.summaries(), deleted: deleted, at: t0) }

    func change(at seconds: Double, _ change: (inout RideSettings) -> Void) {
        let old = settings
        change(&settings)
        settings.stamp(since: old, at: t0.addingTimeInterval(seconds))
    }

    @discardableResult
    func ride(_ day: Int, source: RideSummary.Source = .phone, minutes: Int = 30) throws -> Ride {
        var ride = DemoRide.make(start: t0.addingTimeInterval(Double(day) * 86400), settings: settings, minutes: minutes, seed: UInt64(day + 1))
        ride.summary.source = source
        ride.summary.skiID = settings.skiID
        ride.complete()
        try store.save(ride)
        change(at: Double(day) * 86400) { $0.countHours(of: ride.summary) }
        return ride
    }

    func save(to cloud: BackupFolder) async throws {
        try await Backup.save(info, from: store, install: install, to: cloud, ledger: &ledger)
    }

    @discardableResult
    func load(from cloud: BackupFolder) async throws -> Backup.Found {
        let found = try await Backup.load(from: cloud, into: store, having: Set(store.summaries().map(\.id)), deleted: Set(deleted))
        if let info = found.info {
            let result = self.info.restored(from: info, sharing: settings, at: t0.addingTimeInterval(1e8))
            (settings, fuel, deleted) = (result.settings, result.fuel, result.deleted)
        }
        return found
    }
}

/// Counts what's written, and can lose its connection.
private actor Cloud: BackupFolder {
    var files: [String: Data] = [:]
    var written: [String] = []
    var unreachable: Set<String> = []
    func names() -> Set<String> { Set(files.keys) }
    func prepare(_ names: [String]) {}
    func read(_ name: String) throws -> Data {
        guard !unreachable.contains(name), let data = files[name] else { throw Backup.Problem.unreachable }
        return data
    }
    func write(_ data: Data, to name: String) { files[name] = data; written.append(name) }
    func remove(_ name: String) { files[name] = nil }
    func lose(_ names: Set<String>) { unreachable = names }
    func forgetWrites() { written = [] }
}

final class BackupTests: XCTestCase {
    private let dock = Coordinate(latitude: -34.98, longitude: 138.51)
    private func zone(_ name: String) -> SlowZone { SlowZone(name: name, center: dock, radius: 200, limit: 3) }

    func testANewPhoneGetsEverythingBack() async throws {
        let old = try Phone(), cloud = Cloud()
        let race = old.settings.addSki(at: t0)
        old.change(at: 1) {
            $0[ski: race.id].craft.name = "Race ski"
            $0.slowZones = [self.zone("Marina")]
            $0.units = .nautical
            $0.emergencyContact.phone = "123456"
            $0[ski: race.id].service.startingHours = 12
        }
        for day in 1...3 { try old.ride(day) }
        try old.ride(4, source: .watch)
        var named = try old.store.load(old.store.summaries()[0].id)
        named.summary.title = "To the island 🏝"
        named.summary.notes = "Flat"
        try old.store.save(named)
        old.fuel.set(0.4, for: race.id, at: t0)
        try await old.save(to: cloud)

        let new = try Phone()
        let found = try await new.load(from: cloud)
        XCTAssertEqual([found.added, found.missing, found.unreadable], [4, 0, 0])
        XCTAssertEqual(new.store.summaries(), old.store.summaries())
        for ride in old.store.summaries() { XCTAssertEqual(try new.store.load(ride.id).track, try old.store.load(ride.id).track) }
        XCTAssertEqual(try new.store.load(named.id).summary.notes, "Flat")
        XCTAssertTrue(new.settings.matches(old.settings))
        XCTAssertEqual(new.fuel, old.fuel)
        // Again changes nothing.
        let settings = new.settings
        let again = try await new.load(from: cloud)
        XCTAssertEqual(again.added, 0)
        XCTAssertTrue(new.settings.matches(settings))
    }

    /// The dangerous one: automatic backups from a blank phone, before anything was imported.
    func testABlankPhoneBackingUpFirstLosesNothing() async throws {
        let old = try Phone(), cloud = Cloud()
        old.change(at: 1) { $0.slowZones = [self.zone("Marina")]; $0.units = .imperial; $0.maxHeartRate = 175 }
        try old.ride(1); try old.ride(2)
        try await old.save(to: cloud)
        let new = try Phone()
        try await new.save(to: cloud)
        try new.ride(10)
        new.change(at: 11 * 86400) { $0.slowZones = [self.zone("Beach")] }
        try await new.save(to: cloud)
        try await new.load(from: cloud)
        XCTAssertEqual(new.store.summaries().count, 3)
        XCTAssertEqual(Set(new.settings.slowZones.map(\.name)), ["Marina", "Beach"])
        XCTAssertEqual(new.settings.units, .imperial)
        XCTAssertEqual(new.settings.maxHeartRate, 175)
        let hours = new.store.summaries().reduce(0) { $0 + $1.activeDuration / 3600 }
        XCTAssertEqual(new.settings.service.totalHours, hours, accuracy: 1e-6)
        // And a third phone, from both files.
        try await new.save(to: cloud)
        let third = try Phone()
        try await third.load(from: cloud)
        XCTAssertEqual(third.store.summaries().count, 3)
        XCTAssertEqual(third.settings.service.totalHours, hours, accuracy: 1e-6)
        XCTAssertEqual(third.settings.slowZones.count, 2)
    }

    /// After a reinstall the watch may hand back the old hours before the backup is imported.
    func testHoursTheWatchGaveBackArentCountedTwice() async throws {
        let old = try Phone(), cloud = Cloud()
        try old.ride(1); try old.ride(2)
        try await old.save(to: cloud)
        let new = try Phone()
        new.settings = new.settings.merged(with: old.settings)
        try new.ride(5)
        try await new.load(from: cloud)
        let hours = new.store.summaries().reduce(0) { $0 + $1.activeDuration / 3600 }
        XCTAssertEqual(new.settings.service.totalHours, hours, accuracy: 1e-6)
    }

    func testOnlyWhatChangedIsCopied() async throws {
        let phone = try Phone(), cloud = Cloud()
        let first = try phone.ride(1); try phone.ride(2)
        try await phone.save(to: cloud)
        await cloud.forgetWrites()
        try await phone.save(to: cloud)
        var written = await cloud.written
        XCTAssertEqual(written, ["phone-\(phone.install).json"])
        await cloud.forgetWrites()
        var summary = first.summary
        summary.title = "Renamed"
        try phone.store.save(summary)
        try await phone.save(to: cloud)
        written = await cloud.written
        XCTAssertEqual(written, ["\(first.id.uuidString).summary", "phone-\(phone.install).json"])
        let new = try Phone()
        try await new.load(from: cloud)
        XCTAssertEqual(try new.store.load(first.id).summary.title, "Renamed")
    }

    func testRidesHereStayAsTheyAreAndDeletedOnesStayDeleted() async throws {
        let phone = try Phone(), cloud = Cloud()
        let kept = try phone.ride(1), deleted = try phone.ride(2)
        try await phone.save(to: cloud)
        let hours = phone.settings.service.totalHours
        var edited = kept
        edited.summary.notes = "Written since"
        try phone.store.save(edited)
        try phone.store.delete(deleted.id)
        phone.deleted = [deleted.id.uuidString]
        let found = try await phone.load(from: cloud)
        XCTAssertEqual(found.added, 0)
        XCTAssertEqual(try phone.store.load(kept.id).summary.notes, "Written since")
        XCTAssertEqual(phone.settings.service.totalHours, hours, accuracy: 1e-9)
        // It leaves the backup too, and a new phone doesn't get it, even from the watch.
        try await phone.save(to: cloud)
        let names = await cloud.names()
        XCTAssertFalse(names.contains { $0.hasPrefix(deleted.id.uuidString) })
        let new = try Phone()
        try await new.load(from: cloud)
        XCTAssertEqual(new.store.summaries().map(\.id), [kept.id])
        XCTAssertEqual(new.deleted, [deleted.id.uuidString])
    }

    /// A phone whose ride files can't be read must not empty its backup.
    func testAnEmptyLogbookRemovesNothing() async throws {
        let phone = try Phone(), cloud = Cloud()
        let ride = try phone.ride(1)
        try await phone.save(to: cloud)
        try phone.store.delete(ride.id)
        try await phone.save(to: cloud)
        let names = await cloud.names()
        XCTAssertTrue(names.contains("\(ride.id.uuidString).ride"))
    }

    func testSharingNeverComesBackOn() async throws {
        let old = try Phone(), cloud = Cloud()
        old.change(at: 1) { $0.groupID = "mates"; $0.shareStarted = t0 }
        XCTAssertTrue(old.settings.isSharing(at: t0.addingTimeInterval(60)))
        try await old.save(to: cloud)
        let new = try Phone()
        try await new.load(from: cloud)
        XCTAssertEqual(new.settings.groupID, "mates")
        XCTAssertFalse(new.settings.isSharing(at: t0.addingTimeInterval(60)))
        // Nor goes off on the phone that's sharing now.
        try await old.load(from: cloud)
        XCTAssertTrue(old.settings.isSharing(at: t0.addingTimeInterval(60)))
    }

    func testDamagedMissingAndNewerFiles() async throws {
        let phone = try Phone(), cloud = Cloud()
        let rides = try (1...4).map { try phone.ride($0) }
        try await phone.save(to: cloud)
        await cloud.write(Data([0xFF, 0xFE, 0x7B]), to: "\(rides[0].id.uuidString).ride")
        await cloud.write(Data("{".utf8), to: "phone-other.json")
        await cloud.lose(["\(rides[1].id.uuidString).ride", "\(rides[2].id.uuidString).summary"])
        let new = try Phone()
        var found = try await new.load(from: cloud)
        XCTAssertEqual([found.added, found.unreadable, found.missing], [1, 1, 2])
        // The rest come next time.
        await cloud.lose([])
        found = try await new.load(from: cloud)
        XCTAssertEqual([found.added, found.unreadable, found.missing], [2, 1, 0])

        var newer = try JSONSerialization.jsonObject(with: RideStore.encoder().encode(phone.info)) as! [String: Any]
        newer["format"] = BackupInfo.currentFormat + 1
        await cloud.write(try JSONSerialization.data(withJSONObject: newer), to: "phone-newer.json")
        do {
            _ = try await Phone().load(from: cloud)
            XCTFail("imported a newer backup")
        } catch { XCTAssertEqual(error as? Backup.Problem, .newer) }
        do {
            _ = try await Phone().load(from: Cloud())
            XCTFail("imported nothing")
        } catch { XCTAssertEqual(error as? Backup.Problem, .empty) }
    }

    func testAPlainFolderWorksTheSame() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let phone = try Phone()
        let ride = try phone.ride(1)
        try await phone.save(to: PlainFolder(url))
        let new = try Phone()
        try await new.load(from: PlainFolder(url))
        XCTAssertEqual(new.store.summaries().map(\.id), [ride.id])
    }

    /// The same fault without a backup: a reinstalled phone's first ride made every default setting look newly chosen.
    func testAFirstRideDoesntUndoTheWatchsSettings() throws {
        let watch = try Phone(), phone = try Phone()
        watch.change(at: 1) { $0.units = .nautical; $0.maxHeartRate = 170 }
        try phone.ride(5)
        for merged in [phone.settings.merged(with: watch.settings), watch.settings.merged(with: phone.settings)] {
            XCTAssertEqual(merged.units, .nautical)
            XCTAssertEqual(merged.maxHeartRate, 170)
            XCTAssertGreaterThan(merged.service.phoneHours, 0)
        }
    }
}
