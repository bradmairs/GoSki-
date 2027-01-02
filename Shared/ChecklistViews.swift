import GoSkiKit
import SwiftUI

/// Ticks for this outing. They clear after a ride, or after six hours.
struct ChecklistRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(model.settings.checklist) { item in
            let isTicked = model.ticks.isTicked(item, at: .now)
            Button { model.ticks.toggle(item, at: .now) } label: {
                HStack(spacing: 12) {
                    Image(systemName: isTicked ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isTicked ? .green : .secondary)
                    Text(item.text).strikethrough(isTicked).foregroundStyle(isTicked ? .secondary : .primary).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isTicked ? .isSelected : [])
        }
    }
}

/// Rego and insurance about to run out, or over.
struct ExpiryNotices: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(Expiry.notices(for: model.settings.skis, at: .now)) { notice in
            NavigationLink { SkiForm(id: notice.ski.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(notice.text, systemImage: "doc.text.fill").font(.headline).foregroundStyle(notice.days <= 7 ? Style.danger : .yellow)
                    if model.settings.activeSkis.count > 1 { Text(notice.ski.name).font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                #if os(iOS)
                .padding().glassCard()
                #endif
            }
        }
    }
}

/// A date that may not be known.
struct ExpiryRow: View {
    let title: String
    @Binding var date: Date?

    var body: some View {
        Toggle(title, isOn: Binding { date != nil } set: {
            date = $0 ? Calendar.current.date(byAdding: .year, value: 1, to: .now) : nil
        })
        if date != nil {
            DatePicker("Runs out", selection: Binding { date ?? .now } set: { date = $0 }, displayedComponents: .date)
        }
    }
}
