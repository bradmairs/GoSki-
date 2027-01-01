import GoSkiKit
import SwiftUI
import WidgetKit

enum GlanceStore {
    static let group = "group.com.bradmairs.pwctracker"
    static let startURL = URL(string: "pwctracker://start")!

    static func load() -> RideGlance {
        UserDefaults(suiteName: group)?.data(forKey: "glance").flatMap { try? RideStore.decoder().decode(RideGlance.self, from: $0) } ?? RideGlance()
    }

    static func save(_ glance: RideGlance) {
        if let data = try? RideStore.encoder().encode(glance) { UserDefaults(suiteName: group)?.set(data, forKey: "glance") }
    }
}

/// A button on the watch face that starts a ride.
struct StartComplication: View {
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryCorner:
            Image(systemName: "water.waves").font(.title2.bold()).widgetLabel("Start ride")
        case .accessoryInline:
            Label("Start ride", systemImage: "water.waves")
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "water.waves").font(.headline)
                    Text("START").font(.system(size: 11, weight: .black, design: .rounded))
                }
                .widgetAccentable()
            }
            .clipShape(Circle())
            .accessibilityLabel("Start ride")
        }
    }
}

/// The ride under way, or the last one.
struct RideComplication: View {
    let glance: RideGlance
    let family: WidgetFamily

    private func speed(_ value: Double) -> String { "\(Int(glance.units.speed(value).rounded()))" }

    var body: some View {
        switch family {
        case .accessoryInline:
            if let riding = glance.riding {
                Text("Riding \(clock(riding))")
            } else {
                Text(glance.last.map { "Last ride \(speed($0.topSpeed)) \(glance.units.speedLabel)" } ?? "Ready to ride")
            }
        case .accessoryRectangular: rectangle
        case .accessoryCorner:
            Image(systemName: "gauge.with.needle").font(.title3.bold()).widgetLabel { corner }
        default: circle
        }
    }

    private var corner: Text {
        if let riding = glance.riding { return clock(riding) }
        return Text(glance.last.map { "Top \(speed($0.topSpeed)) \(glance.units.speedLabel)" } ?? "Ready to ride")
    }

    private func clock(_ riding: RideGlance.Riding) -> Text {
        riding.isPaused ? Text("paused \(Format.duration(riding.elapsed))") : Text(riding.clockStart, style: .timer)
    }

    private var circle: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -1) {
                Text(glance.riding == nil ? "LAST" : "MAX").font(.system(size: 9, weight: .bold, design: .rounded))
                Text((glance.riding?.topSpeed ?? glance.last?.topSpeed).map(speed) ?? "–")
                    .font(.system(size: 20, weight: .black, design: .rounded)).minimumScaleFactor(0.6).widgetAccentable()
                Text(glance.units.speedLabel).font(.system(size: 9, weight: .semibold, design: .rounded))
            }
            .lineLimit(1)
        }
        .clipShape(Circle())
        .accessibilityElement(children: .combine)
    }

    private var rectangle: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(glance.riding.map { $0.isPaused ? "Ride paused" : "Riding" } ?? "PWC Tracker", systemImage: "water.waves")
                .font(.headline).widgetAccentable()
            if let riding = glance.riding {
                clock(riding).font(.title3.weight(.heavy).monospacedDigit())
                // As of the last redraw, so it says when.
                Text("Max \(glance.units.speedText(riding.topSpeed)) at \(riding.updated.formatted(date: .omitted, time: .shortened))").font(.caption2)
            } else if let last = glance.last {
                Text("Top \(glance.units.speedText(last.topSpeed))").font(.body.bold())
                Text("\(glance.units.distanceText(last.distance)), \(last.date.formatted(.dateTime.day().month()))").font(.caption2)
            } else {
                Text("Ready to ride")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
