#if os(iOS)
import AudioToolbox
#endif
import CoreLocation
import CoreMotion
import GoSkiKit
import HealthKit
import Observation
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// Connects this device's sensors to a `RideEngine`. Used unchanged by the watch and the phone;
/// only the watch has a live workout session, which is what supplies heart rate and keeps it running in the background.
@MainActor
@Observable
final class RideRecorder: NSObject {
    enum Phase { case idle, recording, paused }

    private(set) var phase = Phase.idle
    private(set) var snapshot = LiveSnapshot()
    private(set) var alert: RideAlert?
    private(set) var compassHeading: Double?
    private(set) var authorization = CLAuthorizationStatus.notDetermined
    private(set) var rescue = RescueMonitor()
    var errorMessage: String?

    @ObservationIgnored var onSnapshot: (LiveSnapshot) -> Void = { _ in }
    /// The rider fell and didn't answer, or (false) has since said they're OK.
    @ObservationIgnored var onNeedsHelp: (Bool) -> Void = { _ in }
    @ObservationIgnored var onCheckpoint: (Checkpoint) -> Void = { _ in }

    @ObservationIgnored private let location = CLLocationManager()
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private let health: HealthService
    @ObservationIgnored private var engine: RideEngine?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var alertExpiry: Date?
    @ObservationIgnored private var isStarting = false
    @ObservationIgnored private var usesCompass = false
    @ObservationIgnored private var lastMoving = Date.distantPast
    #if os(watchOS)
    /// Shows the finish screen: unlocking the watch mid-ride nearly always means the ride is over.
    var showsFinish = false
    /// Water Lock only works with the app on screen and the workout running, so a request waits until both are true.
    @ObservationIgnored private var waterLock = WaterLockKeeper()
    private(set) var waterLockProblem: String?
    /// The number on screen just before a ride starts.
    private(set) var countdown: Int?
    @ObservationIgnored private var isCountdownSkipped = false
    #endif

    init(health: HealthService) {
        self.health = health
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.activityType = .otherNavigation
        // Finer than this only redraws the arrow for nothing.
        location.headingFilter = 4
        authorization = location.authorizationStatus
        health.onHeartRate = { [weak self] bpm, time in self?.engine?.ingest(heartRate: bpm, at: time) }
        health.onSessionPaused = { [weak self] isPaused in
            // Pressing both watch buttons pauses the workout; keep the ride in step.
            if isPaused { self?.pause(tellsHealth: false) } else { self?.resume(tellsHealth: false) }
        }
        health.onSessionLost = { [weak self] in self?.sessionLost() }
        health.onActiveEnergy = { [weak self] kcal in self?.engine?.update(activeEnergy: kcal) }
    }

    var isActive: Bool { phase != .idle }

    /// Direction of travel when moving, otherwise where the device points.
    var facing: Double? {
        if snapshot.speed > 2, let course = snapshot.course { return course }
        return compassHeading ?? snapshot.course
    }

    func requestLocationPermission() {
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
    }

    func start(settings: RideSettings, fuelFraction: Double) async {
        guard phase == .idle, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        guard ![.denied, .restricted].contains(location.authorizationStatus) else {
            errorMessage = "PWC Tracker needs location access to track your ride. Turn it on in Settings › Privacy › Location Services."
            return
        }
        requestLocationPermission()

        let source: RideSummary.Source
        #if os(watchOS)
        source = .watch
        #else
        source = .phone
        #endif

        await health.requestAuthorization()
        #if os(watchOS)
        defer { countdown = nil }
        // The sensors warm up during the countdown; the ride starts when it ends.
        health.prepareSession()
        location.startUpdatingLocation()
        await countDown()
        let begin = Date.now
        do {
            try await health.startSession(at: begin)
        } catch {
            location.stopUpdatingLocation()
            // Without a workout session watchOS would suspend the app mid-ride.
            errorMessage = "Couldn't start the workout: \(error.localizedDescription)"
            return
        }
        #else
        let begin = Date.now
        #endif

        record(with: RideEngine(settings: settings, source: source, start: begin, fuelFraction: fuelFraction))
        #if os(watchOS)
        WKInterfaceDevice.current().play(.start)
        #endif
    }

