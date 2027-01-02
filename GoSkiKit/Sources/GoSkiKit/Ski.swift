import Foundation

/// One jet ski: its details, engine hours and service history.
public struct Ski: Codable, Hashable, Identifiable, Sendable {
    /// The ski everyone starts with. The same on every device, so a phone and watch updated separately agree on it.
    public static let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    public var id: UUID
    public var craft = Craft()
    public var service = ServiceLog()
    public var added: Date
    /// When its details last changed. Recorded hours don't count, so a ride never overrides an edit.
    public var modified = Date.distantPast
    public var regoExpires: Date?
    public var insuranceExpires: Date?
    /// Removed skis are kept, hidden, so their rides still have a name and the other device hears of it.
    public var isRemoved = false

    public init(id: UUID = UUID(), name: String = Craft().name, added: Date) {
        self.id = id
        self.added = added
        craft.name = name
    }

    public var name: String { craft.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Unnamed ski" : craft.name }

    /// Everything except what both devices add to independently.
    private var details: Ski {
        var copy = self
        copy.modified = .distantPast
        copy.service.phoneHours = 0
        copy.service.watchHours = 0
        copy.service.entries = []
        return copy
    }

    func hasSameDetails(as other: Ski) -> Bool { details == other.details }

    func merged(with other: Ski) -> Ski {
        var result = RideSettings.isNewer(other, other.modified, than: self, modified) ? other : self
        result.service.phoneHours = max(service.phoneHours, other.service.phoneHours)
        result.service.watchHours = max(service.watchHours, other.service.watchHours)
        let known = Set(result.service.entries.map(\.id))
        result.service.entries += (service.entries + other.service.entries).filter { !known.contains($0.id) }
        result.service.entries.sort { ($0.date.sentTime, $0.id.uuidString) < ($1.date.sentTime, $1.id.uuidString) }
        result.isRemoved = isRemoved || other.isRemoved
        return result
    }
}

extension RideSettings {
    /// The ski being ridden next.
    public var ski: Ski {
        get { self[ski: skiID] }
        set { self[ski: newValue.id] = newValue }
    }

    /// The chosen ski's details and service log.
    public var craft: Craft {
        get { ski.craft }
        set { self[ski: skiID].craft = newValue }
    }

    public var service: ServiceLog {
        get { ski.service }
        set { self[ski: skiID].service = newValue }
    }

    public var activeSkis: [Ski] { skis.filter { !$0.isRemoved } }

    /// Never fails: an unknown ID reads as the first ski there is, and writing to one does nothing.
    public subscript(ski id: UUID) -> Ski {
        get { skis.first { $0.id == id } ?? activeSkis.first ?? skis.first ?? Ski(id: Ski.firstID, added: .distantPast) }
        set { if let index = skis.firstIndex(where: { $0.id == id }) { skis[index] = newValue } }
    }

    /// Like a ski: one that's gone, perhaps removed on the other device while it's open here, reads as blank and ignores changes.
    public subscript(zone id: UUID) -> SlowZone {
        get { slowZones.first { $0.id == id } ?? SlowZone(name: "", center: Coordinate(latitude: 0, longitude: 0), radius: 200, limit: 10 / 3.6) }
        set { if let index = slowZones.firstIndex(where: { $0.id == id }) { slowZones[index] = newValue } }
    }

    public subscript(course id: UUID) -> Course {
        get { courses.first { $0.id == id } ?? Course(name: "", line: Coordinate(latitude: 0, longitude: 0), heading: 0) }
        set { if let index = courses.firstIndex(where: { $0.id == id }) { courses[index] = newValue } }
    }

    @discardableResult
    public mutating func addSki(at time: Date) -> Ski {
        var ski = Ski(name: "Ski \(skis.count + 1)", added: time)
        ski.modified = time
        skis.append(ski)
        return ski
    }

    /// Hides a ski. Its rides stay. The last one can't be removed.
    public mutating func removeSki(_ id: UUID) {
        guard activeSkis.count > 1 else { return }
        self[ski: id].isRemoved = true
        if skiID == id, let other = activeSkis.first { skiID = other.id }
    }

    // MARK: Rides

    /// Rides from before there was a choice belong to the first ski.
    public func skiID(of ride: RideSummary) -> UUID { rideSkis[ride.id.uuidString] ?? ride.skiID ?? Ski.firstID }

    public func skiName(of ride: RideSummary) -> String {
        let id = skiID(of: ride)
        // A name typed by hand on an old ride stands.
        if rideSkis[ride.id.uuidString] == nil, ride.skiID == nil, !ride.craftName.isEmpty, ride.craftName != Craft().name { return ride.craftName }
        return skis.first { $0.id == id }?.name ?? ride.craftName
    }

