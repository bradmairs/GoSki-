import Foundation
import GoSkiKit
import Observation
import WatchConnectivity

/// Watch → phone: finished rides (queued by the system, so they arrive whenever the phone is next around) and live stats.
/// Both ways: settings. Nothing here is required for recording.
@MainActor
@Observable
final class SyncService: NSObject {
    /// Files a ride from the watch. Returns whether it's safely stored.
    @ObservationIgnored var onRide: (Ride) -> Bool = { _ in false }
    /// Whether a ride is here, or was and got deleted.
    @ObservationIgnored var hasRide: (String) -> Bool = { _ in false }
    @ObservationIgnored var onSettings: (RideSettings) -> Void = { _ in }
    @ObservationIgnored var onLive: (LiveSnapshot) -> Void = { _ in }
    @ObservationIgnored var isPro: () -> Bool? = { nil }
    @ObservationIgnored var onPro: (Bool) -> Void = { _ in }
    /// Called once the other device can be talked to.
    @ObservationIgnored var onReady: () -> Void = {}

    private var session: WCSession? { WCSession.isSupported() ? .default : nil }
    // Deliberately not the earlier "sentRideIDs", which could list rides that never arrived.
    private static let confirmedKey = "confirmedRideIDs"

    /// Rides the phone hasn't said it has.
    private(set) var unconfirmed: Set<String> = []
    private(set) var isSending = false
    /// The latest list asked for while a send was under way.
    @ObservationIgnored private var nextIDs: [UUID]?
    /// Given to the system since launch, so an unanswered ride isn't queued over and over.
    @ObservationIgnored private var handedOver: Set<String> = []
    @ObservationIgnored private var lastLive = Date.distantPast
    /// When the phone last said the ride is on its screen.
    @ObservationIgnored private var lastWatched = Date.distantPast
    @ObservationIgnored private var assembler = Parcel.Assembler()

    func activate() {
        session?.delegate = self
        session?.activate()
    }

    var isCounterpartInstalled: Bool {
        guard let session, session.activationState == .activated else { return false }
        #if os(watchOS)
        return session.isCompanionAppInstalled
        #else
        return session.isWatchAppInstalled
        #endif
    }

    /// The phone also says whether Pro is on.
    func send(settings: RideSettings) {
        guard isCounterpartInstalled else { return }
        var context: [String: Any] = [:]
        // Settings nobody has touched aren't worth sending.
        if settings.modified > .distantPast, let data = try? settings.encoded() { context["settings"] = data }
        if let isPro = isPro() { context["pro"] = isPro }
        if !context.isEmpty { try? session?.updateApplicationContext(context) }
    }

    #if os(watchOS)
    func send(live snapshot: LiveSnapshot) {
        guard isCounterpartInstalled, let session, session.isReachable,
              // Each message wakes the phone and costs both batteries: hurry only while someone's looking.
              Date.now.timeIntervalSince(lastLive) > (Date.now.timeIntervalSince(lastWatched) < 60 ? 1.5 : 9.5),
              let data = try? RideStore.encoder().encode(snapshot) else { return }
        lastLive = .now
        session.sendMessageData(data, replyHandler: nil)
    }

    /// Asks the phone which rides it lacks and sends them. Only the phone's own word counts as delivered.
    /// Safe to call repeatedly.
    func sendMissingRides(_ ids: [UUID], from store: RideStore) {
        let confirmed = Set(UserDefaults.standard.stringArray(forKey: Self.confirmedKey) ?? [])
        let waiting = ids.map(\.uuidString).filter { !confirmed.contains($0) }
        unconfirmed = Set(waiting)
        guard !waiting.isEmpty, isCounterpartInstalled, let session else { return }
        guard !isSending else {
            nextIDs = ids
            return
        }
        isSending = true
        Task {
            await send(waiting, from: store, over: session)
            isSending = false
            if let next = nextIDs {
                nextIDs = nil
                sendMissingRides(next, from: store)
            }
        }
    }