    /// Picks up a ride that was cut off when the app stopped. `hasWorkout` is true when its workout came back with it.
    func resume(_ checkpoint: Checkpoint, settings: RideSettings, hasWorkout: Bool) async -> Bool {
        guard phase == .idle, !isStarting else { return false }
        isStarting = true
        defer { isStarting = false }
        #if os(watchOS)
        if !hasWorkout {
            do {
                try await health.startSession(at: .now)
            } catch {
                errorMessage = "Couldn't start the workout: \(error.localizedDescription)"
                return false
            }
        }
        #endif
        guard let engine = RideEngine(resuming: checkpoint, settings: settings, at: .now, hasWorkout: hasWorkout) else { return false }
        if settings.emergencyCheck, checkpoint.progress?.hasFallen == true { rescue.fell(at: .now) }
        record(with: engine, attempts: checkpoint.progress?.attempts ?? 0)
        // The workout may have been paused or resumed since the ride was last written down.
        if engine.isPaused { health.pause() } else { health.resume() }
        return true
    }

    private func record(with engine: RideEngine, attempts: Int = 0) {
        self.engine = engine
        phase = engine.isPaused ? .paused : .recording
        // From the first second, so that a crash can't take the ride with it.
        var checkpoint = engine.checkpoint(at: .now)
        checkpoint.progress?.attempts = attempts
        onCheckpoint(checkpoint)
        snapshot = engine.snapshot(at: .now)

        location.allowsBackgroundLocationUpdates = true
        #if os(iOS)
        location.pausesLocationUpdatesAutomatically = false
        location.showsBackgroundLocationIndicator = true
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
        location.startUpdatingLocation()
        usesCompass = false
        lastMoving = .now
        startMotion()
        startTicker()

        #if os(watchOS)
        showsFinish = false
        waterLockProblem = nil
        waterLock.cancel()
        if engine.settings.autoWaterLock { waterLock.request(at: .now) }
        #endif
    }

    #if os(watchOS)
    func lockScreen() {
        showsFinish = false
        waterLockProblem = nil
        waterLock.request(at: .now)
        updateWaterLock()
    }

    private func lockAfterPause() {
        waterLockProblem = nil
        if engine?.settings.autoWaterLock == true { waterLock.resumed(at: .now) }
    }

    private func updateWaterLock() {
        let device = WKInterfaceDevice.current()
        let isOnScreen = WKApplication.shared().applicationState == .active
        let blocker: WaterLockKeeper.Blocker? = if !health.isSessionRunning || (phase == .recording && health.isSessionPaused) { .workoutNotRunning }
            else if !isOnScreen { .notOnScreen }
            else if errorMessage != nil { .messageShowing }
            else { nil }
        switch waterLock.update(at: .now, isLocked: device.isWaterLockEnabled, blocker: blocker) {
        case .none: break
        case .askForLock: device.enableWaterLock()
        case .unlocked:
            // The lock turns off the touchscreen, so unlocking is how a rider answers.
            if rescue.isShowing { riderIsOK() } else { showsFinish = true }
        case .locked(let seconds, let tries):
            showsFinish = false
            waterLockProblem = nil
            report("Came on after \(Int(seconds.rounded())) s, asked \(tries)×")
        case .failed(let tries, let blocker, let drops):
            let reason = blocker?.rawValue ?? (drops > 0 ? "the watch dropped it \(drops)×" : "the watch ignored \(tries) requests")
            let problem = "Water Lock is off: \(reason)"
            waterLockProblem = problem
            // Long enough to read, without covering the ride for good.
            Task {
                try? await Task.sleep(for: .seconds(20))
                if waterLockProblem == problem { waterLockProblem = nil }
            }
            report("Didn't come on: \(reason). Asked \(tries)×. Workout \(health.sessionStateName), water rating \(device.waterResistanceRating.rawValue), \(device.model) \(device.systemVersion)")
        }
    }

    /// Kept for the watch's Settings page, as there's no seeing what happened out on the water.
    private func report(_ text: String) {
        UserDefaults.standard.set("\(Date.now.formatted(date: .abbreviated, time: .shortened)): \(text)", forKey: Self.waterLockReportKey)
    }

    static let waterLockReportKey = "waterLockReport"

    /// 3, 2, 1, with a tap on the wrist for each. Skipped with the wrist down, when watchOS could suspend the app before the workout starts.
    private func countDown() async {
        isCountdownSkipped = false
        for number in [3, 2, 1] {
            guard !isCountdownSkipped, WKApplication.shared().applicationState != .background else { break }
            countdown = number
            WKInterfaceDevice.current().play(.directionUp)
            for _ in 0..<10 where !isCountdownSkipped { try? await Task.sleep(for: .seconds(0.1)) }
        }
    }

    func skipCountdown() { isCountdownSkipped = true }

    func showCountdownDemo() { countdown = 3 }
    #endif

