import Foundation

public struct EmergencyContact: Codable, Hashable, Sendable {
    public var name = ""
    public var phone = ""

    public init() {}

    var number: String { phone.filter { $0.isASCII && ($0.isNumber || $0 == "+") } }
    public var isUsable: Bool { number.count >= 3 }

    public var callURL: URL? { isUsable ? URL(string: "tel:\(number)") : nil }

    /// Opens a message ready to send. Apple lets no app send one by itself.
    public func messageURL(_ text: String) -> URL? {
        guard isUsable, let body = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "sms:\(number)&body=\(body)")
    }

    public static func message(fallAt time: Date?, position: Coordinate?) -> String {
        let when = time.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        let place = position.map { " Position: \($0.mapsURL.absoluteString)" } ?? " The position isn't known."
        return "I may need help. PWC Tracker noticed a possible fall from my jet ski\(when) and I didn't respond.\(place)"
    }
}

/// After a possible fall: waits for the rider to get going, asks if they're OK, and says when to raise the alarm.
public struct RescueMonitor: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        /// Nearly everyone is back on within half a minute.
        case waiting(until: Date)
        case asking(until: Date)
        case alarmed
        /// A practice run reached its end. Nothing was sent.
        case practised
    }

    public enum Action: Equatable, Sendable {
        case none
        /// Get the rider's attention.
        case nudge
        case raiseAlarm
    }

    static let patience = 30.0
    static let countdown = 60.0
    static let practiceCountdown = 15.0
    static let alarmedInterval = 5
    /// Well above what a swimmer or a drifting ski does.
    static let ridingSpeed = 4.0
    static let ridingReadings = 3

    public private(set) var state = State.idle
    public private(set) var isPractice = false
    private var riding = 0
    private var beats = 0

    public init() {}

    /// Whether the rider has something to answer.
    public var isShowing: Bool {
        switch state {
        case .asking, .alarmed, .practised: true
        case .idle, .waiting: false
        }
    }

    public mutating func fell(at now: Date) {
        // A second knock mustn't start the wait over.
        guard state == .idle || isPractice else { return }
        self = RescueMonitor()
        state = .waiting(until: now.addingTimeInterval(Self.patience))
    }

    /// Shows what would happen, without ever raising the alarm.
    public mutating func practise(at now: Date) {
        guard state == .idle else { return }
        isPractice = true
        state = .asking(until: now.addingTimeInterval(Self.practiceCountdown))
    }

    public mutating func riderIsOK() { self = RescueMonitor() }

    /// Call about once a second with the current speed, or 0 without GPS.
    public mutating func update(at now: Date, speed: Double) -> Action {
        riding = speed >= Self.ridingSpeed ? riding + 1 : 0
        if riding >= Self.ridingReadings, !isPractice {
            // Once the alarm is out only the rider can call it off: a rescue boat moves too.
            switch state {
            case .waiting, .asking: self = RescueMonitor()
            default: break
            }
        }
        switch state {
        case .idle, .practised: return .none
        case .waiting(let until):
            guard now >= until else { return .none }
            state = .asking(until: now.addingTimeInterval(Self.countdown))
            return .nudge
        case .asking(let until):
            guard now >= until else { return .nudge }
            state = isPractice ? .practised : .alarmed
            return isPractice ? .none : .raiseAlarm
        case .alarmed:
            // Keeps making itself heard for whoever is looking, without draining the battery.
            beats += 1
            return beats % Self.alarmedInterval == 0 ? .nudge : .none
        }
    }
}