    var confirmed: Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: Self.confirmedKey) ?? []).compactMap(UUID.init))
    }

    /// Which of these the phone has right now. nil when it can't be asked. Any it has lost are sent again.
    func stillThere(_ ids: [UUID]) async -> Set<UUID>? {
        guard isCounterpartInstalled, let session, session.isReachable,
              let missing = try? await Self.ask(session, ["have": ids.map(\.uuidString)])["missing"] as? [String] else { return nil }
        if !missing.isEmpty {
            let left = (UserDefaults.standard.stringArray(forKey: Self.confirmedKey) ?? []).filter { !missing.contains($0) }
            UserDefaults.standard.set(left, forKey: Self.confirmedKey)
        }
        return Set(ids.filter { !missing.contains($0.uuidString) })
    }

    private func send(_ ids: [String], from store: RideStore, over session: WCSession) async {
        // The system carries on with these if the watch sleeps part-way, as it may just after a ride.
        // Any the phone turns out to have are called off again.
        ids.forEach { queue($0, from: store, over: session) }
        // Reaching the phone wakes its app, so this works with the phone in a pocket.
        guard session.isReachable, let missing = try? await Self.ask(session, ["have": ids])["missing"] as? [String] else { return }
        ids.filter { !missing.contains($0) }.forEach(confirm)
        for id in missing {
            do {
                let url = store.rideURL(UUID(uuidString: id)!)
                let pieces = Parcel.split(try await Task.detached { try Data(contentsOf: url) }.value)
                var isSaved = false
                for (number, piece) in pieces.enumerated() {
                    let reply = try await Self.ask(session, ["ride": id, "piece": piece, "number": number, "count": pieces.count])
                    isSaved = reply["saved"] as? Bool ?? false
                }
                if isSaved { confirm(id) }
            } catch {
                // Out of range part-way: the system finishes the job later.
                guard session.isReachable else { return }
            }
        }
    }

    private func confirm(_ id: String) {
        let confirmed = UserDefaults.standard.stringArray(forKey: Self.confirmedKey) ?? []
        if !confirmed.contains(id) { UserDefaults.standard.set(confirmed + [id], forKey: Self.confirmedKey) }
        unconfirmed.remove(id)
        WCSession.default.outstandingFileTransfers.filter { $0.file.metadata?["id"] as? String == id }.forEach { $0.cancel() }
    }

    /// Hands the file to the system, which delivers it whenever the phone is next around.
    private func queue(_ id: String, from store: RideStore, over session: WCSession) {
        let isQueued = session.outstandingFileTransfers.contains { $0.file.metadata?["id"] as? String == id }
        let url = store.rideURL(UUID(uuidString: id)!)
        // It may have been deleted here meanwhile.
        guard !isQueued, !handedOver.contains(id), FileManager.default.fileExists(atPath: url.path) else { return }
        handedOver.insert(id)
        session.transferFile(url, metadata: ["id": id])
    }

    private nonisolated static func ask(_ session: WCSession, _ message: [String: Any]) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            session.sendMessage(message, replyHandler: { continuation.resume(returning: $0) }, errorHandler: { continuation.resume(throwing: $0) })
        }
    }
    #else
    /// Nudges an open watch app to send anything missing.
    func requestRides() {
        guard isCounterpartInstalled, let session, session.isReachable else { return }
        session.sendMessage(["sendRides": true], replyHandler: nil)
    }

    /// Tells the watch the ride is on this screen, so it sends often. Needs repeating every minute.
    func watchLive() {
        guard Date.now.timeIntervalSince(lastWatched) > 30, isCounterpartInstalled, let session, session.isReachable else { return }
        lastWatched = .now
        session.sendMessage(["watching": true], replyHandler: nil)
    }

    private func answer(_ message: [String: Any]) -> [String: Any] {
        if let ids = message["have"] as? [String] { return ["missing": ids.filter { !hasRide($0) }] }
        guard let id = message["ride"] as? String, let piece = message["piece"] as? Data,
              let number = message["number"] as? Int, let count = message["count"] as? Int,
              let data = assembler.add(piece, number: number, of: count, id: id) else { return [:] }
        guard let ride = try? RideStore.decoder().read(Ride.self, from: data) else { return ["saved": false] }
        return ["saved": onRide(ride)]
    }
    #endif
}

extension SyncService: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        let (data, isPro) = (context["settings"] as? Data, context["pro"] as? Bool)
        Task { @MainActor in
            receive(settings: data, isPro: isPro)
            onReady()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let (data, isPro) = (context["settings"] as? Data, context["pro"] as? Bool)
        Task { @MainActor in receive(settings: data, isPro: isPro) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        guard let live = try? RideStore.decoder().read(LiveSnapshot.self, from: data) else { return }
        Task { @MainActor in onLive(live) }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is deleted as soon as this returns, so read it here.
        guard let data = try? Data(contentsOf: file.fileURL),
              let ride = try? RideStore.decoder().read(Ride.self, from: data) else { return }
        Task { @MainActor in _ = onRide(ride) }
    }

    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: Error?) {
        // Delivered isn't the same as saved: the next check asks the phone. A failed one may be queued again.
        guard error != nil, let id = transfer.file.metadata?["id"] as? String else { return }
        Task { @MainActor in handedOver.remove(id) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in onReady() }
    }

    #if os(watchOS)
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let (wantsRides, isWatching) = (message["sendRides"] != nil, message["watching"] != nil)
        Task { @MainActor in
            if isWatching { lastWatched = .now }
            if wantsRides { onReady() }
        }
    }

    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        Task { @MainActor in onReady() }
    }
    #else
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in replyHandler(answer(message)) }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in onReady() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #endif

    private func receive(settings data: Data?, isPro: Bool?) {
        if let isPro { onPro(isPro) }
        guard let data, let settings = try? RideSettings.decode(data) else { return }
        onSettings(settings)
    }
}
