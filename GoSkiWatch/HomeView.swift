import GoSkiKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var isStarting = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Button {
                    isStarting = true
                    Task {
                        await model.startRide()
                        isStarting = false
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(isStarting ? "Starting…" : "Start ride").font(.title2.weight(.black))
                        if model.settings.activeSkis.count > 1 { Text(model.settings.ski.name).font(.caption.bold()).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 84)
                }
                .disabled(isStarting)
                .listRowBackground(
                    ZStack {
                        Style.brand
                        Waves()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                )

                SkiPicker()
                if model.settings.service.status(at: .now) != .fine {
                    NavigationLink {
                        ServiceView(id: model.settings.skiID)
                    } label: {
                        Text(model.settings.service.message(at: .now)).font(.headline).foregroundStyle(model.settings.service.color)
                    }
                }
                ExpiryNotices()
                if model.settings.usesChecklist, !model.settings.checklist.isEmpty {
                    NavigationLink {
                        List { ChecklistRows() }.navigationTitle("Checklist")
                    } label: {
                        let left = model.ticks.left(of: model.settings.checklist, at: .now)
                        Label(left == 0 ? "Ready to launch" : "Checklist: \(left) left", systemImage: left == 0 ? "checkmark.seal.fill" : "checklist")
                            .foregroundStyle(left == 0 ? .green : .primary)
                    }
                }
                ModePicker()
                NavigationLink {
                    GroupList().navigationTitle("Ride group")
                } label: {
                    Label("Ride group", systemImage: "person.3.fill")
                        .foregroundStyle(model.settings.isSharing(at: .now) ? .green : .primary)
                }
                NavigationLink {
                    FuelView()
                } label: {
                    LabeledContent {
                        Text(model.fuelFraction, format: .percent.precision(.fractionLength(0)))
                    } label: {
                        Label("Fuel", systemImage: "fuelpump.fill")
                    }
                }
                NavigationLink {
                    LogbookView()
                } label: {
                    LabeledContent {
                        Text("\(model.rides.count)")
                    } label: {
                        Label("Logbook", systemImage: "book.fill")
                    }
                }
                NavigationLink {
                    RecordsView()
                } label: {
                    Label("Records", systemImage: "trophy.fill")
                }
                NavigationLink {
                    ConditionsView()
                } label: {
                    Label("Wind & waves", systemImage: "wind")
                }
                NavigationLink {
                    List { SlowZoneRows() }.navigationTitle("Slow zones")
                } label: {
                    Label("Slow zones", systemImage: "tortoise.fill")
                }
                NavigationLink {
                    List { SpotRows() }.navigationTitle("Spots")
                } label: {
                    Label("Spots", systemImage: "mappin.and.ellipse")
                }
                NavigationLink {
                    CoursesView()
                } label: {
                    Label("Courses", systemImage: "flag.checkered")
                }
                NavigationLink {
                    List { SkiRows() }.navigationTitle("Jet skis")
                } label: {
                    Label("Jet skis", systemImage: "wrench.and.screwdriver.fill")
                }
                NavigationLink {
                    SettingsView()
                } label: {
                    Label("Settings", systemImage: "gearshape.fill")
                }
            }
            .containerBackground(Style.accent.gradient.opacity(0.35), for: .navigation)
            .navigationTitle("PWC Tracker")
        }
    }
}

