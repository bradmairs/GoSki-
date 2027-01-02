import CloudKit
import Foundation
import GoSkiKit
import Observation
#if os(watchOS)
import WidgetKit
#endif
#if os(iOS)
import UIKit
#endif

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var rides: [RideSummary] = [] {
        didSet {
            updateWatchFace()
            #if os(iOS)
            if isReady { backup.changed() }
            #endif
        }
    }
    /// Figures of rides this watch has cleared, now that the phone keeps them.
    private(set) var pastRides: [RideSummary] = []
    private(set) var watchLive: LiveSnapshot? {
        didSet {
            #if os(iOS)
            updateLockScreen()
            #endif
        }
    }
    /// This outing's checklist.
    var ticks = ChecklistTicks() {
        didSet { if !Self.isDemo, let data = try? JSONEncoder().encode(ticks) { UserDefaults.standard.set(data, forKey: "checklistTicks") } }
    }
    var errorMessage: String?
    /// A finished ride waiting for the rider to save or discard it.
    var pendingRide: Ride?
    /// When an unanswered ride saves itself, on the watch: wet fingers shouldn't have to find another button.
    private(set) var autoSaveAt: Date?
    /// A ride cut off when the app stopped, which could be carried on.
    private(set) var interrupted: Checkpoint?
    /// Whether to ask the rider about it. Not asked when its workout is still running: then it just carries on.
    private(set) var asksToResume = false
    @ObservationIgnored private var recovery: Task<Void, Never>?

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

    /// Fuel in the chosen ski before the next ride.
    var fuelFraction: Double {
        get { fuel.level(of: settings.ski.id) }
        set { fuel.set(newValue, for: settings.ski.id, at: .now) }
    }

    let recorder: RideRecorder
    let group = GroupService()
    let pro = ProStore()
    @ObservationIgnored let health: HealthService
    @ObservationIgnored let store: RideStore
    let sync = SyncService()
    #if os(iOS)
    @ObservationIgnored private let lockScreen = LockScreenRide()
    @ObservationIgnored private(set) lazy var backup = BackupService(model: self)
    /// Loading what's already here at launch isn't a change.
    @ObservationIgnored private var isReady = false
    #endif
    @ObservationIgnored private var isStampingSettings = false
    @ObservationIgnored private var isNaming = false
    @ObservationIgnored private var watchLiveReceived = Date.distantPast
    @ObservationIgnored private var checkpointWrite: Task<Void, Never>?
    @ObservationIgnored private var shownGlance: RideGlance?
    /// Sharing was off and only came on to call for help.
    @ObservationIgnored private var isSharingForHelp = false

    /// With `-demo`, `-screen <name>` opens straight to that screen.
    static let demoScreen = ProcessInfo.processInfo.arguments.contains("-demo") ? UserDefaults.standard.string(forKey: "screen") : nil

    /// Whether this app was here before this launch, rather than just installed.
    @ObservationIgnored private(set) var hasBeenUsed = false

    /// Riding, or with something to ask the rider about a ride.
    var isBusy: Bool {
        recorder.isActive || recorder.rescue.isShowing || recorder.errorMessage != nil || pendingRide != nil || watchLive != nil
            || interrupted != nil || errorMessage != nil
    }

    private init() {
        let defaults = UserDefaults.standard
        let hadSettings = defaults.data(forKey: "settings") != nil
        settings = defaults.data(forKey: "settings").flatMap { try? RideSettings.decode($0) } ?? RideSettings()
        // Before there was a choice of ski there was one fuel level.
        fuel = FuelTanks(levels: defaults.dictionary(forKey: "fuelBySki") as? [String: Double]
                            ?? [Ski.firstID.uuidString: defaults.object(forKey: "fuelFraction") as? Double ?? 1],
                         setAt: defaults.dictionary(forKey: "fuelSetAt") as? [String: Date] ?? [:])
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
            settings.usesChecklist = Self.demoScreen?.hasPrefix("checklist") == true
            settings.spots = [Spot(kind: .ramp, place: launch, name: "Harbour ramp"), Spot(kind: .fuel, place: launch.moved(metres: 1400, bearing: 300)),
                              Spot(kind: .sandbar, place: launch.moved(metres: 1100, bearing: 80)), Spot(kind: .hazard, place: launch.moved(metres: 700, bearing: 140), name: "Old pylons")]
            settings[ski: Ski.firstID].regoExpires = Calendar.current.date(byAdding: .day, value: 12, to: .now)
            settings.service.startingHours = 46.2
            let second = settings.addSki(at: .now)
            settings[ski: second.id].craft.name = "Race ski"
            settings[ski: second.id].service.startingHours = 12
            let lapStart = Date.now.addingTimeInterval(-3 * 86400)
            var laps = DemoRide.laps(start: lapStart, settings: settings).ride(endingAt: lapStart.addingTimeInterval(400))
            laps.complete()
            laps.summary.setPlace("Miami Beach")
            try? store.save(laps)
            for i in 0..<5 {
                let gap = Self.demoScreen == "season" ? 33 : 4
                let start = Date.now.addingTimeInterval(-Double(i * gap + 1) * 86400)
                var ride = DemoRide.make(start: start, settings: settings, minutes: 18 + i * 6, seed: UInt64(i + 1))
                if i % 2 == 1 { ride.summary.skiID = second.id }
                ride.complete()
                ride.summary.setPlace("Miami Beach")
                try? store.save(ride)
            }
        }
        let saved = store.summaries()
        hasBeenUsed = hadSettings || !saved.isEmpty
        rides = saved
        #if os(watchOS)
        pastRides = store.past()
        #endif
        if !isDemo, let data = defaults.data(forKey: "checklistTicks"), let saved = try? JSONDecoder().decode(ChecklistTicks.self, from: data) { ticks = saved }
        // Left over if the app closed in the middle of saving a ride that was carried on.
        rides.flatMap { $0.replaces ?? [] }.forEach(retire)
        if let found = store.checkpoint() {
            if found.canResume(at: .now) { interrupted = found } else { file(found) }
        }

        recorder.onCheckpoint = { [weak self] in self?.checkpoint($0) }
        recorder.onNeedsHelp = { [weak self] in self?.riderNeedsHelp($0) }
        if isDemo {
            switch Self.demoScreen {
            case "live", "stats", "nav", "controls", "spotarrows", "lockscreen": recorder.showDemo(settings: settings)
            case "rescue":
                settings.groupID = "demo"
                settings.emergencyAlertsGroup = true
                recorder.showRescueDemo()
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
            case "pausedride":
                recorder.showDemo(settings: settings)
                recorder.pause()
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
            updateWatchFace()
            Task(priority: .utility) {
                await completeRides()
                nameRides()
            }
            // A position left behind by a ride that ended offline or in a crash.
            if !settings.isSharing(at: .now) || interrupted == nil { Task { await group.stopSharing() } }
            if interrupted != nil { recovery = Task { await recoverInterrupted() } }
        }
        #if os(iOS)
        isReady = true
        if Self.demoScreen != "lockscreen" { updateLockScreen() }
        #endif
    }

    // MARK: Riding

    func startRide() async {
        // Started from the phone, say, with the last ride still waiting for an answer: keep that one.
        if pendingRide != nil { savePendingRide() }
        await recovery?.value
        guard pendingRide == nil, !recorder.isActive else { return }
        if interrupted != nil { finishInterrupted() }
        await recorder.start(settings: settings, fuelFraction: fuelFraction)
    }

    private func recoverInterrupted() async {
        #if os(watchOS)
        if await health.recoverSession() {
            await resumeInterrupted(hasWorkout: true)
            return
        }
        #endif
        asksToResume = true
    }

    #if os(watchOS)
    /// watchOS says a workout outlived the app. If no ride goes with it, there's nothing to carry on.
    func workoutOutlivedApp() async {
        await recovery?.value
        if !recorder.isActive, recorder.countdown == nil, pendingRide == nil { await health.closeInterruptedSession() }
    }
    #endif

    func resumeInterrupted(hasWorkout: Bool = false) async {
        asksToResume = false
        guard var checkpoint = interrupted else { return }
        // Counted before trying, so a ride that stops the app every time isn't tried forever.
        checkpoint.progress?.attempts += 1
        try? store.saveCheckpoint(checkpoint)
        let hasResumed = await recorder.resume(checkpoint, settings: settings, hasWorkout: hasWorkout)
        if hasResumed { interrupted = nil } else { finishInterrupted() }
    }

    /// Puts an interrupted ride in the logbook as it stands.
    func finishInterrupted() {
        asksToResume = false
        guard let checkpoint = interrupted else { return }
        interrupted = nil
        file(checkpoint)
        setSharing(false)
        syncRides()
        Task { try? await health.endSession(saving: checkpoint.ride) }
    }

    private func file(_ checkpoint: Checkpoint) {
        // Nothing to keep from the first moments of a ride.
        guard !checkpoint.ride.track.isEmpty || checkpoint.ride.summary.activeDuration >= 60 else {
            store.clearCheckpoint()
            return
        }
        guard let ride = store.recoverCheckpoint() else { return }
        list(ride.summary)
        recordResults(of: ride)
        errorMessage = "PWC Tracker closed before your last ride was saved. Everything up to then is in your logbook."
    }

    func endRide() {
        // Asked twice, the second time has no ride, and mustn't drop the one that's waiting.
        guard let finished = recorder.finish() else { return }
        pendingRide = finished
        ticks = ChecklistTicks()
        updateWatchFace()
        #if os(iOS)
        updateLockScreen()
        #endif
        setSharing(false)
        // Until the rider chooses, a crash or a dead battery must not lose the ride.
        if let pendingRide { checkpoint(Checkpoint(finished: pendingRide)) }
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
        guard var ride = pendingRide else { return }
        ride.complete()
        do {
            try store.save(ride)
        } catch {
            errorMessage = "Couldn't save the ride: \(error.localizedDescription)"
            return
        }
        pendingRide = nil
        discardCheckpoint()
        list(ride.summary)
        recordResults(of: ride)
        syncRides()
        nameRides()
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
        // Not accepted, so the same invitation works later.
        guard pro.isPro else {
            errorMessage = "Ride groups are part of PWC Tracker Pro. Turn Pro on in the iPhone app, under Garage, then open the invitation again."
            return
        }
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

    /// The rider fell and hasn't answered, or has since said they're OK.
    private func riderNeedsHelp(_ needsHelp: Bool) {
        guard settings.emergencyAlertsGroup, let id = settings.groupID else { return }
        if needsHelp, !settings.isSharing(at: .now) {
            setSharing(true)
            isSharingForHelp = true
        }
        group.sendAlert(needsHelp: needsHelp, name: settings.riderName, to: id)
        if !needsHelp, isSharingForHelp {
            isSharingForHelp = false
            setSharing(false)
        }
    }

    private func shareIfWanted(_ live: LiveSnapshot) {
        if let id = settings.groupID, settings.isSharing(at: .now) { group.send(live, name: settings.riderName, to: id) }
    }

    /// Adds to engine hours, takes off fuel and keeps any new best lap.
    private func recordResults(of ride: Ride) {
        var updated = settings
        updated.countHours(of: ride.summary)
        if let course = ride.summary.course { updated.keep(course, isPro: pro.isPro) }
        settings = updated
        fuel.use(ride.summary.fuelUsed, from: settings[ski: settings.skiID(of: ride.summary)])
    }

    /// Puts a ride on another ski, whether it's saved yet or not.
    func setSki(_ id: UUID, for ride: RideSummary) {
        if pendingRide?.id == ride.id {
            pendingRide?.summary.skiID = id
            pendingRide?.summary.craftName = settings[ski: id].name
            if let pendingRide { checkpoint(Checkpoint(finished: pendingRide)) }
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

    @discardableResult
    func addSpot(at place: Coordinate) -> Spot {
        let spot = Spot(kind: .other, place: place)
        settings.spots.append(spot)
        return spot
    }

    private func checkpoint(_ checkpoint: Checkpoint) {
        let (store, previous) = (store, checkpointWrite)
        checkpointWrite = Task.detached(priority: .utility) {
            await previous?.value
            try? store.saveCheckpoint(checkpoint)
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

    #if os(iOS)
    func updateLockScreen() {
        lockScreen.show(recorder.isActive ? recorder.snapshot : watchLive, units: settings.units, isWatch: !recorder.isActive)
    }

    func planReminders() {
        if !Self.isDemo { ExpiryReminders.plan(for: settings.skis) }
    }
    #endif

    /// Keeps the complications up to date, without asking watchOS for more redraws than it allows.
    private func updateWatchFace() {
        #if os(watchOS)
        guard !Self.isDemo else { return }
        let glance = RideGlance(live: recorder.isActive ? recorder.snapshot : nil, rides: rides, units: settings.units, at: .now)
        guard glance.needsRedraw(after: shownGlance) else { return }
        shownGlance = glance
        GlanceStore.save(glance)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    // MARK: Logbook

    /// Adds or replaces one ride, without reading every file again.
    private func list(_ summary: RideSummary) {
        var updated = rides.filter { $0.id != summary.id }
        updated.insert(summary, at: updated.firstIndex { $0.start < summary.start } ?? updated.endIndex)
        rides = updated
    }

    /// Gives older rides what later versions work out, once. One at a time in the background: each has to be read in full.
    private func completeRides() async {
        for id in rides.filter(\.isIncomplete).map(\.id) {
            guard !recorder.isActive else { return }
            guard let ride = await loadRide(id), var summary = rides.first(where: { $0.id == id }) else { continue }
            summary.turns = ride.summary.turns
            summary.turnRule = RideSummary.currentTurnRule
            summary.outline = ride.summary.outline
            try? store.save(summary)
            list(summary)
        }
    }

    /// Adds the place to rides still named only after the time of day. Without a signal they wait for another time.
    private func nameRides() {
        guard !Self.isDemo, !isNaming else { return }
        isNaming = true
        Task(priority: .utility) {
            defer { isNaming = false }
            while !recorder.isActive, let ride = rides.first(where: \.needsPlace), let start = ride.outline?.start {
                let known = ride.knownPlace(from: rides)
                let asked = known == nil ? await PlaceNames.name(of: start) : nil
                guard let place = known ?? asked else { return }
                // It may have been renamed or deleted meanwhile.
                guard var current = rides.first(where: { $0.id == ride.id }) else { continue }
                current.setPlace(place)
                try? store.save(current)
                list(current)
                // Apple turns away apps that ask too often.
                if known == nil { try? await Task.sleep(for: .seconds(2)) }
            }
        }
    }

    func loadRide(_ id: UUID) async -> Ride? {
        let store = store
        return await Task.detached { try? store.load(id) }.value
    }

    @discardableResult
    func update(_ ride: Ride) -> Bool {
        var ride = ride
        ride.complete()
        do {
            try store.save(ride)
            list(ride.summary)
            return true
        } catch {
            errorMessage = "Couldn't save the ride: \(error.localizedDescription)"
            return false
        }
    }

    static let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")
    private static let deletedKey = "deletedRideIDs"

    private func hasRide(_ id: String) -> Bool {
        rides.contains { $0.id.uuidString == id } || (UserDefaults.standard.stringArray(forKey: Self.deletedKey) ?? []).contains(id)
    }

    /// So that the other device doesn't send it again.
    private func rememberDeleted(_ id: UUID) {
        let deleted = UserDefaults.standard.stringArray(forKey: Self.deletedKey) ?? []
        if !Self.isDemo, !deleted.contains(id.uuidString) { UserDefaults.standard.set(deleted + [id.uuidString], forKey: Self.deletedKey) }
    }

    /// Removes the first part of a ride that was carried on, now that the whole ride is saved.
    private func retire(_ id: UUID) {
        rememberDeleted(id)
        guard rides.contains(where: { $0.id == id }) else { return }
        try? store.delete(id)
        rides.removeAll { $0.id == id }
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
        nameRides()
        if !settings.isSharing(at: .now) { Task { await group.removeLeftovers() } }
        #if os(watchOS)
        if !recorder.isActive {
            sync.sendMissingRides(rides.map(\.id), from: store)
            clearOldRides()
        }
        #else
        sync.requestRides()
        if UIApplication.shared.applicationState == .active { sync.watchLive() }
        #endif
    }

    #if os(watchOS)
    private static let keptOnWatch = 20

    /// Makes room by dropping older rides the phone has. It's asked again first: a new or wiped phone may not have them any more.
    /// Once each launch it's asked about them all, so that such a phone gets back what's here.
    private func clearOldRides() {
        guard !isClearing, !hasRechecked || !RideStore.clearable(rides, keeping: Self.keptOnWatch, saved: sync.confirmed).isEmpty else { return }
        isClearing = true
        Task {
            defer { isClearing = false }
            let known = sync.confirmed
            let asked = rides.map(\.id).filter(known.contains)
            guard !asked.isEmpty, let saved = await sync.stillThere(asked) else { return }
            hasRechecked = true
            guard !recorder.isActive else { return }
            let old = Set(RideStore.clearable(rides, keeping: Self.keptOnWatch, saved: saved))
            let cleared = Set(rides.filter { old.contains($0.id) && (try? store.clear($0)) != nil }.map(\.id))
            if !cleared.isEmpty {
                rides.removeAll { cleared.contains($0.id) }
                pastRides = store.past()
            }
            if saved.count < asked.count { sync.sendMissingRides(rides.map(\.id), from: store) }
        }
    }
    @ObservationIgnored private var hasRechecked = false
    @ObservationIgnored private var isClearing = false
    #endif

    private func connectSync() {
        sync.onSettings = { [weak self] remote in
            guard let self else { return }
            let merged = self.settings.merged(with: remote)
            self.isStampingSettings = true
            self.settings = merged
            self.isStampingSettings = false
            // The other side is missing something of ours.
            if !merged.matches(remote) { self.sync.send(settings: merged) }
        }
        #if os(iOS)
        sync.isPro = { [weak self] in self?.pro.isPro }
        pro.onChange = { [weak self] in if let self { self.sync.send(settings: self.settings) } }
        #else
        sync.onPro = { [weak self] in self?.pro.hear(fromPhone: $0) }
        #endif
        sync.onReady = { [weak self] in
            guard let self else { return }
            self.sync.send(settings: self.settings)
            self.syncRides()
        }
        #if os(watchOS)
        recorder.onSnapshot = { [weak self] live in
            self?.updateWatchFace()
            self?.sync.send(live: live)
            self?.shareIfWanted(live)
        }
        #else
        recorder.onSnapshot = { [weak self] in
            self?.shareIfWanted($0)
            self?.updateLockScreen()
        }
        sync.onRide = { [weak self] ride in
            guard let self else { return false }
            self.watchLive = nil
            // A resend must not overwrite a title or notes edited here, or undo a delete.
            if self.hasRide(ride.id.uuidString) { return true }
            var ride = ride
            // Keep what was written here on the first part of a ride that was carried on.
            let replaced = ride.summary.replaces ?? []
            if let part = self.rides.first(where: { replaced.contains($0.id) }) {
                ride.summary.title = part.title
                ride.summary.place = part.place
                ride.summary.notes = part.notes
            }
            guard self.update(ride) else { return false }
            replaced.forEach(self.retire)
            self.nameRides()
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

    /// Rides may be put on another ski here or on the other device. Each keeps the fuel of the rides it recorded itself.
    private func moveFuel(from old: RideSettings) {
        guard old.rideSkis != settings.rideSkis else { return }
        #if os(watchOS)
        let own = RideSummary.Source.watch
        #else
        let own = RideSummary.Source.phone
        #endif
        for ride in rides where ride.source == own && old.skiID(of: ride) != settings.skiID(of: ride) {
            fuel.move(ride, from: settings[ski: old.skiID(of: ride)], to: settings[ski: settings.skiID(of: ride)])
        }
    }

    private func settingsChanged(from old: RideSettings) {
        // Turned off, or moved to another group, here or on the other device.
        if old.groupID != nil, old.isSharing(at: .now), old.groupID != settings.groupID || !settings.isSharing(at: .now) {
            Task { await group.stopSharing() }
        }
        moveFuel(from: old)
        if !isStampingSettings {
            // With @Observable this re-enters didSet, hence the flag.
            isStampingSettings = true
            settings.stamp(since: old, at: .now)
            isStampingSettings = false
            sync.send(settings: settings)
        }
        if old.units != settings.units { updateWatchFace() }
        // The made-up skis and zones must not replace real ones.
        if !Self.isDemo, let data = try? settings.encoded() { UserDefaults.standard.set(data, forKey: "settings") }
        #if os(iOS)
        backup.changed()
        if Expiry.reminders(for: old.skis, at: .now) != Expiry.reminders(for: settings.skis, at: .now) { planReminders() }
        #endif
    }

    // MARK: Backup

    #if os(iOS)
    var deletedRides: [String] { UserDefaults.standard.stringArray(forKey: Self.deletedKey) ?? [] }
    var backupInfo: BackupInfo { BackupInfo(settings: settings, fuel: fuel, rides: rides, deleted: deletedRides, at: .now) }

    /// Shows the rides an import put in the store, and takes in the settings that came with them.
    func take(_ found: Backup.Found) {
        if let info = found.info {
            // From how things are now: a ride may have come from the watch while the import ran.
            let result = backupInfo.restored(from: info, sharing: settings, at: .now)
            isStampingSettings = true
            settings = result.settings
            isStampingSettings = false
            fuel = result.fuel
            UserDefaults.standard.set(result.deleted, forKey: Self.deletedKey)
            sync.send(settings: settings)
        }
        rides = store.summaries()
        nameRides()
    }
    #endif
}