    /// Adds a finished ride's time to the ski it was on.
    public mutating func countHours(of ride: RideSummary) {
        self[ski: skiID(of: ride)].service.add(ride)
    }

    /// Adds only what a ride carried on after a crash has gained since its first part, whose hours are already counted.
    public mutating func countHours(of ride: RideSummary, carryingOn part: RideSummary) {
        move(part, to: skiID(of: ride))
        var gained = ride
        gained.activeDuration = max(0, ride.activeDuration - part.activeDuration)
        countHours(of: gained)
    }

    /// Moves a saved ride, and its engine hours, to another ski.
    public mutating func move(_ ride: RideSummary, to id: UUID) {
        let old = skiID(of: ride)
        guard old != id, skis.contains(where: { $0.id == id }) else { return }
        let hours = ride.activeDuration / 3600
        // Not the devices' own counters: those only ever go up, which is what makes them safe to merge.
        self[ski: old].service.startingHours -= hours
        self[ski: id].service.startingHours += hours
        rideSkis[ride.id.uuidString] = id
    }

    // MARK: Saving and syncing

    /// One setting that can be changed without the others.
    struct Part {
        let name: String
        let isSame: (RideSettings, RideSettings) -> Bool
        /// Settles a tie the same way on both devices.
        let isBefore: (RideSettings, RideSettings) -> Bool
        let copy: (RideSettings, inout RideSettings) -> Void

        init<Value: Codable & Equatable>(_ name: String, _ path: WritableKeyPath<RideSettings, Value>) {
            self.name = name
            isSame = { $0[keyPath: path] == $1[keyPath: path] }
            isBefore = { RideSettings.text($0[keyPath: path]) < RideSettings.text($1[keyPath: path]) }
            copy = { $1[keyPath: path] = $0[keyPath: path] }
        }
    }

    /// Parts with the same name go together: sharing was turned on for one group, and the chosen course is one of the list.
    static var parts: [Part] {
        [Part("units", \.units), Part("skiID", \.skiID), Part("maxHeartRate", \.maxHeartRate), Part("speedLimit", \.speedLimit),
         Part("maxDistanceFromLaunch", \.maxDistanceFromLaunch), Part("highHeartRateAlert", \.highHeartRateAlert),
         Part("fuelAlerts", \.fuelAlerts), Part("sunsetAlert", \.sunsetAlert), Part("jumpHaptics", \.jumpHaptics),
         Part("autoWaterLock", \.autoWaterLock), Part("autoPause", \.autoPause), Part("emergencyCheck", \.emergencyCheck),
         Part("emergencyAlertsGroup", \.emergencyAlertsGroup), Part("emergencyContact", \.emergencyContact), Part("mode", \.mode),
         Part("slowZones", \.slowZones), Part("spots", \.spots), Part("checklist", \.checklist), Part("usesChecklist", \.usesChecklist), Part("turnBackAlert", \.turnBackAlert), Part("courses", \.courses), Part("courses", \.courseID), Part("riderName", \.riderName),
         Part("group", \.groupID), Part("group", \.shareStarted)]
    }

    /// Only skis or hours have changed so far, as after a first ride on a new phone. Without a note of that, every setting would seem
    /// to have been chosen just now, and undo the ones on the watch or in a backup.
    private mutating func noteUntouched() {
        if changed.isEmpty, modified > .distantPast { changed["skis"] = modified }
    }

    /// Everything in settings from before parts had their own times changed when the whole did.
    private func changeTime(of part: String) -> Date { changed[part] ?? (changed.isEmpty ? modified : .distantPast) }

    /// Notes what was edited and when. Call after every change made on this device.
    public mutating func stamp(since old: RideSettings, at time: Date) {
        let parts = Self.parts
        // As exact as it will be once sent, so both devices hold the same time.
        let time = Date(timeIntervalSince1970: (time.timeIntervalSince1970 * 1000).rounded() / 1000)
        if changed.isEmpty, old.modified > .distantPast { for part in parts { changed[part.name] = old.modified } }
        for part in parts where !part.isSame(old, self) { changed[part.name] = time }
        modified = time
        noteUntouched()
        for index in skis.indices {
            guard let before = old.skis.first(where: { $0.id == skis[index].id }), before.hasSameDetails(as: skis[index]) else {
                skis[index].modified = time
                continue
            }
        }
    }

