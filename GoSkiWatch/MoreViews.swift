import GoSkiKit
import SwiftUI

struct RecordsView: View {
    @Environment(AppModel.self) private var model
    @State private var skiID: UUID?

    var body: some View {
        let units = model.settings.units
        let rides = model.rides(on: skiID, in: model.rides + model.pastRides)
        let bests = PersonalBests(rides, units: units)
        List {
            SkiFilter(skiID: $skiID)
            if bests.rideCount > 0 {
                LabeledContent("Rides", value: "\(bests.rideCount)")
                LabeledContent("Total", value: units.distanceText(bests.totalDistance))
                if !model.pro.isPro {
                    ProRow(feature: .bests)
                    ProRow(feature: .seasons)
                }
            }
            if bests.rideCount > 0, model.pro.isPro {
                if let ride = bests.topSpeed { LabeledContent("Max speed", value: units.speedText(ride.topSpeed)) }
                if let ride = bests.bestTenSeconds { LabeledContent("Best 10 s", value: units.speedText(ride.bestTenSeconds)) }
                ForEach(bests.bestLaunches, id: \.target) { best in
                    LabeledContent("0–\(Int(units.speed(best.target).rounded())) \(units.speedLabel)", value: String(format: "%.1f s", best.launch.duration))
                }
                if let ride = bests.longestRide { LabeledContent("Longest", value: units.distanceText(ride.distance)) }
                if let jump = bests.longestJump?.longestJump { LabeledContent("Best air", value: String(format: "%.1f s", jump.airtime)) }
                if let turn = bests.hardestTurn?.hardestTurn { LabeledContent("Hardest turn", value: String(format: "%.1f g", turn.peakLateralG)) }
                Section("Seasons") { SeasonRows(rides: rides) }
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
