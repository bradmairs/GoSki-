import GoSkiKit
import SwiftUI

extension RideMode {
    var icon: String {
        switch self {
        case .free: "water.waves"
        case .laps: "flag.checkered"
        case .tow: "figure.surfing"
        }
    }
}

/// Ride type, and for lap racing which course.
struct ModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker("Ride type", selection: $model.settings.mode) {
            ForEach(RideMode.allCases, id: \.self) { Text($0.name) }
        }
        #if os(iOS)
        .pickerStyle(.segmented)
        #endif
        if model.settings.mode == .laps, !model.settings.courses.isEmpty {
            Picker("Course", selection: $model.settings.courseID) {
                Text("New course").tag(UUID?.none)
                ForEach(model.settings.courses) { Text($0.name).tag(Optional($0.id)) }
            }
        }
    }
}

/// Live lap or tow numbers.
struct ModeStats: View {
    @Environment(AppModel.self) private var model
    let live: LiveSnapshot
    var isRemote = false

    var body: some View {
        VStack(spacing: 6) {
            switch live.mode {
            case .free: EmptyView()
            case .laps: laps
            case .tow: tow
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var laps: some View {
        Text(live.hasCourse ? "LAP \(live.lapCount + 1)" : "LAP RACING").font(.caption.bold()).foregroundStyle(Style.accent)
        if live.hasCourse {
            big(live.lapElapsed.map(Format.lap) ?? "Cross the line")
            if let delta = live.lapDelta {
                Text(String(format: "%+.1f s", delta))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(delta <= 0 ? .green : Style.danger)
                    .accessibilityLabel(String(format: delta <= 0 ? "%.1f seconds ahead of your best" : "%.1f seconds behind your best", abs(delta)))
            }
            HStack {
                small("LAST", live.lastLap.map(Format.lap) ?? "–")
                small("BEST", live.bestLap.map(Format.lap) ?? "–")
            }
        } else if isRemote {
            Text("Waiting for a start line").font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Ride across where you want the line, then tap.").font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Set start line", systemImage: "flag.checkered") { model.recorder.setStartLine() }.buttonStyle(.borderedProminent).tint(Style.violet)
        }
    }

    @ViewBuilder
    private var tow: some View {
        Text(live.towElapsed == nil ? "RUNS" : "RUN \(live.towCount + 1)").font(.caption.bold()).foregroundStyle(Style.accent)
        big(live.towElapsed.map(Format.duration) ?? "\(live.towCount)")
        if let last = live.lastTow {
            Text("Last: \(Format.duration(last.duration)), avg \(model.settings.units.speedText(last.averageSpeed))")
                .font(.caption.monospacedDigit()).multilineTextAlignment(.center).foregroundStyle(.secondary)
        } else {
            Text("Runs start and stop by themselves.").font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
    }

    private func big(_ text: String) -> some View {
        Text(text).font(.system(.largeTitle, design: .rounded, weight: .black)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
    }

    private func small(_ title: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Lap and tow results in a ride summary.
struct ModeResults: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary

    var body: some View {
        let units = model.settings.units
        if let laps = summary.laps, !laps.isEmpty {
            let best = laps.map(\.duration).min()
            ForEach(Array(laps.enumerated()), id: \.offset) { i, lap in
                LabeledContent {
                    Text(Format.lap(lap.duration)).bold().monospacedDigit().foregroundStyle(lap.duration == best ? Style.accent : .primary)
                } label: {
                    Text("Lap \(i + 1)")
                    Text("max \(units.speedText(lap.topSpeed))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        if let runs = summary.towRuns, !runs.isEmpty {
            ForEach(Array(runs.enumerated()), id: \.offset) { i, run in
                LabeledContent {
                    Text(Format.duration(run.duration)).bold().monospacedDigit()
                } label: {
                    Text("Run \(i + 1)")
                    Text("avg \(units.speedText(run.averageSpeed))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Shown over the speed while in a slow zone; turns red when over its limit.
struct SlowZoneBadge: View {
    @Environment(AppModel.self) private var model
    let live: LiveSnapshot

    var body: some View {
        if let zone = live.slowZone {
            let units = model.settings.units
            let limit = "\(Int(units.speed(zone.limit).rounded())) \(units.speedLabel)"
            // The watch has no room for the name, and the limit must never be cut off.
            #if os(iOS)
            let text = "\(zone.name) · \(limit)"
            #else
            let text = "Limit \(limit)"
            #endif
            Text(text)
                .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(live.isOverZoneLimit ? Style.danger : .gray.opacity(0.5), in: Capsule())
        }
    }
}