    /// `tellsHealth` is false when the workout changed first: pausing a paused workout is an error.
    func pause(tellsHealth: Bool = true) {
        guard phase == .recording else { return }
        engine?.pause(at: .now)
        phase = .paused
        if tellsHealth { health.pause() }
        #if os(watchOS)
        waterLock.paused()
        waterLockProblem = nil
        #endif
        tick()
    }

    func resume(tellsHealth: Bool = true) {
        guard phase == .paused else { return }
        engine?.resume(at: .now)
        phase = .recording
        if tellsHealth { health.resume() }
        #if os(watchOS)
        showsFinish = false
        lockAfterPause()
        #endif
        tick()
    }

    /// The engine stops and starts the clock itself when auto-pause is on. Keeps the buttons and the workout in step.
    private func followAutoPause() {
        guard let engine, engine.isPaused != (phase == .paused) else { return }
        phase = engine.isPaused ? .paused : .recording
        if engine.isPaused { health.pause() } else { health.resume() }
        #if os(watchOS)
        WKInterfaceDevice.current().play(engine.isPaused ? .stop : .start)
        if engine.isPaused {
            waterLock.paused()
        } else if !showsFinish {
            // With the finish screen open the rider may be at the ramp, so that screen decides when to lock.
            lockAfterPause()
        }
        #endif
    }

    func setStartLine() {
        guard let engine else { return }
        if engine.setStartLine(at: .now) {
            playHaptic(warning: false)
        } else {
            errorMessage = "Get moving with a good GPS signal first, then set the line."
        }
        tick()
    }

    /// Marks where someone went in and points navigation at it.
    func markOverboard() {
        guard let engine else { return }
        if engine.mark(.overboard, at: .now) == nil {
            errorMessage = "No GPS fix yet, so the position couldn't be marked."
        } else {
            playHaptic(warning: true)
        }
        tick()
    }

    func clearOverboard() {
        engine?.clearOverboard()
        tick()
    }

    // MARK: After a fall