    /// For saving and sending. Also carries the first ski the way versions before 4 expect, in case the other device isn't updated yet.
    public func encoded() throws -> Data {
        let encoder = Self.encoder()
        var current = self
        current.hasOneSki = false
        guard var object = try JSONSerialization.jsonObject(with: encoder.encode(current)) as? [String: Any] else { return Data() }
        let first = self[ski: Ski.firstID]
        object["craft"] = try JSONSerialization.jsonObject(with: encoder.encode(first.craft))
        object["service"] = try JSONSerialization.jsonObject(with: encoder.encode(first.service))
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// Reads saved settings, filling anything a previous version didn't have from the defaults.
    public static func decode(_ data: Data) throws -> RideSettings {
        func fill(_ saved: Any, from base: Any) -> Any {
            guard let saved = saved as? [String: Any], let base = base as? [String: Any] else { return saved }
            return base.merging(saved) { fill($1, from: $0) }
        }
        let encoder = RideStore.encoder()
        let defaults = try JSONSerialization.jsonObject(with: encoder.encode(RideSettings()))
        let blank = try JSONSerialization.jsonObject(with: encoder.encode(Ski(id: Ski.firstID, added: .distantPast)))
        guard var saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        if let skis = saved["skis"] as? [Any] {
            saved["skis"] = skis.map { fill($0, from: blank) }
        } else {
            var first: [String: Any] = [:]
            first["craft"] = saved["craft"]
            first["service"] = saved["service"]
            first["modified"] = saved["modified"]
            saved["skis"] = [fill(first, from: blank)]
            saved["hasOneSki"] = true
        }
        return try RideStore.decoder().read(RideSettings.self, from: JSONSerialization.data(withJSONObject: fill(saved, from: defaults)))
    }

    /// Combines this device's settings with the other's. The newest of each part wins, and no ski, service or engine hour is lost.
    public func merged(with remote: RideSettings) -> RideSettings {
        var other = remote
        if other.hasOneSki {
            // From a version that knows only the first ski: it has no say over the rest.
            other.skiID = skiID
            other.rideSkis = rideSkis
            other.hasOneSki = false
        }
        let otherIsNewer = Self.isNewer(other, other.modified, than: self, modified)
        let (newest, older) = otherIsNewer ? (other, self) : (self, other)
        var result = newest
        result.hasOneSki = false
        result.modified = max(newest.modified, older.modified)
        result.changed = [:]
        for (name, parts) in Dictionary(grouping: Self.parts, by: \.name) {
            let (new, old) = (newest.changeTime(of: name), older.changeTime(of: name))
            let isTie = abs(new.timeIntervalSince(old)) < 0.0005
            let usesOlder = isTie ? parts.first { !$0.isSame(newest, older) }?.isBefore(newest, older) ?? false : old > new
            if usesOlder { for part in parts { part.copy(older, &result) } }
            if max(new, old) > .distantPast { result.changed[name] = max(new, old) }
        }
        result.noteUntouched()
        // A best lap is a best lap, whichever list it's in.
        for index in result.courses.indices {
            for course in newest.courses + older.courses where course.id == result.courses[index].id {
                if let best = course.best, best.duration < result.courses[index].best?.duration ?? .infinity { result.courses[index].best = best }
            }
        }
        result.skis = newest.skis.map { ski in older.skis.first { $0.id == ski.id }.map(ski.merged) ?? ski }
        result.skis += older.skis.filter { ski in !newest.skis.contains { $0.id == ski.id } }
        result.skis.sort { ($0.added.sentTime, $0.id.uuidString) < ($1.added.sentTime, $1.id.uuidString) }
        // Each device removed the other's last ski.
        if result.activeSkis.isEmpty, !result.skis.isEmpty { result.skis[0].isRemoved = false }
        if !result.activeSkis.contains(where: { $0.id == result.skiID }), let first = result.activeSkis.first { result.skiID = first.id }
        result.rideSkis = older.rideSkis.merging(newest.rideSkis) { $1 }
        // An old "on" from one device must never undo an "off" from the other.
        result.shareEnded = [shareEnded, other.shareEnded].compactMap { $0 }.max()
        return result
    }

    /// A tie is broken the same way on both devices, or they'd send each other their own version forever.
    static func isNewer<T: Encodable & Equatable>(_ a: T, _ aTime: Date, than b: T, _ bTime: Date) -> Bool {
        if abs(aTime.timeIntervalSince(bTime)) >= 0.0005 { return aTime > bTime }
        guard a != b else { return false }
        return text(a) > text(b)
    }

    /// Whether the other device has nothing to learn from these. Not `==`: a time that's been sent comes back a hair different,
    /// and the devices would go on correcting each other forever.
    public func matches(_ other: RideSettings) -> Bool { Self.text(self) == Self.text(other) }

    /// Times in whole milliseconds, which survive being sent back and forth.
    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.sentTime)
        }
        return encoder
    }

    private static func text<T: Encodable>(_ value: T) -> String {
        let encoder = encoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode([value])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

private extension Date {
    /// Whole milliseconds, as the other device gets it. Sorting by anything finer, the two could order a list differently and never agree.
    var sentTime: Double { (timeIntervalSince1970 * 1000).rounded() }
}
