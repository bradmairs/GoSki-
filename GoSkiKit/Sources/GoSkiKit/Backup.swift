import Foundation

/// Where a backup is kept: a folder in the rider's own iCloud, or an ordinary one in tests.
public protocol BackupFolder: Sendable {
    func names() async throws -> Set<String>
    /// Says what's about to be read, so it can all be fetched at once.
    func prepare(_ names: [String]) async
    func read(_ name: String) async throws -> Data
    func write(_ data: Data, to name: String) async throws
    func remove(_ name: String) async throws
}

/// What an iPhone knows besides the rides themselves. Each install writes a file of its own, so a new iPhone never replaces an old one's.
public struct BackupInfo: Codable, Sendable {
    /// Raise it when a file that older versions would misread is written.
    public static let currentFormat = 1

    /// A ride whose time is in the engine hours.
    public struct Counted: Codable, Hashable, Sendable {
        public var id: UUID
        /// The ski it was recorded on. Moving it later changes the skis' starting hours, not what the phone counted.
        public var ski: UUID
        public var hours: Double
        public var isFromPhone: Bool
    }

    public var format = Self.currentFormat
    public var made: Date
    public var settings: RideSettings
    public var fuelLevels: [String: Double]
    public var fuelSetAt: [String: Date]
    public var rides: [Counted]
    public var deleted: [String]

    public init(settings: RideSettings, fuel: FuelTanks, rides: [RideSummary], deleted: [String], at time: Date) {
        made = time
        self.settings = settings
        // Sharing where you are belongs to one outing, and must never come back on from a file.
        self.settings.shareStarted = nil
        self.settings.shareEnded = nil
        fuelLevels = fuel.levels
        fuelSetAt = fuel.setAt
        self.rides = rides.map { Counted(id: $0.id, ski: $0.skiID ?? Ski.firstID, hours: $0.activeDuration / 3600, isFromPhone: $0.source == .phone) }
        self.deleted = deleted
    }

    private enum CodingKeys: String, CodingKey { case format, made, settings, fuelLevels, fuelSetAt, rides, deleted }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        guard format <= Self.currentFormat else { throw Backup.Problem.newer }
        made = try c.decode(Date.self, forKey: .made)
        settings = try RideSettings.decode(c.decode(Data.self, forKey: .settings))
        fuelLevels = try c.decodeIfPresent([String: Double].self, forKey: .fuelLevels) ?? [:]
        fuelSetAt = try c.decodeIfPresent([String: Date].self, forKey: .fuelSetAt) ?? [:]
        rides = try c.decodeIfPresent([Counted].self, forKey: .rides) ?? []
        deleted = try c.decodeIfPresent([String].self, forKey: .deleted) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(made, forKey: .made)
        try c.encode(settings.encoded(), forKey: .settings)
        try c.encode(fuelLevels, forKey: .fuelLevels)
        try c.encode(fuelSetAt, forKey: .fuelSetAt)
        try c.encode(rides, forKey: .rides)
        try c.encode(deleted, forKey: .deleted)
    }

    public var fuel: FuelTanks { FuelTanks(levels: fuelLevels, setAt: fuelSetAt) }

    /// Puts what two installs know together. The newest of each setting wins, and nothing either has counted is lost or counted twice.
    public func combined(with other: BackupInfo) -> BackupInfo {
        var result = self
        result.made = max(made, other.made)
        result.settings = settings.merged(with: other.settings)
        // The newest list would win whole, so a zone added on a new phone would cost all the old ones. Better one too many back.
        for list in [settings, other.settings] {
            result.settings.slowZones += list.slowZones.filter { zone in !result.settings.slowZones.contains { $0.id == zone.id } }
            result.settings.spots += list.spots.filter { spot in !result.settings.spots.contains { $0.id == spot.id } }
            result.settings.courses += list.courses.filter { course in !result.settings.courses.contains { $0.id == course.id } }
        }
        let (mine, theirs) = (Set(rides.map(\.id)), Set(other.rides.map(\.id)))
        for index in result.settings.skis.indices {
            let id = result.settings.skis[index].id
            let (a, b) = (settings.phoneHours(of: id), other.settings.phoneHours(of: id))
            let onlyMine = rides.hours(on: id, without: theirs), onlyTheirs = other.rides.hours(on: id, without: mine)
            // The watch hands a reinstalled phone its old hours back, so these may be in both counts already: hence the lower of the two.
            result.settings.skis[index].service.phoneHours = max(a, b, min(a + onlyTheirs, b + onlyMine))
        }
        for id in Set(fuelLevels.keys).union(other.fuelLevels.keys) {
            let isUntouched = fuelSetAt[id] == nil && (fuelLevels[id] ?? 1) == 1
            if isUntouched || (other.fuelSetAt[id] ?? .distantPast) > (fuelSetAt[id] ?? .distantPast) {
                result.fuelLevels[id] = other.fuelLevels[id] ?? fuelLevels[id]
                result.fuelSetAt[id] = other.fuelSetAt[id] ?? fuelSetAt[id]
            }
        }
        result.rides += other.rides.filter { !mine.contains($0.id) }
        result.deleted = Array(Set(deleted).union(other.deleted)).sorted()
        return result
    }

    /// What this phone should have after taking in a backup. Nothing that's on it is removed.
    public func restored(from backup: BackupInfo, sharing current: RideSettings, at time: Date) -> BackupInfo {
        var result = combined(with: backup)
        let here = Set(rides.map(\.id.uuidString))
        result.deleted.removeAll { here.contains($0) }
        let merged = settings.merged(with: backup.settings)
        if current.groupID != nil {
            result.settings.groupID = current.groupID
            result.settings.shareStarted = current.shareStarted
            result.settings.shareEnded = current.shareEnded
        }
        if result.settings != merged { result.settings.stamp(since: merged, at: time) }
        return result
    }
}

