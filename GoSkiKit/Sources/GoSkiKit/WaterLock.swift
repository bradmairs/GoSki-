import Foundation

/// Decides when to ask the watch for Water Lock, and when the rider has unlocked it.
/// An app can only ask: the watch may take a moment, drop the lock again or ignore the request, and never says which.
public struct WaterLockKeeper: Sendable {
    /// Why it isn't worth asking right now.
    public enum Blocker: String, Sendable {
        case workoutNotRunning = "the workout isn't running"
        case notOnScreen = "the app isn't on screen"
        case messageShowing = "a message is open"
    }

    public enum Action: Equatable, Sendable {
        case none, askForLock
        /// The rider unlocked the watch, which mid-ride nearly always means it's over.
        case unlocked
        case locked(after: TimeInterval, tries: Int)
        /// Still not locked after a fair wait. Said once for each request; asking goes on.
        case failed(tries: Int, blocker: Blocker?, drops: Int)
    }

    /// Asking again sooner could interrupt a lock that's just coming on.
    static let retryInterval = 4.0
    static let patience = 15.0
    /// A lock shorter than this was dropped by the watch: unlocking takes a long press of the crown.
    static let shortestUnlock = 2.5
    static let maxDrops = 3

    private var wantedSince: Date?
    private var lastAsked: Date?
    private var lockedSince: Date?
    private var tries = 0
    private var drops = 0
    private var hasReported = false

    public init() {}

    public var isWaiting: Bool { wantedSince != nil }

    public mutating func request(at now: Date) {
        self = WaterLockKeeper()
        wantedSince = now
    }

    public mutating func cancel() { self = WaterLockKeeper() }

    /// A lock that hasn't come on yet isn't wanted any more. One that's already on stays.
    public mutating func paused() {
        if lockedSince == nil { cancel() }
    }

    /// Back into the lock when a paused ride goes on, unless the watch stayed locked all along.
    public mutating func resumed(at now: Date) {
        if lockedSince == nil { request(at: now) }
    }

    /// Call about once a second.
    public mutating func update(at now: Date, isLocked: Bool, blocker: Blocker?) -> Action {
        if isLocked {
            guard lockedSince == nil else { return .none }
            lockedSince = now
            defer { wantedSince = nil }
            return wantedSince.map { .locked(after: now.timeIntervalSince($0), tries: tries) } ?? .none
        }
        if let since = lockedSince {
            lockedSince = nil
            guard now.timeIntervalSince(since) < Self.shortestUnlock, drops < Self.maxDrops else { return .unlocked }
            drops += 1
            wantedSince = now
            lastAsked = now
            return .none
        }
        guard let wantedSince else { return .none }
        if !hasReported, now.timeIntervalSince(wantedSince) >= Self.patience {
            hasReported = true
            return .failed(tries: tries, blocker: blocker, drops: drops)
        }
        guard blocker == nil, lastAsked.map({ now.timeIntervalSince($0) >= Self.retryInterval }) ?? true else { return .none }
        lastAsked = now
        tries += 1
        return .askForLock
    }
}
