import GoSkiKit
import SwiftUI
import UserNotifications

/// On the Ride page until everything's ticked.
struct ChecklistCard: View {
    @Environment(AppModel.self) private var model
    @State private var isOpen = AppModel.demoScreen == "checklist"

    var body: some View {
        let items = model.settings.checklist
        if !items.isEmpty {
            TimelineView(.everyMinute) { context in
                let left = model.ticks.left(of: items, at: context.date)
                DisclosureGroup(isExpanded: $isOpen) {
                    VStack(spacing: 14) { ChecklistRows() }.padding(.top, 12)
                } label: {
                    Label(left == 0 ? "Ready to launch" : "Launch checklist: \(left) to check", systemImage: left == 0 ? "checkmark.seal.fill" : "checklist")
                        .font(.headline).foregroundStyle(left == 0 ? .green : .primary)
                }
                .padding().glassCard()
            }
        }
    }
}

/// Changing what's on it.
struct ChecklistEditor: View {
    @Environment(AppModel.self) private var model
    @State private var new = ""

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                ForEach($model.settings.checklist) { $item in TextField("Check", text: $item.text) }
                    .onDelete { model.settings.checklist.remove(atOffsets: $0) }
                    .onMove { model.settings.checklist.move(fromOffsets: $0, toOffset: $1) }
                TextField("Add something to check", text: $new).onSubmit(add)
            } footer: {
                Text("Shown before a ride on your iPhone and Apple Watch. Ticks clear after each ride. Swipe to remove one.")
            }
            .themedRow()
            if model.settings.checklist != ChecklistItem.standard {
                Button("Use the standard list") { model.settings.checklist = ChecklistItem.standard }.themedRow()
            }
        }
        .themedList()
        .navigationTitle("Launch checklist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .onDisappear {
            add()
            model.settings.checklist.removeAll { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        }
    }

    private func add() {
        let text = new.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { model.settings.checklist.append(ChecklistItem(text: text)) }
        new = ""
    }
}

/// Notifications 30 days, 7 days and on the day rego or insurance runs out.
@MainActor
enum ExpiryReminders {
    private static var work: Task<Void, Never>?

    /// Also asks to send them, the first time there's one to send.
    static func plan(for skis: [Ski]) {
        let wanted = Expiry.reminders(for: skis, at: .now)
        let previous = work
        work = Task {
            await previous?.value
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("expiry-") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard !wanted.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            for reminder in wanted {
                let content = UNMutableNotificationContent()
                content.title = "PWC Tracker"
                content.body = reminder.text
                content.sound = .default
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fire)
                try? await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            }
        }
    }
}
