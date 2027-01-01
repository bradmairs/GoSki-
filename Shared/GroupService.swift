import CloudKit
import GoSkiKit
import Observation

/// Ride groups in iCloud. Each group is a zone in its creator's private database, shared by invitation only.
/// A rider's position is one record there: overwritten while they share, deleted when they stop.
@MainActor
@Observable
final class GroupService {
    struct Group: Identifiable, Hashable {
        let zone: CKRecordZone.ID
        var name: String
        let isOwned: Bool

        var id: String { GroupService.key(zone) }
    }

    private(set) var groups: [Group] = []
    private(set) var riders: [Rider] = []
    /// Why the group can't be reached, or nil when all is well.
    private(set) var problem: String?
    private(set) var isLoading = false
    /// When this device's position last reached the group.
    private(set) var lastSent: Date?

    // Made on first use: nobody who ignores groups needs an iCloud account.
    @ObservationIgnored private lazy var container = CKContainer(identifier: Self.containerID)
    @ObservationIgnored private var userName: String?
    @ObservationIgnored private var pacer = SharePacer()
    /// Writes run strictly one after another, so a late position can't land after the delete that ends sharing.
    @ObservationIgnored private var writes: Task<Void, Never>?
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")

    static let containerID = "iCloud.com.bradmairs.pwctracker"
    private static let zonePrefix = "group-"
    /// The group still holding our position, kept on disk in case the app dies before deleting it.
    private static let leftoverKey = "sharedPositionGroup"

    nonisolated static func key(_ zone: CKRecordZone.ID) -> String { "\(zone.ownerName)/\(zone.zoneName)" }

    private static func zone(from key: String) -> CKRecordZone.ID? {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        return parts.count == 2 ? CKRecordZone.ID(zoneName: parts[1], ownerName: parts[0]) : nil
    }

    private func database(for zone: CKRecordZone.ID) -> CKDatabase {
        zone.ownerName == CKCurrentUserDefaultName ? container.privateCloudDatabase : container.sharedCloudDatabase
    }

    // MARK: Groups