struct FuelView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack {
            Gauge(value: model.fuelFraction) {
                Image(systemName: "fuelpump.fill")
            } currentValueLabel: {
                Text(model.fuelFraction, format: .percent.precision(.fractionLength(0)))
            }
            .gaugeStyle(.accessoryCircular)
            .tint(Gradient(colors: [.red, .yellow, .green]))
            .scaleEffect(1.3)
            .padding()
            Stepper("Fuel level", value: $model.fuelFraction, in: 0...1, step: 0.125).labelsHidden()
        }
        .navigationTitle("Fuel now")
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let units = model.settings.units
        Form {
            Picker("Units", selection: $model.settings.units) {
                ForEach(UnitSystem.allCases, id: \.self) { Text($0.name) }
            }
            Picker("Speed alert", selection: limit($model.settings.speedLimit, to: units.speed, from: units.metresPerSecond(fromSpeed:))) {
                Text("Off").tag(0)
                ForEach(Array(stride(from: 5, through: 130, by: 5)), id: \.self) { Text("\($0) \(units.speedLabel)").tag($0) }
            }
            Picker("Distance alert", selection: limit($model.settings.maxDistanceFromLaunch, to: units.distance, from: units.metres(fromDistance:))) {
                Text("Off").tag(0)
                ForEach([1, 2, 3, 5, 10, 15, 20], id: \.self) { Text("\($0) \(units.distanceLabel)").tag($0) }
            }
            Stepper(value: $model.settings.maxHeartRate, in: 120...220, step: 1) {
                Text("Max HR \(Int(model.settings.maxHeartRate))")
            }
            Button("Max HR from my age") {
                Task {
                    if let estimate = await model.health.maxHeartRateFromAge() {
                        model.settings.maxHeartRate = estimate
                    } else {
                        model.errorMessage = "Health didn't share a date of birth."
                    }
                }
            }
            Toggle("High heart rate alert", isOn: $model.settings.highHeartRateAlert)
            Toggle("Turn back alert", isOn: $model.settings.turnBackAlert)
            Toggle("Fuel alerts", isOn: $model.settings.fuelAlerts)
            Toggle("Sunset alert", isOn: $model.settings.sunsetAlert)
            Toggle("Jump haptics", isOn: $model.settings.jumpHaptics)
            NavigationLink { ProView() } label: { LabeledContent("Pro", value: model.pro.isPro ? "On" : "Off") }
            NavigationLink { EmergencySettings() } label: { Label("Emergency check", systemImage: "sos") }
            ChecklistToggle(title: "Launch checklist")
            Toggle("Auto-pause when drifting", isOn: $model.settings.autoPause)
            Toggle("Water Lock on rides", isOn: $model.settings.autoWaterLock)
            if let report = UserDefaults.standard.string(forKey: RideRecorder.waterLockReportKey) {
                VStack(alignment: .leading) {
                    Text("Last Water Lock")
                    Text(report).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Settings")
    }

    /// Bridges an optional SI limit to a whole number in display units, where 0 means off.
    private func limit(_ value: Binding<Double?>, to display: @escaping (Double) -> Double, from parse: @escaping (Double) -> Double) -> Binding<Int> {
        Binding {
            value.wrappedValue.map { Int(display($0).rounded()) } ?? 0
        } set: {
            value.wrappedValue = $0 == 0 ? nil : parse(Double($0))
        }
    }
}

struct LogbookView: View {
    @Environment(AppModel.self) private var model
    @State private var skiID: UUID?

    var body: some View {
        let rides = model.rides(on: skiID)
        List {
            SkiFilter(skiID: $skiID)
            if !model.sync.unconfirmed.isEmpty, model.sync.isCounterpartInstalled {
                Button {
                    model.syncRides()
                } label: {
                    Label {
                        Text(model.sync.isSending ? "Sending to iPhone…" : "Send to iPhone")
                        Text("\(model.sync.unconfirmed.count) not there yet").font(.caption).foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "iphone.and.arrow.forward")
                    }
                }
                .disabled(model.sync.isSending)
            }
            ForEach(rides) { ride in
                NavigationLink(value: ride) {
                    VStack(alignment: .leading) {
                        Text(ride.start, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        Text(model.settings.units.distanceText(ride.distance)).font(.headline)
                        if model.settings.skis.count > 1 { Text(model.settings.skiName(of: ride)).font(.caption) }
                        Text("Top \(model.settings.units.speedText(ride.topSpeed))").font(.caption)
                    }
                }
            }
            .onDelete { offsets in offsets.map { rides[$0].id }.forEach(model.delete) }
            if !model.pastRides.isEmpty {
                Text("\(model.pastRides.count) older \(model.pastRides.count == 1 ? "ride is" : "rides are") on your iPhone. They still count in your records here.")
                    .font(.caption2).foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
        }
        .overlay {
            if model.rides.isEmpty { ContentUnavailableView("No rides yet", systemImage: "water.waves") }
        }
        .navigationTitle("Logbook")
        .navigationDestination(for: RideSummary.self) { SummaryView(summary: $0) }
    }
}

struct SummaryView: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary
    @State private var ride: Ride?
    @State private var layers: RouteLayers?
    @State private var chart: [TrackPoint] = []
    @State private var selection: TrackPoint?

    var body: some View {
        List {
            if let ride, !ride.track.isEmpty, let layers {
                RoutePreview(ride: ride, layers: layers, highlight: selection?.coordinate).frame(height: 130).listRowInsets(EdgeInsets())
                SpeedLegend(ride: ride, units: model.settings.units)
                if !model.pro.isPro { ProRow(feature: .graphs) }
                if chart.count > 1, model.pro.isPro {
                    RideCharts(points: chart, start: summary.start, units: model.settings.units, selection: $selection)
                }
            }
            RideSkiPicker(ride: summary)
            StatRows(summary: summary)
        }
        .navigationTitle(summary.title)
        .task {
            guard let loaded = await model.loadRide(summary.id) else { return }
            (layers, chart) = await Task.detached { (RouteLayers(ride: loaded, maxPoints: 200), Analysis.charted(loaded, limit: 150)) }.value
            ride = loaded
        }
    }
}

struct StatRows: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary

    var body: some View {
        let units = model.settings.units
        ModeResults(summary: summary)
        LabeledContent("Max speed", value: units.speedText(summary.topSpeed))
        LabeledContent("Distance", value: units.distanceText(summary.distance))
        LabeledContent("Time", value: Format.duration(summary.activeDuration))
        LabeledContent("Avg speed", value: units.speedText(summary.averageMovingSpeed))
        LabeledContent("Jumps", value: "\(summary.jumps.count)")
        if let jump = summary.longestJump { LabeledContent("Best air", value: String(format: "%.1f s", jump.airtime)) }
        LabeledContent("Turns / donuts", value: "\(summary.turns.count) / \(summary.donuts)")
        ForEach(model.settings.launchTargets, id: \.self) { target in
            if let launch = summary.bestLaunch(to: target) {
                LabeledContent("0–\(Int(units.speed(target).rounded())) \(units.speedLabel)", value: String(format: "%.1f s", launch.duration))
            }
        }
        if let average = summary.averageHeartRate, let peak = summary.maxHeartRate {
            LabeledContent("Avg / max HR", value: "\(Int(average)) / \(Int(peak))")
            ZoneBars(seconds: summary.zoneSeconds)
        }
        if let energy = summary.activeEnergy { LabeledContent("Active kcal", value: "\(Int(energy))") }
        LabeledContent("Fuel (est.)", value: String(format: "%.1f L", summary.fuelUsed))
        if let feel = summary.waterFeel { LabeledContent("Water", value: feel.rawValue) }
    }
}

struct FinishView: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary
    @State private var confirmsDiscard = false

    var body: some View {
        NavigationStack {
            List {
                Button { model.savePendingRide() } label: {
                    Label {
                        Text("Save ride")
                        if let time = model.autoSaveAt {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text("Saves itself in \(max(0, Int(time.timeIntervalSince(context.date).rounded(.up))))")
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "checkmark")
                    }
                }
                .foregroundStyle(Style.accent)
                RideSkiPicker(ride: summary)
                StatRows(summary: summary)
                Button("Discard", systemImage: "trash", role: .destructive) {
                    model.delayAutoSave(by: 30)
                    confirmsDiscard = true
                }
            }
            .navigationTitle("Nice ride")
            .confirmationDialog("Discard this ride?", isPresented: $confirmsDiscard) {
                Button("Discard", role: .destructive) { model.discardPendingRide() }
            }
        }
    }
}
