import GoSkiKit
import SwiftUI

/// Wind and weather on the Ride page, with the wind for the next hours.
@MainActor
struct ConditionsCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    var loader = ConditionsLoader.shared
    /// Only a picture, for What's New.
    var isSample = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch loader.phase {
            case .idle:
                Button("Show wind and weather here", systemImage: "wind") {
                    loader.isOn = true
                    loader.load(using: model.recorder)
                }
                Text("Sends your approximate location, to about 1 km, to Open-Meteo.com each time it updates.").font(.caption).foregroundStyle(.secondary)
            case .loading:
                ProgressView("Checking the weather…")
            case .failed(let message):
                HStack {
                    Text(message).foregroundStyle(.secondary)
                    Spacer()
                    menu
                }
                Button("Try again") { loader.load(using: model.recorder) }
            case .loaded(let conditions, _):
                details(conditions)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassCard()
        .task(id: phase) {
            guard !isSample else { return }
            if AppModel.demoScreen != nil { loader.showDemo() }
            while phase == .active, !Task.isCancelled {
                loader.refresh(using: model.recorder)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    @ViewBuilder private func details(_ c: Conditions) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top) {
                wind(c)
                Spacer(minLength: 12)
                weather(c, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 12) {
                wind(c)
                weather(c, alignment: .leading)
            }
        }
        TimelineView(.everyMinute) { context in
            let hours = c.hourlyWind(from: context.date)
            if hours.count > 1 { WindBars(hours: hours, units: model.settings.units) }
        }
        HStack(alignment: .firstTextBaseline) {
            Text(summary(c)).font(.subheadline)
            Spacer()
            menu
        }
        Text("Updated \(loader.updated.formatted(date: .omitted, time: .shortened)). A rough guide only: check the marine forecast before you launch. [Weather data by Open-Meteo.com](https://open-meteo.com/)")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func wind(_ c: Conditions) -> some View {
        let from = c.windPoint
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let direction = c.windDirection {
                    // Points the way the wind blows; directions are given as where it comes from.
                    Image(systemName: "location.north.fill").font(.title3).foregroundStyle(Style.accent).rotationEffect(.degrees(direction + 180))
                }
                Text(speed(c.windSpeed)).font(.system(.title, design: .rounded, weight: .black)).monospacedDigit()
            }
            Text([c.windGusts.map { "Gusts \(speed($0))" }, from, c.windName].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wind \(speed(c.windSpeed))\(from.map { " from \($0)" } ?? ""), \(c.windName)"
            + (c.windGusts.map { ", gusts \(speed($0))" } ?? ""))
    }

    private func weather(_ c: Conditions, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            HStack(spacing: 6) {
                if let sky = c.skyCode.map({ Sky(code: $0, isDay: c.isDay) }) {
                    Image(systemName: sky.symbol).symbolRenderingMode(.multicolor).accessibilityLabel(sky.name)
                }
                if let air = c.airTemperature { Text(temperature(air)).monospacedDigit() }
            }
            .font(.title3.bold())
            if !loader.placeName.isEmpty { Text(loader.placeName).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            if let uv = c.uvIndex {
                Text("UV \(Int(uv.rounded()))").font(.caption.bold()).foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 2).background(color(uv: uv.rounded()), in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func summary(_ c: Conditions) -> AttributedString {
        var rating = AttributedString(c.rating.rawValue)
        rating.foregroundColor = c.rating.color
        rating.font = .subheadline.bold()
        let rest = [c.waveHeight.map { "Waves \(model.settings.units.heightText($0))" }, c.waterTemperature.map { "Water \(temperature($0))" }]
        return rating + AttributedString(rest.compactMap { $0 }.map { " · \($0)" }.joined())
    }

    private var menu: some View {
        Menu("Weather options", systemImage: "ellipsis.circle") {
            Button("Update now", systemImage: "arrow.clockwise") { loader.load(using: model.recorder) }
            Button("Turn off weather", systemImage: "xmark") { loader.isOn = false }
        }
        .labelStyle(.iconOnly)
    }

    /// The World Health Organization's bands.
    private func color(uv: Double) -> Color {
        switch uv {
        case ..<3: .green
        case ..<6: .yellow
        case ..<8: .orange
        case ..<11: Style.danger
        default: Color(red: 0.8, green: 0.6, blue: 1)
        }
    }

    /// Whole numbers: a forecast isn't any finer.
    private func speed(_ metresPerSecond: Double) -> String {
        let units = model.settings.units
        return "\(Int(units.speed(metresPerSecond).rounded())) \(units.speedLabel)"
    }

    private func temperature(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}

private struct WindBars: View {
    let hours: [Conditions.WindHour]
    let units: UnitSystem
    private let height = 44.0

    var body: some View {
        // So that a light breeze doesn't look like a gale.
        let top = max(6, hours.map(\.speed).max() ?? 0)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(hours) { hour in
                let speed = Int(units.speed(hour.speed).rounded())
                let clock = Calendar.current.component(.hour, from: hour.time)
                VStack(spacing: 4) {
                    Text("\(speed)").font(.caption.bold().monospacedDigit())
                    RoundedRectangle(cornerRadius: 4).fill(Conditions.rating(wind: hour.speed) == .good ? Style.accent : Conditions.rating(wind: hour.speed).color)
                        .frame(height: max(4, height * hour.speed / top))
                    Text(String(format: "%02d", clock)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(hour.time.formatted(date: .omitted, time: .shortened)), wind \(speed) \(units.speedLabel)")
            }
        }
        // Seven columns have no room for more.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private extension Conditions.Rating {
    var color: Color { self == .good ? .green : self == .caution ? .yellow : Style.danger }
}

/// A picture and a word for a WMO weather code.
private struct Sky {
    let symbol: String
    let name: String

    init(code: Int, isDay: Bool) {
        let look: (String, String) = switch code {
        case 0: (isDay ? "sun.max.fill" : "moon.stars.fill", "Clear")
        case 1, 2: (isDay ? "cloud.sun.fill" : "cloud.moon.fill", "Partly cloudy")
        case 45, 48: ("cloud.fog.fill", "Fog")
        case 51...57: ("cloud.drizzle.fill", "Drizzle")
        case 61...67, 80...82: ("cloud.rain.fill", "Rain")
        case 71...77, 85, 86: ("cloud.snow.fill", "Snow")
        case 95...99: ("cloud.bolt.rain.fill", "Thunderstorm")
        default: ("cloud.fill", "Cloudy")
        }
        (symbol, name) = look
    }
}
