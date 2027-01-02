import Foundation

/// One thing to check before launching.
public struct ChecklistItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var text: String

    public init(id: UUID = UUID(), text: String) {
        self.id = id
        self.text = text
    }

    /// The same IDs on every device, so a phone and watch agree on them without having talked.
    public static let standard = ["Life jacket on", "Bung in", "Kill cord attached", "Fuel checked"].enumerated().map {
        ChecklistItem(id: UUID(uuidString: "00000000-0000-0000-0001-00000000000\($0.offset + 1)")!, text: $0.element)
    }
}

/// What's been ticked for this outing. Starts again for the next: after a ride, or half a day.
public struct ChecklistTicks: Codable, Equatable, Sendable {
    static let lasts = 6 * 3600.0
    private var ticked: [UUID: Date] = [:]

    public init() {}

    public func isTicked(_ item: ChecklistItem, at now: Date) -> Bool {
        // A clock put back mustn't leave yesterday's ticks standing.
        ticked[item.id].map { abs(now.timeIntervalSince($0)) < Self.lasts } ?? false
    }

    public mutating func toggle(_ item: ChecklistItem, at now: Date) { ticked[item.id] = isTicked(item, at: now) ? nil : now }

    public func left(of items: [ChecklistItem], at now: Date) -> Int { items.count { !isTicked($0, at: now) } }
}

/// Papers that run out.
public enum Expiry {
    public enum Paper: String, CaseIterable, Sendable {
        case rego, insurance

        public var name: String { self == .rego ? "Rego" : "Insurance" }

        public func date(of ski: Ski) -> Date? { self == .rego ? ski.regoExpires : ski.insuranceExpires }
    }

    public struct Notice: Hashable, Identifiable, Sendable {
        public let ski: Ski
        public let paper: Paper
        /// 0 is the last day, negative is over.
        public let days: Int
        public var id: String { "\(paper.rawValue)-\(ski.id.uuidString)" }

        public var text: String {
            switch days {
            case ..<(-1): "\(paper.name) ran out \(-days) days ago"
            case -1: "\(paper.name) ran out yesterday"
            case 0: "\(paper.name) runs out today"
            case 1: "\(paper.name) runs out tomorrow"
            default: "\(paper.name) runs out in \(days) days"
            }
        }
    }

    public struct Reminder: Hashable, Sendable {
        public let id: String
        public let fire: Date
        public let text: String
    }

    static let warnings = [30, 7, 0]

    /// What to show now: anything in its last 30 days, or over. Most urgent first.
    public static func notices(for skis: [Ski], at now: Date, calendar: Calendar = .current) -> [Notice] {
        skis.filter { !$0.isRemoved }.flatMap { ski in
            Paper.allCases.compactMap { paper in
                guard let date = paper.date(of: ski), let days = days(from: now, to: date, calendar), days <= 30 else { return nil }
                return Notice(ski: ski, paper: paper, days: days)
            }
        }.sorted { ($0.days, $0.id) < ($1.days, $1.id) }
    }

    /// Notifications still to come, at 9 in the morning.
    public static func reminders(for skis: [Ski], at now: Date, calendar: Calendar = .current) -> [Reminder] {
        let active = skis.filter { !$0.isRemoved }
        return active.flatMap { ski in
            Paper.allCases.flatMap { paper -> [Reminder] in
                guard let date = paper.date(of: ski) else { return [] }
                return warnings.compactMap { days in
                    guard let day = calendar.date(byAdding: .day, value: -days, to: date),
                          let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day), fire > now else { return nil }
                    let notice = Notice(ski: ski, paper: paper, days: days)
                    return Reminder(id: "expiry-\(notice.id)-\(days)", fire: fire, text: active.count > 1 ? "\(ski.name): \(notice.text)" : notice.text)
                }
            }
        }.sorted { ($0.fire, $0.id) < ($1.fire, $1.id) }
    }

    private static func days(from now: Date, to date: Date, _ calendar: Calendar) -> Int? {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
    }
}
