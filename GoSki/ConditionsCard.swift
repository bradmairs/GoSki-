import CoreLocation
import GoSkiKit
import SwiftUI

/// Fetched only when asked, because it sends an approximate location to Open-Meteo.
struct ConditionsCard: View {
    private enum Phase { case idle, loading, loaded(Conditions, Date?), failed(String) }

    @Environment(AppModel.self) private var model
    @State private var phase = Phase.idle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch phase {
            case .idle:
                Button("Check wind and waves", systemImage: "wind") { load() }
            case .loading:
                ProgressView("Checking conditions…")
            case .failed(let message):
                Text(message).foregroundStyle(.secondary)
                Button("Try again") { load() }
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
            Button("Refresh", systemImage: "arrow.clockwise") { load() }.labelStyle(.iconOnly)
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

    private func load() {
        phase = .loading
        model.recorder.requestLocationPermission()
        Task {
            do {
                let place = try await currentPlace()
                let urls = Conditions.urls(near: place)
                async let marine = try? URLSession.shared.data(from: urls.marine).0
                let weather = try await URLSession.shared.data(from: urls.weather).0
                phase = .loaded(try Conditions(weather: weather, marine: await marine), Sun.nextSunset(after: .now, at: place))
            } catch is LocationError {
                phase = .failed("GoSki needs your location to look up local conditions.")
            } catch {
                phase = .failed("Couldn't load conditions.")
            }
        }
    }

    private struct LocationError: Error {}

    private func currentPlace() async throws -> Coordinate {
        try await withThrowingTaskGroup(of: Coordinate.self) { group in
            group.addTask {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if let c = update.location?.coordinate { return Coordinate(latitude: c.latitude, longitude: c.longitude) }
                }
                throw LocationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                throw LocationError()
            }
            defer { group.cancelAll() }
            guard let place = try await group.next() else { throw LocationError() }
            return place
        }
    }
}
