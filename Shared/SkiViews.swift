import GoSkiKit
import SwiftUI

/// Which ski the next ride is on. Nothing to choose with only one.
struct SkiPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.settings.activeSkis.count > 1 {
            Picker(selection: $model.settings.skiID) {
                ForEach(model.settings.activeSkis) { Text($0.name).tag($0.id) }
            } label: {
                Label("Jet ski", systemImage: "water.waves")
            }
        }
    }
}

/// Which ski a ride was on, for putting right a wrong choice.
struct RideSkiPicker: View {
    @Environment(AppModel.self) private var model
    let ride: RideSummary

    var body: some View {
        let id = ride.id == model.pendingRide?.id ? ride.skiID ?? Ski.firstID : model.settings.skiID(of: ride)
        // A removed ski stays on offer for the rides it has.
        let skis = model.settings.skis.filter { !$0.isRemoved || $0.id == id }
        if skis.count > 1 {
            Picker("Jet ski", selection: Binding { id } set: { model.setSki($0, for: ride) }) {
                ForEach(skis) { Text($0.name).tag($0.id) }
            }
            // A menu's height doesn't grow, so a name on two lines would spill out of its box.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }
}

/// Every ski, with its service status.
struct SkiRows: View {
    @Environment(AppModel.self) private var model
    @State private var new: Ski?

    var body: some View {
        ForEach(model.settings.activeSkis) { ski in
            NavigationLink {
                SkiForm(id: ski.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ski.name)
                    Text(ski.service.message(at: .now)).font(.caption).foregroundStyle(ski.service.status(at: .now) == .fine ? .secondary : ski.service.color)
                }
            }
        }
        ProButton(.skis) { new = model.settings.addSki(at: .now) } label: { Label("Add a jet ski", systemImage: "plus") }
            .sheet(item: $new) { ski in
                NavigationStack {
                    SkiForm(id: ski.id)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { new = nil } } }
                }
            }
    }
}

struct SkiForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var confirmsRemoval = false

    var body: some View {
        @Bindable var model = model
        let units = model.settings.units
        let speed = Binding {
            units.speed(model.settings[ski: id].craft.maxSpeed).rounded()
        } set: {
            model.settings[ski: id].craft.maxSpeed = units.metresPerSecond(fromSpeed: $0)
        }
        Form {
            Group {
                Section {
                    TextField("Name", text: $model.settings[ski: id].craft.name)
                    NavigationLink {
                        ServiceView(id: id)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Service", systemImage: "wrench.adjustable.fill")
                            Text(model.settings[ski: id].service.message(at: .now)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    ExpiryRow(title: "Rego", date: $model.settings[ski: id].regoExpires)
                    ExpiryRow(title: "Insurance", date: $model.settings[ski: id].insuranceExpires)
                } header: {
                    Text("Paperwork")
                } footer: {
                    Text("Shown in the app for the last 30 days. Your iPhone also reminds you 30 days before, 7 days before and on the day.")
                }
                Section {
                    amount("Tank", "L", $model.settings[ski: id].craft.tankCapacity, in: 5...150, step: 1)
                    amount("Burn at idle", "L/h", $model.settings[ski: id].craft.idleBurn, in: 0...20, step: 0.5)
                    amount("Burn flat out", "L/h", $model.settings[ski: id].craft.fullBurn, in: 5...150, step: 1)
                    amount("Top speed", units.speedLabel, speed, in: 10...150, step: 1)
                } footer: {
                    Text("Used to estimate fuel from your speed. It can't read your real gauge, so always check that too.")
                }
                if model.settings.activeSkis.count > 1 {
                    Button("Remove this jet ski", systemImage: "trash", role: .destructive) { confirmsRemoval = true }
                }
            }
            .themedRow()
        }
        .themedList()
        .navigationTitle(model.settings[ski: id].name)
        .confirmationDialog("Remove \(model.settings[ski: id].name)?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                dismiss()
                model.settings.removeSki(id)
            }
        } message: {
            Text("Its rides stay in your logbook.")
        }
    }

    @ViewBuilder
    private func amount(_ title: String, _ unit: String, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        #if os(iOS)
        NumberField(title: "\(title) (\(unit))", value: value)
        #else
        Stepper(value: value, in: range, step: step) {
            VStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1)))) \(unit)").font(.headline)
            }
        }
        #endif
    }
}

/// Narrows a list of rides to one ski. Only there once rides have been on more than one.
struct SkiFilter: View {
    @Environment(AppModel.self) private var model
    @Binding var skiID: UUID?

    var body: some View {
        let used = Set(model.rides.map(model.settings.skiID(of:)))
        let skis = model.settings.skis.filter { used.contains($0.id) }
        if skis.count > 1 {
            let picker = Picker("Jet ski", selection: $skiID) {
                Text("All jet skis").tag(UUID?.none)
                ForEach(skis) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            #if os(iOS)
            Menu("Show one jet ski", systemImage: skiID == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                picker.pickerStyle(.inline)
            }
            #else
            picker
            #endif
        }
    }
}

extension AppModel {
    func rides(on skiID: UUID?, in list: [RideSummary]? = nil) -> [RideSummary] {
        let all = list ?? rides
        guard let skiID else { return all }
        let found = all.filter { settings.skiID(of: $0) == skiID }
        // Its last ride was deleted or moved, and the filter went with it.
        return found.isEmpty ? all : found
    }
}
