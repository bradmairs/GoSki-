import GoSkiKit
import SwiftUI

struct ConditionsCard: View {
    @Environment(AppModel.self) private var model
    @State private var loader = ConditionsLoader()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch loader.phase {
            case .idle:
                Button("Check wind and waves", systemImage: "wind") { loader.load(using: model.recorder) }
            case .loading:
                ProgressView("Checking conditions…")
            case .failed(let message):
                Text(message).foregroundStyle(.secondary)
                Button("Try again") { loader.load(using: model.recorder) }
            case .loaded(let conditions, let sunset):
                details(conditions, sunset: sunset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassCard()
    }

    @ViewBuilder
    private func details(_ c: Conditions, sunset: Date?) -> some View {
        let units = model.settings.units
        HStack {
            Text(c.rating.rawValue).font(.headline)
                .foregroundStyle(c.rating == .good ? .green : c.rating == .caution ? .yellow : Style.danger)
            Spacer()
            Button("Refresh", systemImage: "arrow.clockwise") { loader.load(using: model.recorder) }.labelStyle(.iconOnly)
        }
        LazyVGrid(columns: tileColumns, spacing: 10) {
            Tile(title: "Wind \(c.windDirection.map(Angle.compassPoint) ?? "")", value: units.speedText(c.windSpeed))
            if let gusts = c.windGusts { Tile(title: "Gusts", value: units.speedText(gusts)) }
            if let waves = c.waveHeight { Tile(title: "Waves", value: units.heightText(waves)) }
            if let water = c.waterTemperature { Tile(title: "Water", value: temperature(water)) }
            if let air = c.airTemperature { Tile(title: "Air", value: temperature(air)) }
            if let sunset { Tile(title: "Sunset", value: sunset.formatted(date: .omitted, time: .shortened)) }
        }
        Text("A rough guide only. Check the marine forecast before you launch. [Weather data by Open-Meteo.com](https://open-meteo.com/)")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func temperature(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}
