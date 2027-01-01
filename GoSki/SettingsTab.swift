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
                    Section {
                        TextField("Name", text: $model.settings.craft.name)
                        number("Tank (L)", $model.settings.craft.tankCapacity)
                        number("Burn at idle (L/h)", $model.settings.craft.idleBurn)
                        number("Burn flat out (L/h)", $model.settings.craft.fullBurn)
                        number("Top speed (\(units.speedLabel))", Binding {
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
        }
    }

    private func number(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            TextField(title, value: Binding { value.wrappedValue } set: { value.wrappedValue = max(0, $0) },
                      format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder
    private func limit(_ title: String, _ label: String, _ value: Binding<Double?>, initial: Double,
                       to display: @escaping (Double) -> Double, from parse: @escaping (Double) -> Double) -> some View {
        Toggle(title, isOn: Binding { value.wrappedValue != nil } set: { value.wrappedValue = $0 ? parse(initial) : nil })
        if let current = value.wrappedValue {
            let shown = Int(display(current).rounded())
            Stepper("\(shown) \(label)", value: Binding { shown } set: { value.wrappedValue = parse(Double($0)) }, in: 1...100)
        }
    }
}