    /// Shows the "Are you OK?" screen without a ride. Nothing is ever sent.
    func practiseRescue() {
        guard !isActive else { return }
        rescue.practise(at: .now)
        Task {
            while rescue.isPractice {
                updateRescue()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func riderIsOK() {
        let hadAlarmed = rescue.state == .alarmed
        rescue.riderIsOK()
        if snapshot.overboard?.kind == .possibleFall { clearOverboard() }
        if hadAlarmed { onNeedsHelp(false) }
    }

    private func updateRescue() {
        switch rescue.update(at: .now, speed: snapshot.hasGPS ? snapshot.speed : 0) {
        case .none: break
        case .nudge: playAlarm()
        case .raiseAlarm:
            playAlarm()
            onNeedsHelp(true)
        }
    }

    private func playAlarm() {
        playHaptic(warning: true)
        #if os(iOS)
        // Makes a sound even where a haptic wouldn't be felt.
        AudioServicesPlayAlertSound(1005)
        #endif
    }

    func showRescueDemo() { rescue.practise(at: .now.addingTimeInterval(20)) }

    /// Without a workout watchOS may suspend the app at any moment, so bank the ride and tell the rider.
    private func sessionLost() {
        guard let engine, phase != .idle else { return }
        onCheckpoint(engine.checkpoint(at: .now))
        errorMessage = "The workout was ended by another app or the system, so recording may stop. End this ride and start a new one."
        playHaptic(warning: true)
    }

    /// Stops recording. Returns the finished ride; the caller decides whether to keep it.
    func finish() -> Ride? {
        guard let engine else { return nil }
        let ride = engine.ride(endingAt: .now)
        self.engine = nil
        phase = .idle
        ticker?.cancel()
        location.stopUpdatingLocation()
        location.stopUpdatingHeading()
        location.allowsBackgroundLocationUpdates = false
        motion.stopDeviceMotionUpdates()
        alert = nil
        if rescue.state == .alarmed { onNeedsHelp(false) }
        rescue.riderIsOK()
        #if os(watchOS)
        showsFinish = false
        waterLockProblem = nil
        waterLock.cancel()
        WKInterfaceDevice.current().play(.stop)
        #else
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
        return ride
    }

    /// Shows a frozen mid-ride moment without touching any sensor. For screenshots.
    func showDemo(settings: RideSettings) {
        let seconds = settings.mode == .laps ? 290 : 6 * 180 + 72
        let start = Date.now.addingTimeInterval(-Double(seconds))
        let engine = settings.mode == .laps ? DemoRide.laps(start: start, settings: settings, seconds: seconds)
            : DemoRide.engine(start: start, settings: settings, seconds: seconds)
        self.engine = engine
        phase = .recording
        snapshot = engine.snapshot(at: .now)
    }

    private static let fullMotionRate = 1.0 / 50
    private static let idleMotionRate = 1.0 / 10

    /// Turns sensors down when they have nothing to tell, which saves battery on long days with a lot of floating about.
    private func adjustSensors() {
        #if os(watchOS)
        let isOnScreen = WKApplication.shared().applicationState == .active
        #else
        let isOnScreen = UIApplication.shared.applicationState == .active
        #endif
        // Under way, the GPS gives the direction. With the screen off, nobody sees the arrow.
        let wantsCompass = isOnScreen && snapshot.speed <= 3 && CLLocationManager.headingAvailable()
        if wantsCompass != usesCompass {
            usesCompass = wantsCompass
            if wantsCompass {
                location.startUpdatingHeading()
            } else {
                location.stopUpdatingHeading()
                compassHeading = nil
            }
        }
        // Jumps and hits only happen under way. Without GPS there's no telling, so stay at full rate.
        if snapshot.speed >= 1.5 || !snapshot.hasGPS { lastMoving = .now }
        let rate = Date.now.timeIntervalSince(lastMoving) > 15 || phase == .paused ? Self.idleMotionRate : Self.fullMotionRate
        if motion.isDeviceMotionActive, motion.deviceMotionUpdateInterval != rate { motion.deviceMotionUpdateInterval = rate }
    }

    private func startMotion() {
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = Self.fullMotionRate
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let (a, g) = (data.userAcceleration, data.gravity)
            let (x, y, z) = (a.x + g.x, a.y + g.y, a.z + g.z)
            let total: Double = (x * x + y * y + z * z).squareRoot()
            // Motion timestamps count from boot, on a clock that stops in sleep, so convert afresh every time.
            let age = ProcessInfo.processInfo.systemUptime - data.timestamp
            let sample = MotionSample(time: Date.now.addingTimeInterval(-age), g: total)
            MainActor.assumeIsolated { self?.engine?.ingest(sample) }
        }
    }

    private func startTicker() {
        ticker = Task { [weak self] in
            var seconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.tick()
                seconds += 1
                // Once early on, when there are first positions to go by. Long rides take longer to write, so write them half as often.
                if seconds == 10 || seconds % (seconds > 3600 ? 120 : 60) == 0, let checkpoint = self.engine?.checkpoint(at: .now) { self.onCheckpoint(checkpoint) }
            }
        }
    }

    private func tick() {
        guard let engine else { return }
        followAutoPause()
        #if os(watchOS)
        updateWaterLock()
        #endif
        var live = engine.snapshot(at: .now)
        let new = engine.drainAlerts()
        if new.contains(.possibleFall), engine.settings.emergencyCheck { rescue.fell(at: .now) }
        snapshot = live
        updateRescue()
        if rescue.state == .alarmed {
            live.needsHelp = true
            snapshot = live
        }
        adjustSensors()
        onSnapshot(snapshot)
        if let next = new.first(where: \.isWarning) ?? new.last {
            alert = next
            alertExpiry = .now.addingTimeInterval(6)
            playHaptic(warning: next.isWarning)
        } else if let alertExpiry, alertExpiry < .now {
            alert = nil
            self.alertExpiry = nil
        }
    }

    private func playHaptic(warning: Bool) {
        #if os(watchOS)
        WKInterfaceDevice.current().play(warning ? .notification : .success)
        #else
        UINotificationFeedbackGenerator().notificationOccurred(warning ? .warning : .success)
        #endif
    }
}

extension RideRecorder: CLLocationManagerDelegate {
    // Core Location calls back on the thread that created the manager, which is the main one.
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // One fix from the future would make every later one look old.
        let fixes = locations.filter { $0.timestamp.timeIntervalSinceNow < 5 }.map {
            LocationFix(time: $0.timestamp,
                        coordinate: Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude),
                        speed: $0.speed, course: $0.course, horizontalAccuracy: $0.horizontalAccuracy)
        }
        MainActor.assumeIsolated { fixes.forEach { engine?.ingest($0) } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let heading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        let valid = newHeading.headingAccuracy >= 0
        MainActor.assumeIsolated { compassHeading = valid ? heading : nil }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            authorization = status
            if status == .denied, isActive { errorMessage = "Location access is off, so this ride has no speed or route." }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Temporary loss of signal is normal on the water; the snapshot already reports missing GPS.
    }
}
