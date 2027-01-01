import GoSkiKit
import SwiftUI

/// The ski's details, so fuel estimates can be set up without the phone.
struct SkiView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let units = model.settings.units
        Form {
            TextField("Name", text: $model.settings.craft.name)
            stepper("Tank", "L", $model.settings.craft.tankCapacity, in: 5...150, step: 1)
            stepper("Burn at idle", "L/h", $model.settings.craft.idleBurn, in: 0...20, step: 0.5)
            stepper("Burn flat out", "L/h", $model.settings.craft.fullBurn, in: 5...150, step: 1)
            stepper("Top speed", units.speedLabel, Binding {
                units.speed(model.settings.craft.maxSpeed).rounded()
            } set: {
                model.settings.craft.maxSpeed = units.metresPerSecond(fromSpeed: $0)
            }, in: 10...150, step: 1)
        }
        .navigationTitle("My ski")
    }

    private func stepper(_ title: String, _ unit: String, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        Stepper(value: value, in: range, step: step) {
            VStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1)))) \(unit)").font(.headline)
            }
        }
    }
}

struct RecordsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let units = model.settings.units
        let bests = PersonalBests(model.rides, units: units)
        List {
            if bests.rideCount > 0 {
                LabeledContent("Rides", value: "\(bests.rideCount)")
                LabeledContent("Total", value: units.distanceText(bests.totalDistance))
                if let ride = bests.topSpeed { LabeledContent("Max speed", value: units.speedText(ride.topSpeed)) }
                if let ride = bests.bestTenSeconds { LabeledContent("Best 10 s", value: units.speedText(ride.bestTenSeconds)) }
                ForEach(bests.bestLaunches, id: \.target) { best in
                    LabeledContent("0–\(Int(units.speed(best.target).rounded())) \(units.speedLabel)", value: String(format: "%.1f s", best.launch.duration))
                }
                if let ride = bests.longestRide { LabeledContent("Longest", value: units.distanceText(ride.distance)) }
                if let jump = bests.longestJump?.longestJump { LabeledContent("Best air", value: String(format: "%.1f s", jump.airtime)) }
                if let turn = bests.hardestTurn?.hardestTurn { LabeledContent("Hardest turn", value: String(format: "%.1f g", turn.peakLateralG)) }
            }
        }
        .overlay {
            if bests.rideCount == 0 { ContentUnavailableView("No records yet", systemImage: "trophy") }
        }
        .navigationTitle("Records")
    }
}

struct ConditionsView: View {
    @Environment(AppModel.self) private var model
    @State private var loader = ConditionsLoader()

    var body: some View {
        let units = model.settings.units
        List {
            switch loader.phase {
            case .idle:
                Button("Check now", systemImage: "wind") { loader.load(using: model.recorder) }
            case .loading:
                ProgressView()
            case .failed(let message):
                Text(message)
                Button("Try again") { loader.load(using: model.recorder) }
            case .loaded(let c, let sunset):
                Text(c.rating.rawValue).font(.headline).foregroundStyle(c.rating == .good ? .green : c.rating == .caution ? .yellow : Style.danger)
                LabeledContent("Wind \(c.windDirection.map(Angle.compassPoint) ?? "")", value: units.speedText(c.windSpeed))
                if let gusts = c.windGusts { LabeledContent("Gusts", value: units.speedText(gusts)) }
                if let waves = c.waveHeight { LabeledContent("Waves", value: units.heightText(waves)) }
                if let sunset { LabeledContent("Sunset", value: sunset.formatted(date: .omitted, time: .shortened)) }
                Text("A rough guide only. Weather data by Open-Meteo.com").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Wind & waves")
    }
}
