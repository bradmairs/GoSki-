import CoreLocation
import GoSkiKit
import HealthKit

@MainActor
final class HealthService: NSObject {
    var onHeartRate: (Double, Date) -> Void = { _, _ in }
    var onActiveEnergy: (Double) -> Void = { _ in }
    var onSessionPaused: (Bool) -> Void = { _ in }
    /// The workout ended without being asked to.
    var onSessionLost: () -> Void = {}

    private let store = HKHealthStore()
    #if os(watchOS)
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    /// Asked for, but not reported back yet.
    private var requested: (state: HKWorkoutSessionState, time: Date)?
    /// What to ask for once that has happened, when the rider has changed their mind in the meantime.
    private var next: HKWorkoutSessionState?
    #endif

    nonisolated static var configuration: HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .waterSports
        configuration.locationType = .outdoor
        return configuration
    }

    /// Declining Health access is fine: the ride still records, just without heart rate or a Health entry.
    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let energy = HKQuantityType(.activeEnergyBurned)
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute(), energy]
        #if os(watchOS)
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), energy, HKCharacteristicType(.dateOfBirth)]
        #else
        let read: Set<HKObjectType> = [HKObjectType.activitySummaryType(), HKQuantityType(.bodyMass), HKCharacteristicType(.dateOfBirth)]
        #endif
        guard (try? await store.requestAuthorization(toShare: share, read: read)) != nil else { return }
        #if os(iOS)
        // Starting a ride asks too, so the card offering to connect has to hear about it.
        UserDefaults.standard.set(true, forKey: "healthConnected")
        #endif
    }

    /// Age-based maximum heart rate, if Health knows the rider's date of birth.
    func maxHeartRateFromAge() async -> Double? {
        await requestAuthorization()
        guard let birth = try? store.dateOfBirthComponents(), let date = Calendar.current.date(from: birth),
              let age = Calendar.current.dateComponents([.year], from: date, to: .now).year, (5...110).contains(age) else { return nil }
        return HeartRateZones.estimatedMax(age: age)
    }

    /// Shown with the workout in the Fitness and Health apps.
    private func metadata(for ride: Ride) -> [String: Any] {
        let metresPerSecond = HKUnit.meter().unitDivided(by: .second())
        return [
            HKMetadataKeyWorkoutBrandName: "PWC Tracker",
            HKMetadataKeyIndoorWorkout: false,
            HKMetadataKeyAverageSpeed: HKQuantity(unit: metresPerSecond, doubleValue: ride.summary.averageMovingSpeed),
            HKMetadataKeyMaximumSpeed: HKQuantity(unit: metresPerSecond, doubleValue: ride.summary.topSpeed),
        ]
    }

    private func addRoute(_ ride: Ride, to workout: HKWorkout) async throws {
        // A ride carried on after a crash also has the part before this workout, which Health already holds.
        let locations = ride.track.filter { $0.time >= workout.startDate }.map {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude),
                       altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1,
                       course: $0.course ?? -1, speed: $0.speed, timestamp: $0.time)
        }
        // Routes can be refused on their own. The workout is in Health either way.
        guard !locations.isEmpty, store.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized else { return }
        let route = HKWorkoutRouteBuilder(healthStore: store, device: .local())
        try await route.insertRouteData(locations)
        try await route.finishRoute(with: workout, metadata: nil)
    }

    #if os(watchOS)
    /// Wakes the heart-rate sensor ahead of a ride. Nothing is recorded yet.
    func prepareSession() {
        session = try? makeSession()
        session?.prepare()
    }

    private func makeSession() throws -> HKWorkoutSession {
        let session = try HKWorkoutSession(healthStore: store, configuration: Self.configuration)
        session.delegate = self
        return session
    }

    func startSession(at date: Date) async throws {
        let session: HKWorkoutSession
        if let prepared = self.session, [.notStarted, .prepared].contains(prepared.state) { session = prepared } else { session = try makeSession() }
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: Self.configuration)
        builder.delegate = self
        self.session = session
        self.builder = builder
        (requested, next) = (nil, nil)
        session.startActivity(with: date)
        do {
            try await builder.beginCollection(at: date)
        } catch {
            // Saving to Health was declined. The session alone still keeps the app running for the ride.
            self.builder = nil
        }
    }

    /// Pausing a paused workout is an error, so each only acts when there's something to change.
    func pause() { change(to: .paused) }
    func resume() { change(to: .running) }

    private func change(to state: HKWorkoutSessionState) {
        guard let session, session.state == .running || session.state == .paused else { return }
        next = nil
        if let onItsWay, onItsWay != session.state {
            if onItsWay != state { next = state }
        } else if session.state != state {
            requested = (state, .now)
            if state == .paused { session.pause() } else { session.resume() }
        }
    }

    /// Given up on after a few seconds, so a request that came to nothing can't block the next one.
    private var onItsWay: HKWorkoutSessionState? { requested.flatMap { Date.now.timeIntervalSince($0.time) < 5 ? $0.state : nil } }

    /// True if the workout is on its way to somewhere else, so this report says nothing about what the rider wants.
    private func isOutOfDate(_ state: HKWorkoutSessionState) -> Bool {
        guard state == .running || state == .paused else { return false }
        if let onItsWay, onItsWay != state { return true }
        requested = nil
        guard let wanted = next, wanted != state else { return false }
        change(to: wanted)
        return true
    }

    var sessionStateName: String {
        switch session?.state {
        case .running: "running"
        case .paused: "paused"
        case .prepared: "prepared"
        case .notStarted: "not started"
        case .stopped: "stopped"
        case .ended: "ended"
        default: "missing"
        }
    }

    var isSessionRunning: Bool { session?.state == .running || session?.state == .paused }
    var isSessionPaused: Bool { session?.state == .paused }

    /// Ends the workout, saving it to Health when `ride` is given and discarding it otherwise.
    func endSession(saving ride: Ride?) async throws {
        guard let session else { return }
        let builder = builder
        self.session = nil
        self.builder = nil
        if session.state != .ended { session.end() }
        guard let builder else { return }
        guard let ride else {
            builder.discardWorkout()
            return
        }
        try await builder.endCollection(at: ride.summary.end)
        try await builder.addMetadata(metadata(for: ride))
        if let workout = try await builder.finishWorkout() { try await addRoute(ride, to: workout) }
    }

    /// After a crash watchOS relaunches the app with the workout still running. Takes it back, if there is one.
    func recoverSession() async -> Bool {
        guard session == nil, let found = try? await store.recoverActiveWorkoutSession() else { return false }
        guard session == nil, found.state == .running || found.state == .paused else { return false }
        let builder = found.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: Self.configuration)
        builder.delegate = self
        found.delegate = self
        session = found
        self.builder = builder
        return true
    }

    /// Closes off a workout left running by a ride that won't be carried on. The ride itself comes back from its checkpoint.
    func closeInterruptedSession() async {
        guard self.session == nil, let session = try? await store.recoverActiveWorkoutSession(), self.session == nil else { return }
        let builder = session.associatedWorkoutBuilder()
        session.end()
        try? await builder.endCollection(at: .now)
        _ = try? await builder.finishWorkout()
    }
    #else
    func pause() {}
    func resume() {}

    func endSession(saving ride: Ride?) async throws {
        guard let ride, HKHealthStore.isHealthDataAvailable(),
              store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else { return }
        let builder = HKWorkoutBuilder(healthStore: store, configuration: Self.configuration, device: .local())
        try await builder.beginCollection(at: ride.summary.start)
        let pauses = zip(ride.track, ride.track.dropFirst()).filter { $0.segment != $1.segment }.flatMap { before, after in
            [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: before.time, duration: 0), metadata: nil),
             HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: after.time, duration: 0), metadata: nil)]
        }
        if !pauses.isEmpty { try await builder.addWorkoutEvents(pauses) }
        if let kilocalories = ride.summary.activeEnergy, kilocalories > 0,
           store.authorizationStatus(for: HKQuantityType(.activeEnergyBurned)) == .sharingAuthorized {
            try await builder.addSamples([HKQuantitySample(type: HKQuantityType(.activeEnergyBurned),
                                                           quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kilocalories),
                                                           start: ride.summary.start, end: ride.summary.end)])
        }
        try await builder.addMetadata(metadata(for: ride))
        try await builder.endCollection(at: ride.summary.end)
        if let workout = try await builder.finishWorkout() { try await addRoute(ride, to: workout) }
    }

    func todaysActivity() async -> HKActivitySummary? {
        var day = Calendar.current.dateComponents([.era, .year, .month, .day], from: .now)
        day.calendar = .current
        let query = HKActivitySummaryQueryDescriptor(predicate: HKQuery.predicateForActivitySummary(with: day))
        return try? await query.result(for: store).first
    }

    /// The phone has no heart-rate sensor, so its calories are estimated from weight and moving time.
    func estimatedEnergy(movingDuration: TimeInterval) async -> Double? {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.bodyMass))],
                                            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        guard let sample = try? await query.result(for: store).first else { return nil }
        return Energy.jetSkiing(kilograms: sample.quantity.doubleValue(for: .gramUnit(with: .kilo)), duration: movingDuration)
    }

    /// Opens PWC Tracker on the paired watch and has it start recording.
    func startOnWatch() async throws {
        await requestAuthorization()
        try await store.startWatchApp(toHandle: Self.configuration)
    }
    #endif
}

#if os(watchOS)
extension HealthService: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard workoutSession === session, !isOutOfDate(workoutSession.state) else { return }
            // The state now, not the one reported: after a quick pause and resume an old report would undo the newer tap.
            switch workoutSession.state {
            case .paused: onSessionPaused(true)
            case .running where fromState == .paused: onSessionPaused(false)
            case .stopped, .ended: onSessionLost()
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            if workoutSession === session { onSessionLost() }
        }
    }
}

extension HealthService: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let heartRate = HKQuantityType(.heartRate)
        let energy = HKQuantityType(.activeEnergyBurned)
        var reading: (bpm: Double, time: Date)?
        var kilocalories: Double?
        if types.contains(heartRate), let stats = builder.statistics(for: heartRate),
           let bpm = stats.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())) {
            reading = (bpm, stats.mostRecentQuantityDateInterval()?.end ?? .now)
        }
        if types.contains(energy) {
            kilocalories = builder.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        }
        Task { @MainActor [reading, kilocalories] in
            if let reading { onHeartRate(reading.bpm, reading.time) }
            if let kilocalories { onActiveEnergy(kilocalories) }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}
}
#endif
