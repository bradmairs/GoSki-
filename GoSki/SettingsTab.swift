import GoSkiKit
import SwiftUI

struct SettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let units = model.settings.units
        NavigationStack {
            Form {
                Group {
                    Section("Your jet skis") { SkiRows() }
                    Section {
                        NavigationLink { ProView() } label: {
                            Label("PWC Tracker Pro", systemImage: "star.fill").badge(model.pro.isPro ? "On" : "")
                        }
                    }
                    Section {
                        NavigationLink { SlowZonesView() } label: { Label("Slow zones", systemImage: "tortoise.fill").badge(badge(model.settings.slowZones.count)) }
                        NavigationLink { SpotsView() } label: { Label("Spots", systemImage: "mappin.and.ellipse").badge(badge(model.settings.spots.count)) }
                        NavigationLink { ChecklistEditor() } label: { Label("Launch checklist", systemImage: "checklist").badge(model.settings.usesChecklist ? Text("On") : model.pro.isPro ? Text("Off") : lock) }
                        NavigationLink { CoursesView() } label: { Label("Courses", systemImage: "flag.checkered").badge(badge(model.settings.courses.count)) }
                    }
                    Section {
                        NavigationLink { EmergencySettings() } label: { Label("Emergency check", systemImage: "sos").badge(model.settings.emergencyCheck ? "On" : "Off") }
                    }
                    Section("Units") {
                        Picker("Units", selection: $model.settings.units) {
                            ForEach(UnitSystem.allCases, id: \.self) { Text($0.name) }
                        }
                    }

                    Section {
                        limit("Speed limit", units.speedLabel, $model.settings.speedLimit, initial: 30, to: units.speed, from: units.metresPerSecond(fromSpeed:))
                        limit("Distance from launch", units.distanceLabel, $model.settings.maxDistanceFromLaunch, initial: 3, to: units.distance, from: units.metres(fromDistance:))
                        Toggle("Turn back while there's fuel", isOn: $model.settings.turnBackAlert)
                        Toggle("Fuel: one third used and reserve", isOn: $model.settings.fuelAlerts)
                        Toggle("30 minutes before sunset", isOn: $model.settings.sunsetAlert)
                        Toggle("High heart rate", isOn: $model.settings.highHeartRateAlert)
                        Toggle("Tap me when I land a jump", isOn: $model.settings.jumpHaptics)
                    } header: {
                        Text("Alerts")
                    } footer: {
                        Text("The turn back alert is worked out from your speed, your ski's fuel figures and the level you set before the ride. It can't read your tank, and wind or swell can use more, so trust your gauge over it.\n\nAlerts and overboard marks are aids, not safety equipment. PWC Tracker does not call emergency services. Wear your life jacket and kill-switch lanyard.")
                    }

                    Section("Heart rate") {
                        Stepper("Max heart rate: \(Int(model.settings.maxHeartRate))", value: $model.settings.maxHeartRate, in: 120...220, step: 1)
                        Button("Estimate from my age in Health", systemImage: "heart.fill") {
                            Task {
                                if let estimate = await model.health.maxHeartRateFromAge() {
                                    model.settings.maxHeartRate = estimate
                                } else {
                                    model.errorMessage = "Health didn't share a date of birth. Add it in the Health app, or check PWC Tracker's access there."
                                }
                            }
                        }
                    }

                    Section {
                        Toggle("Auto-pause", isOn: $model.settings.autoPause)
                    } footer: {
                        Text("Stops the clock after 30 seconds of drifting or standing still, and starts it again when you ride off. Never during lap racing.")
                    }

                    Section("Apple Watch") {
                        Toggle("Water Lock on rides", isOn: $model.settings.autoWaterLock)
                    }

                    Section {
                        NavigationLink { BackupView() } label: { Label("iCloud backup", systemImage: "icloud.fill").badge(model.backup.isOn ? "On" : "Off") }
                    }

                    Section {
                        NavigationLink {
                            WhatsNewView(releases: Release.all).navigationTitle("What's new").navigationBarTitleDisplayMode(.inline)
                        } label: { Label("What's new", systemImage: "sparkles") }
                    }
                }
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .background(OceanBackground())
            .navigationTitle("Garage")
        }
    }

    private var lock: Text { Text(Image(systemName: "lock.fill")).accessibilityLabel("Part of Pro") }

    private func badge(_ count: Int) -> Text? { count > 0 ? Text("\(count)") : model.pro.isPro ? nil : lock }

    @ViewBuilder
    private func limit(_ title: String, _ label: String, _ value: Binding<Double?>, initial: Double,
                       to display: @escaping (Double) -> Double, from parse: @escaping (Double) -> Double) -> some View {
        Toggle(title, isOn: Binding { value.wrappedValue != nil } set: { value.wrappedValue = $0 ? parse(initial) : nil })
        if let current = value.wrappedValue {
            let shown = Int(display(current).rounded())
            Stepper("\(shown) \(label)", value: Binding { shown } set: { value.wrappedValue = parse(Double($0)) }, in: 1...150)
        }
    }
}
