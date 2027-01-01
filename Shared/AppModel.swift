import CloudKit
import Foundation
import GoSkiKit
import Observation
#if os(iOS)
import UIKit
#endif

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var rides: [RideSummary] = []
    private(set) var watchLive: LiveSnapshot?
    var errorMessage: String?
    /// A finished ride waiting for the rider to save or discard it.
    var pendingRide: Ride?
    /// When an unanswered ride saves itself, on the watch: wet fingers shouldn't have to find another button.
    private(set) var autoSaveAt: Date?

    var settings: RideSettings {
        didSet { if settings != oldValue { settingsChanged(from: oldValue) } }
    }

    private var fuel: FuelTanks {
        didSet {
            guard !Self.isDemo else { return }
            UserDefaults.standard.set(fuel.levels, forKey: "fuelBySki")
            UserDefaults.standard.set(fuel.setAt, forKey: "fuelSetAt")
        }
    }

    /// A ride cut short by a crash, which the rider may want to carry on.
    private var interruptedID: UUID? {
        didSet { if !Self.isDemo { UserDefaults.standard.set(interruptedID?.uuidString, forKey: "interruptedRide") } }
    }

    /// Only for a while: later, it's another outing.
    var interruptedRide: RideSummary? {
        rides.first { $0.id == interruptedID && Date.now.timeIntervalSince($0.end) < 2 * 3600 }
    }

    /// Fuel in the chosen ski before the next ride.
    var fuelFraction: Double {
        get { fuel.level(of: settings.ski.id) }
        set { fuel.set(newValue, for: settings.ski.id, at: .now) }
    }

    let recorder: RideRecorder
    let group = GroupService()
    @ObservationIgnored let health: HealthService
    @ObservationIgnored let store: RideStore
    let sync = SyncService()
    @ObservationIgnored private var isStampingSettings = false
    @ObservationIgnored private var watchLiveReceived = Date.distantPast
    @ObservationIgnored private var checkpointWrite: Task<Void, Never>?

    /// With `-demo`, `-screen <name>` opens straight to that screen.
    static let demoScreen = ProcessInfo.processInfo.arguments.contains("-demo") ? UserDefaults.standard.string(forKey: "screen") : nil

    private init() {
        let defaults = UserDefaults.standard
        settings = defaults.data(forKey: "settings").flatMap { try? RideSettings.decode($0) } ?? RideSettings()
        // Before there was a choice of ski there was one fuel level.
        fuel = FuelTanks(levels: defaults.dictionary(forKey: "fuelBySki") as? [String: Double]
                            ?? [Ski.firstID.uuidString: defaults.object(forKey: "fuelFraction") as? Double ?? 1],
                         setAt: defaults.dictionary(forKey: "fuelSetAt") as? [String: Date] ?? [:])
        interruptedID = defaults.string(forKey: "interruptedRide").flatMap(UUID.init)
        let health = HealthService()
        self.health = health
        recorder = RideRecorder(health: health)

        let isDemo = Self.isDemo
        let base = isDemo ? FileManager.default.temporaryDirectory.appending(path: "demo-\(UUID())") : URL.documentsDirectory
        do {
            store = try RideStore(directory: base.appending(path: "Rides"))
        } catch {
            fatalError("Can't create the ride folder: \(error)")
        }
        let launch = Coordinate(latitude: 25.7617, longitude: -80.1400)
        if isDemo {
            settings = RideSettings()
            fuelFraction = 0.9
            settings.slowZones = [SlowZone(name: "Marina", center: launch, radius: 250, limit: 10 / 3.6),
                                  SlowZone(name: "Swim beach", center: launch.moved(metres: 900, bearing: 35), radius: 180, limit: 5 / 3.6)]
            settings.craft.name = "Blue ski"
            settings.service.startingHours = 46.2
            let second = settings.addSki(at: .now)
            settings[ski: second.id].craft.name = "Race ski"
            settings[ski: second.id].service.startingHours = 12
            let lapStart = Date.now.addingTimeInterval(-3 * 86400)
            try? store.save(DemoRide.laps(start: lapStart, settings: settings).ride(endingAt: lapStart.addingTimeInterval(400)))
            for i in 0..<5 {
                let start = Date.now.addingTimeInterval(-Double(i * 4 + 1) * 86400)
                var ride = DemoRide.make(start: start, settings: settings, minutes: 18 + i * 6, seed: UInt64(i + 1))
                if i % 2 == 1 { ride.summary.skiID = second.id }
                try? store.save(ride)
            }
        }
        let recovered = store.recoverCheckpoint()
        rides = store.summaries()
        if let recovered {
            recordResults(of: recovered)
            interruptedID = recovered.id
            errorMessage = "PWC Tracker closed mid-ride. Your ride up to then is saved. Still riding? Tap Carry on last ride."
        }
        // Left over if the app closed in the middle of saving a ride that was carried on.
        rides.flatMap { $0.replaces ?? [] }.forEach(retire)

        recorder.onCheckpoint = { [weak self] ride in self?.checkpoint(ride) }
        if isDemo {
            switch Self.demoScreen {
            case "live", "stats", "nav", "controls": recorder.showDemo(settings: settings)
            case "slowzone":
                recorder.showDemo(settings: settings)
                if let place = recorder.snapshot.position {
                    settings.slowZones.append(SlowZone(name: "Swim beach", center: place, radius: 200, limit: 10 / 3.6))
                }
                recorder.showDemo(settings: settings)
            case "group", "groupride":
                settings.groupID = "__defaultOwner__/group-demo"
                settings.riderName = "Me"
                settings.shareStarted = .now
                if Self.demoScreen == "groupride" { recorder.showDemo(settings: settings) }
                group.showDemo(around: recorder.snapshot.position ?? launch)
            #if os(watchOS)
            case "countdown": recorder.showCountdownDemo()
            case "finishride":
                recorder.showDemo(settings: settings)
                recorder.showsFinish = true
            #endif
            case "laps", "tow":
                settings.mode = Self.demoScreen == "laps" ? .laps : .tow
                recorder.showDemo(settings: settings)
            case "finish": pendingRide = rides.first.flatMap { try? store.load($0.id) }
            default: break
            }
        } else {
            connectSync()
            Task(priority: .utility) { await recountTurns() }
            // A position left behind by a ride that ended offline or in a crash.
            if !settings.isSharing(at: .now) || !recorder.isActive { Task { await group.stopSharing() } }
        }
    }

    // MARK: Riding

    func startRide() async {
        // Started from the phone, say, with the last ride still waiting for an answer: keep that one.
        if pendingRide != nil { savePendingRide() }
        guard pendingRide == nil else { return }
        await recorder.start(settings: settings, fuelFraction: fuelFraction)
        if recorder.isActive { interruptedID = nil }
    }

    /// Goes on with the ride a crash cut short. Its first part stays in the logbook until the whole ride is saved.
    func carryOnRide() async {
        guard pendingRide == nil, let part = interruptedRide else { return }
        guard let ride = await loadRide(part.id) else {
            errorMessage = "That ride couldn't be opened. It's still in your logbook. Start a new ride instead."
            return
        }
        await recorder.start(settings: settings, fuelFraction: fuel.level(of: settings.skiID(of: part)), carryingOn: ride)
    }

    func endRide() {
        pendingRide = recorder.finish()
        setSharing(false)
        // Until the rider chooses, a crash or a dead battery must not lose the ride.
        if let pendingRide { checkpoint(pendingRide) }
        #if os(watchOS)
        if pendingRide != nil { startAutoSave() }
        #else
        Task {
            guard let ride = pendingRide, ride.summary.activeEnergy == nil,
                  let energy = await health.estimatedEnergy(movingDuration: ride.summary.movingDuration),
                  pendingRide?.id == ride.id else { return }
            pendingRide?.summary.activeEnergy = energy
        }
        #endif
    }

    #if os(watchOS)
    /// The workout is kept running until the ride is saved, so this happens even with the wrist down.
    private func startAutoSave() {
        autoSaveAt = .now.addingTimeInterval(15)
        Task {
            while let time = autoSaveAt {
                if time <= .now { savePendingRide() }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }

    /// Gives the rider time to answer a question on screen.
    func delayAutoSave(by seconds: TimeInterval) {
        // nil after a failed save: the countdown has stopped, so don't show one.
        if autoSaveAt != nil { autoSaveAt = .now.addingTimeInterval(seconds) }
    }
    #endif

    func savePendingRide() {
        autoSaveAt = nil
        guard let ride = pendingRide else { return }
        do {
            try store.save(ride)
        } catch {
            errorMessage = "Couldn't save the ride: \(error.localizedDescription)"
            return
        }
        pendingRide = nil
        interruptedID = nil
        discardCheckpoint()
        list(ride.summary)
        recordResults(of: ride)
        syncRides()
        Task {
            do {
                try await health.endSession(saving: ride)
            } catch {
                errorMessage = "The ride is saved in PWC Tracker, but not in Health: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Group

    func setSharing(_ isOn: Bool) {
        if isOn {
            settings.shareStarted = .now
        } else {
            if settings.isSharing(at: .now) { settings.shareEnded = .now }
            Task { await group.stopSharing() }
        }
    }

    func joinGroup(_ invitation: CKShare.Metadata) async {
        if let id = await group.accept(invitation) {
            settings.groupID = id
        } else {
            errorMessage = group.problem
        }
    }

    func removeGroup(_ removed: GroupService.Group) async {
        setSharing(false)
        await group.remove(removed)
        if !group.groups.contains(where: { $0.id == settings.groupID }) { settings.groupID = nil }
    }

    private func shareIfWanted(_ live: LiveSnapshot) {
        if let id = settings.groupID, settings.isSharing(at: .now) { group.send(live, name: settings.riderName, to: id) }
    }

    /// Adds to engine hours, takes off fuel and keeps any new best lap. What the first part of a ride
    /// that was carried on already added isn't added again.
    private func recordResults(of ride: Ride) {
        let replaced = ride.summary.replaces ?? []
        let part = rides.filter { replaced.contains($0.id) }.max { $0.activeDuration < $1.activeDuration }
        var updated = settings
        if let part { updated.countHours(of: ride.summary, carryingOn: part) } else { updated.countHours(of: ride.summary) }
        if let course = ride.summary.course { updated.keep(course) }
        // If this puts the first part on another ski, its fuel follows it there.
        settings = updated
        fuel.use(ride.summary.fuelUsed - (part?.fuelUsed ?? 0), from: settings[ski: settings.skiID(of: ride.summary)])
        replaced.forEach(retire)
    }

    /// Removes the first part of a ride that was carried on, now that the whole ride is saved.
    private func retire(_ id: UUID) {
        rememberDeleted(id)
        guard rides.contains(where: { $0.id == id }) else { return }
        try? store.delete(id)
        rides.removeAll { $0.id == id }
    }

    /// Rides moved to another ski, here or on the other device, take their fuel along.
    /// Each device keeps its own fuel levels, for the rides it recorded.
    private func moveFuel(from old: RideSettings) {
        guard old.rideSkis != settings.rideSkis else { return }
        #if os(watchOS)
        let here = RideSummary.Source.watch
        #else
        let here = RideSummary.Source.phone
        #endif
        for ride in rides where ride.source == here {
            let (before, after) = (old.skiID(of: ride), settings.skiID(of: ride))
            if before != after { fuel.move(ride, from: settings[ski: before], to: settings[ski: after]) }
        }
    }

    /// Puts a ride on another ski, whether it's saved yet or not.
    func setSki(_ id: UUID, for ride: RideSummary) {
        if pendingRide?.id == ride.id {
            pendingRide?.summary.skiID = id
            pendingRide?.summary.craftName = settings[ski: id].name
            if let pendingRide { checkpoint(pendingRide) }
            #if os(watchOS)
            delayAutoSave(by: 15)
            #endif
        } else {
            settings.move(ride, to: id)
        }
    }

    /// The phone asked the watch to start. Its choice of ski and ride type may still be on the way.
    func startRideFromPhone() async {
        try? await Task.sleep(for: .seconds(1.5))
        await startRide()
    }

    func discardPendingRide() {
        autoSaveAt = nil
        pendingRide = nil
        discardCheckpoint()
        Task { try? await health.endSession(saving: nil) }
    }

    func addSlowZone(at place: Coordinate) {
        let limit = settings.units == .metric ? 10.0 : 5
        settings.slowZones.append(SlowZone(name: "Zone \(settings.slowZones.count + 1)", center: place, radius: 200,
                                           limit: settings.units.metresPerSecond(fromSpeed: limit)))
    }

    private func checkpoint(_ ride: Ride) {
        let (store, previous) = (store, checkpointWrite)
        checkpointWrite = Task.detached(priority: .utility) {
            await previous?.value
            try? store.saveCheckpoint(ride)
        }
    }

    /// Runs after any write still in flight, which would otherwise bring the file back.
    private func discardCheckpoint() {
        let (store, previous) = (store, checkpointWrite)
        checkpointWrite = Task.detached(priority: .utility) {
            await previous?.value
            store.clearCheckpoint()
        }
    }

    // MARK: Logbook

    /// Adds or replaces one ride, without reading every file again.
    private func list(_ summary: RideSummary) {
        var updated = rides.filter { $0.id != summary.id }
        updated.insert(summary, at: updated.firstIndex { $0.start < summary.start } ?? updated.endIndex)
        rides = updated
    }

    /// Gives rides from before wide turns counted their turns, once. One at a time in the background: each has to be read in full.
    private func recountTurns() async {
        for id in rides.filter(\.needsRecount).map(\.id) {
            guard !recorder.isActive else { return }
            guard let ride = await loadRide(id), var summary = rides.first(where: { $0.id == id }) else { continue }
            summary.turns = ride.summary.turns
            summary.turnRule = RideSummary.currentTurnRule
            try? store.save(summary)
            list(summary)
        }
    }

    func loadRide(_ id: UUID) async -> Ride? {
        let store = store
        return await Task.detached { try? store.load(id) }.value
    }

    @discardableResult
    func update(_ ride: Ride) -> Bool {
        do {
            try store.save(ride)
            list(ride.summary)
            return true
        } catch {
            errorMessage = "Couldn't save the ride: \(error.localizedDescription)"
            return false
        }
    }

    private static let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")
    private static let deletedKey = "deletedRideIDs"

    private func hasRide(_ id: String) -> Bool {
        rides.contains { $0.id.uuidString == id } || (UserDefaults.standard.stringArray(forKey: Self.deletedKey) ?? []).contains(id)
    }

    /// So that the other device doesn't send it again.
    private func rememberDeleted(_ id: UUID) {
        let deleted = UserDefaults.standard.stringArray(forKey: Self.deletedKey) ?? []
        if !Self.isDemo, !deleted.contains(id.uuidString) { UserDefaults.standard.set(deleted + [id.uuidString], forKey: Self.deletedKey) }
    }

    func delete(_ id: UUID) {
        do {
            try store.delete(id)
            rememberDeleted(id)
        } catch {
            errorMessage = "Couldn't delete the ride: \(error.localizedDescription)"
            return
        }
        rides.removeAll { $0.id == id }
    }

    // MARK: Sync

    /// Gets watch rides onto the phone. Called whenever either app opens or the two come into range.
    func syncRides() {
        guard !Self.isDemo else { return }
        #if os(watchOS)
        if !recorder.isActive { sync.sendMissingRides(rides.map(\.id), from: store) }
        #else
        sync.requestRides()
        if UIApplication.shared.applicationState == .active { sync.watchLive() }
        #endif
    }

    private func connectSync() {
        sync.onSettings = { [weak self] remote in
            guard let self else { return }
            let merged = self.settings.merged(with: remote)
            self.isStampingSettings = true
            self.settings = merged
            self.isStampingSettings = false
            // The other side is missing something of ours.
            if merged != remote { self.sync.send(settings: merged) }
        }
        sync.onReady = { [weak self] in
            guard let self else { return }
            if self.settings.modified > .distantPast { self.sync.send(settings: self.settings) }
            self.syncRides()
        }
        #if os(watchOS)
        recorder.onSnapshot = { [weak self] live in
            self?.sync.send(live: live)
            self?.shareIfWanted(live)
        }
        #else
        recorder.onSnapshot = { [weak self] in self?.shareIfWanted($0) }
        sync.onRide = { [weak self] ride in
            guard let self else { return false }
            self.watchLive = nil
            // A resend must not overwrite a title or notes edited here, or undo a delete.
            if self.hasRide(ride.id.uuidString) { return true }
            var ride = ride
            ride.recountTurns()
            // Keep what was written here on the first part of a ride that was carried on.
            let replaced = ride.summary.replaces ?? []
            if let part = self.rides.first(where: { replaced.contains($0.id) }) {
                ride.summary.title = part.title
                ride.summary.notes = part.notes
            }
            guard self.update(ride) else { return false }
            replaced.forEach(self.retire)
            return true
        }
        sync.hasRide = { [weak self] in self?.hasRide($0) ?? false }
        sync.onLive = { [weak self] live in
            guard let self else { return }
            self.watchLive = live
            self.watchLiveReceived = .now
            if UIApplication.shared.applicationState == .active { self.sync.watchLive() }
            Task {
                try? await Task.sleep(for: .seconds(25))
                if Date.now.timeIntervalSince(self.watchLiveReceived) >= 24.5 { self.watchLive = nil }
            }
        }
        #endif
        sync.activate()
    }

    private func settingsChanged(from old: RideSettings) {
        moveFuel(from: old)
        // Turned off, or moved to another group, here or on the other device.
        if old.groupID != nil, old.isSharing(at: .now), old.groupID != settings.groupID || !settings.isSharing(at: .now) {
            Task { await group.stopSharing() }
        }
        if !isStampingSettings {
            // With @Observable this re-enters didSet, hence the flag.
            isStampingSettings = true
            settings.stamp(since: old, at: .now)
            isStampingSettings = false
            sync.send(settings: settings)
        }
        // The made-up skis and zones must not replace real ones.
        if !Self.isDemo, let data = try? settings.encoded() { UserDefaults.standard.set(data, forKey: "settings") }
    }
}
