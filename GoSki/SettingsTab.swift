import GoSkiKit
import SwiftUI

struct SettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var path = ["zones", "service"].filter { $0 == AppModel.demoScreen }

    var body: some View {
        @Bindable var model = model
        let units = model.settings.units
        NavigationStack(path: $path) {
            Form {
                Group {
                    Section {
                        NavigationLink(value: "zones") { Label("Slow zones", systemImage: "tortoise.fill").badge(model.settings.slowZones.count) }
                        NavigationLink(value: "service") { Label("Service", systemImage: "wrench.adjustable.fill").badge(Text(model.settings.service.message(at: .now))) }
                        NavigationLink(value: "courses") { Label("Courses", systemImage: "flag.checkered").badge(model.settings.courses.count) }
                    }
                    Section {
                        TextField("Name", text: $model.settings.craft.name)
                        NumberField(title: "Tank (L)", value: $model.settings.craft.tankCapacity)
                        NumberField(title: "Burn at idle (L/h)", value: $model.settings.craft.idleBurn)
                        NumberField(title: "Burn flat out (L/h)", value: $model.settings.craft.fullBurn)
                        NumberField(title: "Top speed (\(units.speedLabel))", value: Binding {
                            units.speed(model.settings.craft.maxSpeed)
                        } set: {
                            model.settings.craft.maxSpeed = units.metresPerSecond(fromSpeed: $0)
                        })
                    } header: {
                        Text("Your ski")
                    } footer: {
                        Text("Used to estimate fuel from your speed. It can't read your real gauge, so always check that too.")
                    }

                    Section("Units") {
                        Picker("Units", selection: $model.settings.units) {
                            ForEach(UnitSystem.allCases, id: \.self) { Text($0.name) }
                        }
                    }

                    Section {
                        limit("Speed limit", units.speedLabel, $model.settings.speedLimit, initial: 30, to: units.speed, from: units.metresPerSecond(fromSpeed:))
                        limit("Distance from launch", units.distanceLabel, $model.settings.maxDistanceFromLaunch, initial: 3, to: units.distance, from: units.metres(fromDistance:))
                        Toggle("Fuel: one third used and reserve", isOn: $model.settings.fuelAlerts)
                        Toggle("30 minutes before sunset", isOn: $model.settings.sunsetAlert)
                        Toggle("High heart rate", isOn: $model.settings.highHeartRateAlert)
                        Toggle("Tap me when I land a jump", isOn: $model.settings.jumpHaptics)
                    } header: {
                        Text("Alerts")
                    } footer: {
                        Text("Alerts and overboard marks are aids, not safety equipment. PWC Tracker does not call for help. Wear your life jacket and kill-switch lanyard.")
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

                    Section("Apple Watch") {
                        Toggle("Water Lock when a ride starts", isOn: $model.settings.autoWaterLock)
                    }
                }
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .background(OceanBackground())
            .navigationTitle("Garage")
            .navigationDestination(for: String.self) { screen in
                switch screen {
                case "zones": SlowZonesView()
                case "service": ServiceView()
                default: CoursesView()
                }
            }
        }
    }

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
