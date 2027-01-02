import GoSkiKit
import SwiftUI

extension View {
    /// The app's look for lists and forms. The watch already has a dark one.
    @ViewBuilder
    func themedList() -> some View {
        #if os(iOS)
        scrollContentBackground(.hidden).background(OceanBackground())
        #else
        self
        #endif
    }

    @ViewBuilder
    func themedRow() -> some View {
        #if os(iOS)
        listRowBackground(Color.white.opacity(0.06))
        #else
        self
        #endif
    }
}

struct NumberField: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        let field = TextField(title, value: Binding { value } set: { value = max(0, $0) }, format: .number.precision(.fractionLength(0...1)))
        #if os(iOS)
        LabeledContent(title) { field.multilineTextAlignment(.trailing).keyboardType(.decimalPad) }
        #else
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            field
        }
        #endif
    }
}

struct SlowZoneForm: View {
    @Environment(AppModel.self) private var model
    let id: UUID

    var body: some View {
        @Bindable var model = model
        let units = model.settings.units
        let zone = model.settings[zone: id]
        Form {
            Group {
                TextField("Name", text: $model.settings[zone: id].name)
                Stepper("Radius \(Int(zone.radius)) m", value: $model.settings[zone: id].radius, in: 25...2000, step: 25)
                Stepper("Limit \(Int(units.speed(zone.limit).rounded())) \(units.speedLabel)", value: Binding {
                    units.speed(zone.limit).rounded()
                } set: {
                    model.settings[zone: id].limit = units.metresPerSecond(fromSpeed: $0)
                }, in: 1...80, step: 1)
            }
            .themedRow()
        }
        .themedList()
        .navigationTitle("Slow zone")
    }
}

/// Rows for the zone list, used under the phone's map and on its own on the watch.
struct SlowZoneRows: View {
    @Environment(AppModel.self) private var model
    @State private var isLocating = false

    var body: some View {
        let units = model.settings.units
        ForEach(model.settings.slowZones) { zone in
            NavigationLink {
                SlowZoneForm(id: zone.id)
            } label: {
                LabeledContent(zone.name, value: "\(Int(units.speed(zone.limit).rounded())) \(units.speedLabel)")
            }
        }
        .onDelete { model.settings.slowZones.remove(atOffsets: $0) }
        ProButton(.slowZones) {
            isLocating = true
            model.recorder.requestLocationPermission()
            Task {
                do {
                    model.addSlowZone(at: try await CurrentPlace.find())
                } catch {
                    model.errorMessage = error.localizedDescription
                }
                isLocating = false
            }
        } label: {
            Label(isLocating ? "Finding you…" : "Add one where I am", systemImage: "location.fill")
        }
        .disabled(isLocating)
    }
}

struct CoursesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List {
            Group {
                ForEach(model.settings.courses) { course in
                    VStack(alignment: .leading) {
                        TextField("Name", text: $model.settings[course: course.id].name).font(.headline)
                        Text(course.best.map { "Best \(Format.lap($0.duration)) on \($0.date.formatted(date: .abbreviated, time: .omitted))" } ?? "No laps yet")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete {
                    model.settings.courses.remove(atOffsets: $0)
                    if model.settings.course == nil { model.settings.courseID = nil }
                }
                if !model.pro.isPro { ProRow(feature: .courses) }
                Text("To make a course, start a ride with the type set to Lap racing and tap Set start line as you cross where you want it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .themedRow()
        }
        .themedList()
        .navigationTitle("Courses")
    }
}

extension ServiceLog {
    func message(at now: Date) -> String {
        switch status(at: now) {
        case .due: "Service due"
        case .soon: hoursLeft <= 5 ? String(format: "Service due in %.1f h", hoursLeft) : "Service due soon"
        case .fine: String(format: "%.0f h to next service", hoursLeft)
        }
    }

    var color: Color {
        switch status(at: .now) {
        case .due: Style.danger
        case .soon: .yellow
        case .fine: Style.accent
        }
    }
}

struct ServiceView: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    @State private var confirms = false

    var body: some View {
        @Bindable var model = model
        let log = model.settings[ski: id].service
        Form {
            Group {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(log.message(at: .now)).font(.title3.bold()).foregroundStyle(log.color)
                        ProgressView(value: min(1, max(0, 1 - log.hoursLeft / max(1, log.intervalHours)))).tint(log.color)
                        if let date = log.dueDate() { Text("Or by \(date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary) }
                    }
                    Button("Mark as serviced today", systemImage: "checkmark.seal.fill") { confirms = true }
                }
                Section {
                    NumberField(title: "Engine hours", value: Binding { log.totalHours } set: { model.settings[ski: id].service.setTotal($0) })
                    NumberField(title: "Service every (h)", value: $model.settings[ski: id].service.intervalHours)
                    Stepper("Or every \(log.intervalMonths) months", value: $model.settings[ski: id].service.intervalMonths, in: 1...36)
                    Toggle("Remind me", isOn: $model.settings[ski: id].service.isOn)
                } footer: {
                    Text("Set engine hours from your ski's own meter. Ride time is added after each saved ride. Check your manual for the right intervals.")
                }
                if !log.entries.isEmpty {
                    Section("History") {
                        ForEach(log.entries.sorted { $0.date > $1.date }) { entry in
                            LabeledContent(entry.date.formatted(date: .abbreviated, time: .omitted), value: String(format: "%.1f h", entry.hours))
                        }
                    }
                }
            }
            .themedRow()
        }
        .themedList()
        .navigationTitle(model.settings.activeSkis.count > 1 ? model.settings[ski: id].name : "Service")
        .confirmationDialog("Log a service today?", isPresented: $confirms, titleVisibility: .visible) {
            Button("Log service") { model.settings[ski: id].service.markServiced(at: .now) }
        }
    }
}
