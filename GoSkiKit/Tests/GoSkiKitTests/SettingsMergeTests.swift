import XCTest
@testable import GoSkiKit

private let t0 = Date(timeIntervalSince1970: 1_780_000_000)

/// The phone and watch are often changed while out of each other's range.
final class SettingsMergeTests: XCTestCase {
    private let dock = Coordinate(latitude: -34.98, longitude: 138.51)

    private func changed(_ settings: RideSettings, at seconds: Double, _ change: (inout RideSettings) -> Void) -> RideSettings {
        var new = settings
        change(&new)
        new.stamp(since: settings, at: t0.addingTimeInterval(seconds))
        return new
    }

    private func zone(_ name: String) -> SlowZone { SlowZone(name: name, center: dock, radius: 200, limit: 3) }

    func testChangesToDifferentThingsAllStay() {
        let base = changed(RideSettings(), at: 0) { $0.riderName = "Me" }
        let phone = changed(base, at: 10) {
            $0.slowZones = [self.zone("Marina")]
            $0.emergencyContact.phone = "123456"
        }
        // The ride ends later, so the watch's settings are the newest.
        var watch = changed(base, at: 20) { $0.mode = .tow }
        watch = changed(watch, at: 30) { $0.skis[0].service.watchHours += 1 }
        let (a, b) = (phone.merged(with: watch), watch.merged(with: phone))
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.slowZones.map(\.name), ["Marina"])
        XCTAssertEqual(a.emergencyContact.phone, "123456")
        XCTAssertEqual(a.mode, .tow)
        XCTAssertEqual(a.service.totalHours, 1)
        XCTAssertEqual(a.riderName, "Me")
    }

    func testNewestOfTheSameThingWinsEvenWhenItWasCleared() {
        let base = changed(RideSettings(), at: 0) { $0.slowZones = [self.zone("Marina")]; $0.speedLimit = 20 }
        let phone = changed(base, at: 10) { $0.slowZones = [] ; $0.speedLimit = nil }
        let watch = changed(base, at: 20) { $0.units = .nautical }
        for merged in [phone.merged(with: watch), watch.merged(with: phone)] {
            XCTAssertEqual(merged.slowZones, [], "a deleted zone mustn't come back")
            XCTAssertNil(merged.speedLimit)
            XCTAssertEqual(merged.units, .nautical)
        }
    }

    func testSharingStaysWithTheGroupItWasTurnedOnFor() {
        let base = changed(RideSettings(), at: 0) { $0.groupID = "a/one" }
        let watch = changed(base, at: 10) { $0.shareStarted = t0.addingTimeInterval(10) }
        let phone = changed(base, at: 20) { $0.groupID = "a/two" }
        for merged in [phone.merged(with: watch), watch.merged(with: phone)] {
            XCTAssertEqual(merged.groupID, "a/two")
            XCTAssertFalse(merged.isSharing(at: t0.addingTimeInterval(30)), "nobody agreed to share with this group")
        }
    }

    func testBestLapSurvivesRenamingTheCourse() {
        var course = Course(name: "Course 1", line: dock, heading: 0)
        let base = changed(RideSettings(), at: 0) { $0.keep(course) }
        course.best = Course.Best(duration: 40, date: t0, splits: [0, 40], distance: 600)
        let watch = changed(base, at: 10) { $0.keep(course) }
        let phone = changed(base, at: 20) { $0.courses[0].name = "Bay" }
        for merged in [phone.merged(with: watch), watch.merged(with: phone)] {
            XCTAssertEqual(merged.course?.name, "Bay")
            XCTAssertEqual(merged.course?.best?.duration, 40)
        }
    }

    func testSettingsFromBuild7() throws {
        // No times for the parts: all of it counts as changed when the whole last was.
        let old = Data(#"{"units":"imperial","maxHeartRate":180,"modified":\#((t0.timeIntervalSince1970 + 50) * 1000)}"#.utf8)
        let phone = try RideSettings.decode(old)
        let watch = changed(RideSettings(), at: 10) { $0.maxHeartRate = 170; $0.autoPause = false }
        for merged in [phone.merged(with: watch), watch.merged(with: phone)] {
            XCTAssertEqual(merged.maxHeartRate, 180)
            XCTAssertEqual(merged.units, .imperial)
            XCTAssertTrue(merged.autoPause)
        }
        // The first change after updating doesn't make the rest look old.
        let next = changed(phone, at: 60) { $0.mode = .tow }
        XCTAssertEqual(next.merged(with: watch).maxHeartRate, 180)
        XCTAssertEqual(watch.merged(with: next), next.merged(with: watch))
    }

    /// A setting left out of `parts` would stop reaching the other device.
    func testEverySettingIsCovered() {
        let elsewhere = ["skis", "rideSkis", "hasOneSki", "shareEnded", "modified", "changed"]
        let all = Mirror(reflecting: RideSettings()).children.compactMap(\.label)
        XCTAssertEqual(RideSettings.parts.count, all.count - elsewhere.count, "add new settings to RideSettings.parts")
    }

    /// Random changes on both devices with messages delayed, lost or overtaken, through the real encoding.
    func testAlwaysSettlesOnTheSameThing() throws {
        var random = SeededRandom(seed: 11)
        for _ in 0..<150 {
            var devices = [RideSettings(), RideSettings()]
            var inbox: [Data?] = [nil, nil]
            func receive(_ i: Int) throws {
                guard let data = inbox[i] else { return }
                inbox[i] = nil
                let remote = try RideSettings.decode(data)
                let merged = devices[i].merged(with: remote)
                devices[i] = merged
                if !merged.matches(remote) { inbox[1 - i] = try merged.encoded() }
            }
            for step in 1...25 {
                let i = Int.random(in: 0...1, using: &random)
                devices[i] = changed(devices[i], at: Double(step) + Double.random(in: 0..<0.9, using: &random) / 3) { s in
                    switch Int.random(in: 0..<9, using: &random) {
                    case 0: s.slowZones.append(self.zone("Z\(step)"))
                    case 1: if !s.slowZones.isEmpty { s.slowZones.removeFirst() }
                    case 2: s.maxHeartRate = Double(150 + step)
                    case 3: s.skis[0].service.phoneHours += i == 0 ? 0.5 : 0
                    case 4: s.addSki(at: t0.addingTimeInterval(Double(step)))
                    case 5: s.shareStarted = t0.addingTimeInterval(Double(step)); s.groupID = "a/\(step % 3)"
                    case 6: s.shareEnded = t0.addingTimeInterval(Double(step))
                    case 7: s.keep(Course(name: "C\(step)", line: self.dock, heading: 10))
                    default: s.skiID = s.activeSkis.randomElement(using: &random)!.id
                    }
                }
                if Bool.random(using: &random) { inbox[1 - i] = try devices[i].encoded() }
                if Bool.random(using: &random) { try receive(Int.random(in: 0...1, using: &random)) }
            }
            // Back in range: each sends what it has.
            inbox = [try devices[1].encoded(), try devices[0].encoded()]
            var messages = 0
            while inbox.contains(where: { $0 != nil }), messages < 12 {
                try receive(messages % 2)
                messages += 1
            }
            XCTAssertLessThan(messages, 12, "the devices must not answer each other forever")
            XCTAssertTrue(devices[0].matches(devices[1]))
        }
    }

    /// Open on one device while it's removed on the other.
    func testAZoneOrCourseThatsGoneIsHarmless() {
        var s = RideSettings()
        let gone = UUID()
        XCTAssertEqual(s[zone: gone].name, "")
        s[zone: gone].name = "Ghost"
        s[course: gone].name = "Ghost"
        XCTAssertTrue(s.slowZones.isEmpty && s.courses.isEmpty)
    }
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