private extension [BackupInfo.Counted] {
    func hours(on ski: UUID, without known: Set<UUID>) -> Double {
        filter { $0.isFromPhone && $0.ski == ski && !known.contains($0.id) }.reduce(0) { $0 + $1.hours }
    }
}

private extension RideSettings {
    func phoneHours(of ski: UUID) -> Double { skis.first { $0.id == ski }?.service.phoneHours ?? 0 }
}

public enum Backup {
    public enum Problem: LocalizedError, Equatable {
        case noICloud, empty, newer, unreachable

        public var errorDescription: String? {
            switch self {
            case .noICloud: "iCloud isn't available. In the Settings app, tap your name, then iCloud, and check that iCloud Drive is on for PWC Tracker."
            case .empty: "There's no backup in your iCloud yet. On a new iPhone it can take a few minutes to show up, so try again soon."
            case .newer: "This backup was made by a newer version of PWC Tracker. Update the app, then import it."
            case .unreachable: "iCloud can't be reached right now. Try again with a better connection."
            }
        }
    }

    /// Which files are in the backup as they are here, by name.
    public typealias Ledger = [String: String]

    public struct Found: Sendable {
        public var added = 0
        /// Rides that were damaged.
        public var unreadable = 0
        /// Rides that couldn't be fetched this time.
        public var missing = 0
        public var info: BackupInfo?

        public init() {}
    }

    private static let infoPrefix = "phone-"

    /// Copies what's new or changed. The rides go first, so the list of them never promises one that isn't there.
    public static func save(_ info: BackupInfo, from store: RideStore, install: String, to folder: BackupFolder, ledger: inout Ledger) async throws {
        let names = try await folder.names()
        for ride in info.rides {
            for file in store.files(of: ride.id) {
                let name = file.lastPathComponent
                guard let mark = mark(of: file) else { continue }
                // Here before this install kept a ledger: the backup's copy may have a name or notes this one lacks.
                if names.contains(name), ledger[name] ?? mark == mark {
                    ledger[name] = mark
                    continue
                }
                guard let data = try? Data(contentsOf: file) else { continue }
                try await folder.write(data, to: name)
                ledger[name] = mark
            }
        }
        let here = Set(info.rides.map(\.id.uuidString))
        for id in info.deleted where !here.contains(id) {
            for name in ["\(id).ride", "\(id).summary"] {
                if names.contains(name) { try await folder.remove(name) }
                ledger[name] = nil
            }
        }
        try await folder.write(RideStore.encoder().encode(info), to: "\(infoPrefix)\(install).json")
    }

    /// Adds the rides that aren't here. One that's here stays as it is, and one deleted here stays deleted.
    public static func load(from folder: BackupFolder, into store: RideStore, having rides: Set<UUID>, deleted: Set<String>,
                            progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async throws -> Found {
        let names = try await folder.names()
        let infos = names.filter { $0.hasPrefix(infoPrefix) }.sorted()
        guard names.contains(where: { $0.hasSuffix(".ride") }) || !infos.isEmpty else { throw Problem.empty }
        var found = Found()
        await folder.prepare(infos)
        for name in infos {
            let data = try await folder.read(name)
            do {
                let info = try RideStore.decoder().read(BackupInfo.self, from: data)
                found.info = found.info?.combined(with: info) ?? info
            } catch Problem.newer {
                throw Problem.newer
            } catch {
                continue
            }
        }
        let gone = deleted.union(found.info?.deleted ?? [])
        let wanted = names.filter { $0.hasSuffix(".ride") }.compactMap { UUID(uuidString: String($0.dropLast(5))) }
            .filter { !rides.contains($0) && !gone.contains($0.uuidString) }.sorted { $0.uuidString < $1.uuidString }
        await folder.prepare(wanted.flatMap { ["\($0.uuidString).ride", "\($0.uuidString).summary"] }.filter(names.contains))
        for (number, id) in wanted.enumerated() {
            await progress(number, wanted.count)
            try Task.checkCancellation()
            guard let data = try? await folder.read("\(id.uuidString).ride") else {
                found.missing += 1
                continue
            }
            guard var ride = try? RideStore.decoder().read(Ride.self, from: data), ride.id == id else {
                found.unreadable += 1
                continue
            }
            if names.contains("\(id.uuidString).summary") {
                // Without it the ride would come back under an old name, and never be looked at again.
                guard let data = try? await folder.read("\(id.uuidString).summary") else {
                    found.missing += 1
                    continue
                }
                if let listed = try? RideStore.decoder().read(RideSummary.self, from: data) { ride.summary.takeListing(from: listed) }
            }
            ride.complete()
            // Out of space, say: stop, rather than fail for every ride.
            try store.save(ride)
            found.added += 1
        }
        return found
    }

    /// Changes whenever the file does.
    private static func mark(of file: URL) -> String? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = values[.size] as? NSNumber, let time = values[.modificationDate] as? Date else { return nil }
        return "\(size)-\(time.timeIntervalSince1970)"
    }
}

/// A backup in an ordinary folder.
public struct PlainFolder: BackupFolder {
    public let url: URL

    public init(_ url: URL) { self.url = url }

    public func names() throws -> Set<String> {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return Set(try FileManager.default.contentsOfDirectory(atPath: url.path))
    }

    public func prepare(_ names: [String]) {}
    public func read(_ name: String) throws -> Data { try Data(contentsOf: url.appendingPathComponent(name)) }
    public func write(_ data: Data, to name: String) throws { try data.write(to: url.appendingPathComponent(name), options: .atomic) }
    public func remove(_ name: String) throws { try FileManager.default.removeItem(at: url.appendingPathComponent(name)) }
}