    func loadGroups() async {
        guard !isDemo else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await checkAccount()
            var found: [Group] = []
            for (database, isOwned) in [(container.privateCloudDatabase, true), (container.sharedCloudDatabase, false)] {
                for zone in try await database.allRecordZones() where zone.zoneID.zoneName.hasPrefix(Self.zonePrefix) {
                    let share = try? await share(in: zone.zoneID)
                    let name = share?[CKShare.SystemFieldKey.title] as? String
                    found.append(Group(zone: zone.zoneID, name: name ?? "Ride group", isOwned: isOwned))
                }
            }
            groups = found
            problem = nil
        } catch {
            problem = Self.explain(error)
        }
    }

    func share(in zone: CKRecordZone.ID) async throws -> CKShare {
        let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone)
        guard let share = try await database(for: zone).record(for: id) as? CKShare else { throw CKError(.unknownItem) }
        return share
    }

    func sharingContainer() -> CKContainer { container }

    /// Only invited people can join: the share has no public access.
    func create(named name: String) async -> Group? {
        do {
            try await checkAccount()
            let zone = CKRecordZone(zoneName: Self.zonePrefix + UUID().uuidString)
            _ = try await container.privateCloudDatabase.save(zone)
            let share = CKShare(recordZoneID: zone.zoneID)
            share[CKShare.SystemFieldKey.title] = name
            share.publicPermission = .none
            _ = try await container.privateCloudDatabase.save(share)
            let group = Group(zone: zone.zoneID, name: name, isOwned: true)
            groups.append(group)
            problem = nil
            return group
        } catch {
            problem = Self.explain(error)
            return nil
        }
    }

    /// Deletes a group you made, or leaves one you were invited to.
    func remove(_ group: Group) async {
        do {
            await stopSharing()
            if group.isOwned {
                _ = try await container.privateCloudDatabase.deleteRecordZone(withID: group.zone)
            } else {
                _ = try await container.sharedCloudDatabase.deleteRecord(withID: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: group.zone))
            }
            groups.removeAll { $0.id == group.id }
            riders = []
        } catch {
            problem = Self.explain(error)
        }
    }

    /// Joins the group behind an invitation and returns its ID.
    func accept(_ invitation: CKShare.Metadata) async -> String? {
        do {
            let share = try await container.accept(invitation)
            await loadGroups()
            return Self.key(share.recordID.zoneID)
        } catch {
            problem = Self.explain(error)
            return nil
        }
    }

    // MARK: Watching

    func refreshRiders(in groupID: String?) async {
        guard !isDemo else { return }
        guard let groupID, let zone = Self.zone(from: groupID) else {
            riders = []
            return
        }
        do {
            try await checkAccount()
            let me = try await recordName()
            var found: [Rider] = []
            var token: CKServerChangeToken?
            var hasMore = true
            while hasMore {
                let page = try await database(for: zone).recordZoneChanges(inZoneWith: zone, since: token)
                for result in page.modificationResultsByID.values {
                    guard let record = try? result.get().record, record.recordID.recordName != me, let rider = Self.rider(from: record) else { continue }
                    found.append(rider)
                }
                token = page.changeToken
                hasMore = page.moreComing
            }
            riders = found.filter { $0.freshness(at: .now) != .gone }.sorted { ($0.isOverboard ? 0 : 1, $0.name) < ($1.isOverboard ? 0 : 1, $1.name) }
            problem = nil
        } catch {
            problem = Self.explain(error)
        }
    }

    private static func rider(from record: CKRecord) -> Rider? {
        let values = record.encryptedValues
        guard record.recordType == "Rider", let latitude = values["latitude"] as? Double, let longitude = values["longitude"] as? Double,
              let updated = values["updated"] as? Date else { return nil }
        return Rider(id: record.recordID.recordName, name: values["name"] as? String ?? "Rider",
                     coordinate: Coordinate(latitude: latitude, longitude: longitude), speed: values["speed"] as? Double ?? 0,
                     updated: updated, isOverboard: (values["overboard"] as? Int ?? 0) == 1)
    }

    // MARK: Sharing

    /// Called every second of a ride; sends when it's due.
    func send(_ live: LiveSnapshot, name: String, to groupID: String) {
        guard !isDemo, !isSending, let zone = Self.zone(from: groupID), let place = live.overboard?.coordinate ?? live.position,
              pacer.shouldSend(at: .now, place: place, isOverboard: live.overboard != nil) else { return }
        isSending = true
        UserDefaults.standard.set(groupID, forKey: Self.leftoverKey)
        let (speed, isOverboard) = (live.speed, live.overboard != nil)
        enqueue { [self] in
            defer { isSending = false }
            do {
                let record = CKRecord(recordType: "Rider", recordID: CKRecord.ID(recordName: try await recordName(), zoneID: zone))
                // Encrypted fields: readable by the group's members, not by whoever runs the app's container.
                record.encryptedValues["name"] = name
                record.encryptedValues["latitude"] = place.latitude
                record.encryptedValues["longitude"] = place.longitude
                record.encryptedValues["speed"] = speed
                record.encryptedValues["updated"] = Date.now
                record.encryptedValues["overboard"] = isOverboard ? 1 : 0
                let (saved, _) = try await database(for: zone).modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
                for result in saved.values { _ = try result.get() }
                lastSent = .now
                problem = nil
            } catch {
                problem = Self.explain(error)
                pacer.retry(after: (error as? CKError)?.retryAfterSeconds ?? 20, from: .now)
            }
        }
    }

    /// Removes this rider's position from the group. If there's no signal the leftover is removed next time the app runs,
    /// and other riders' apps stop showing it after 15 minutes regardless.
    func stopSharing() async {
        pacer = SharePacer()
        lastSent = nil
        guard !isDemo, let key = UserDefaults.standard.string(forKey: Self.leftoverKey), let zone = Self.zone(from: key) else { return }
        enqueue { [self] in
            do {
                let id = CKRecord.ID(recordName: try await recordName(), zoneID: zone)
                let (_, deleted) = try await database(for: zone).modifyRecords(saving: [], deleting: [id])
                for result in deleted.values { try result.get() }
                UserDefaults.standard.removeObject(forKey: Self.leftoverKey)
            } catch let error as CKError where [.zoneNotFound, .userDeletedZone, .unknownItem].contains(error.code) {
                UserDefaults.standard.removeObject(forKey: Self.leftoverKey)
            } catch {
                problem = "Your last position couldn't be removed yet. It will be once you're back online."
            }
        }
        await writes?.value
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = writes
        writes = Task {
            await previous?.value
            await work()
        }
    }

    // MARK: Helpers

    private func recordName() async throws -> String {
        if let userName { return userName }
        let name = "rider-" + (try await container.userRecordID().recordName)
        userName = name
        return name
    }

    private struct NoAccount: Error {}

    private func checkAccount() async throws {
        guard try await container.accountStatus() == .available else { throw NoAccount() }
    }

    private static func explain(_ error: Error) -> String {
        if error is NoAccount { return "Sign in to iCloud in Settings to use ride groups." }
        switch (error as? CKError)?.code {
        case .networkUnavailable, .networkFailure: return "No connection. Trying again shortly."
        case .zoneNotFound, .userDeletedZone: return "This group no longer exists."
        case .notAuthenticated: return "Sign in to iCloud in Settings to use ride groups."
        case .permissionFailure: return "You're no longer in this group."
        case .quotaExceeded: return "The group owner's iCloud storage is full."
        case .requestRateLimited, .serviceUnavailable, .zoneBusy: return "iCloud is busy. Trying again shortly."
        default: return "iCloud problem: \(error.localizedDescription)"
        }
    }

    /// Made-up mates for screenshots.
    func showDemo(around place: Coordinate) {
        let zone = CKRecordZone.ID(zoneName: "group-demo", ownerName: CKCurrentUserDefaultName)
        groups = [Group(zone: zone, name: "Sunday crew", isOwned: true)]
        lastSent = .now
        riders = [
            Rider(id: "1", name: "Alex", coordinate: place.moved(metres: 420, bearing: 40), speed: 16, updated: .now, isOverboard: false),
            Rider(id: "2", name: "Jordan", coordinate: place.moved(metres: 900, bearing: 130), speed: 0.3, updated: .now.addingTimeInterval(-20), isOverboard: false),
            Rider(id: "3", name: "Sam", coordinate: place.moved(metres: 1500, bearing: 250), speed: 22, updated: .now.addingTimeInterval(-240), isOverboard: false),
        ]
    }
}
