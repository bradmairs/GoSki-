import Foundation
import GoSkiKit
import WatchConnectivity

/// Watch → phone: finished rides (queued by the system, so they arrive whenever the phone is next around) and live stats.
/// Both ways: settings. Nothing here is required for recording.
@MainActor
final class SyncService: NSObject {
    var onRide: (Ride) -> Void = { _ in }
    var onSettings: (RideSettings) -> Void = { _ in }
    var onLive: (LiveSnapshot) -> Void = { _ in }
    /// Called once the other device can be talked to.
    var onReady: () -> Void = {}

    private var session: WCSession? { WCSession.isSupported() ? .default : nil }
    private static let sentKey = "sentRideIDs"

    func activate() {
        session?.delegate = self
        session?.activate()
    }

    private var isCounterpartInstalled: Bool {
        guard let session, session.activationState == .activated else { return false }
        #if os(watchOS)
        return session.isCompanionAppInstalled
        #else
        return session.isWatchAppInstalled
        #endif
    }

    func send(settings: RideSettings) {
        guard isCounterpartInstalled, let data = try? RideStore.encoder().encode(settings) else { return }
        try? session?.updateApplicationContext(["settings": data])
    }

    #if os(watchOS)
    func send(live snapshot: LiveSnapshot) {
        guard isCounterpartInstalled, let session, session.isReachable,
              let data = try? RideStore.encoder().encode(snapshot) else { return }
        session.sendMessageData(data, replyHandler: nil)
    }

    /// Queues every ride the phone hasn't confirmed. Safe to call repeatedly.
    func sendUnsentRides(_ ids: [UUID], from store: RideStore) {
        guard isCounterpartInstalled, let session else { return }
        let sent = Set(UserDefaults.standard.stringArray(forKey: Self.sentKey) ?? [])
        let queued = Set(session.outstandingFileTransfers.compactMap { $0.file.metadata?["id"] as? String })
        for id in ids.map(\.uuidString) where !sent.contains(id) && !queued.contains(id) {
            session.transferFile(store.rideURL(UUID(uuidString: id)!), metadata: ["id": id])
        }
    }
    #endif
}

extension SyncService: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext["settings"] as? Data
        Task { @MainActor in
            receive(settings: context)
            onReady()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context["settings"] as? Data
        Task { @MainActor in receive(settings: data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        guard let live = try? RideStore.decoder().decode(LiveSnapshot.self, from: data) else { return }
        Task { @MainActor in onLive(live) }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is deleted as soon as this returns, so read it here.
        guard let data = try? Data(contentsOf: file.fileURL),
              let ride = try? RideStore.decoder().decode(Ride.self, from: data) else { return }
        Task { @MainActor in onRide(ride) }
    }

    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: Error?) {
        guard error == nil, let id = transfer.file.metadata?["id"] as? String else { return }
        Task { @MainActor in
            let sent = UserDefaults.standard.stringArray(forKey: Self.sentKey) ?? []
            UserDefaults.standard.set(sent + [id], forKey: Self.sentKey)
        }
    }

    #if os(watchOS)
    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        Task { @MainActor in onReady() }
    }
    #else
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in onReady() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #endif

    private func receive(settings data: Data?) {
        guard let data, let settings = try? RideStore.decoder().decode(RideSettings.self, from: data) else { return }
        onSettings(settings)
    }
}
