import ActivityKit
import GoSkiKit
import SwiftUI
import WidgetKit

@main
struct GoSkiWidgets: WidgetBundle {
    var body: some Widget { RideActivityWidget() }
}

private let accent = Color(red: 0.0, green: 0.78, blue: 0.85)
private let warning = Color(red: 1.0, green: 0.27, blue: 0.27)

struct RideActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivity.self) { context in
            LockScreenView(units: context.attributes.units, state: context.state, isWatch: context.attributes.isWatch, isStale: context.isStale)
                .activityBackgroundTint(Color(red: 0.01, green: 0.06, blue: 0.14).opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let (units, state) = (context.attributes.units, context.state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Speed(units: units, state: state, isStale: context.isStale, size: 40).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Clock(state: state).font(.title3.bold().monospacedDigit())
                        Text(units.distanceText(state.distance)).font(.headline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) { Notice(state: state, isStale: context.isStale, isWatch: context.attributes.isWatch) }
            } compactLeading: {
                Image(systemName: "water.waves").foregroundStyle(accent)
            } compactTrailing: {
                Text(context.isStale ? "–" : units.speedText(state.speed)).monospacedDigit().foregroundStyle(accent)
            } minimal: {
                Text(context.isStale ? "–" : String(format: "%.0f", units.speed(state.speed))).monospacedDigit().foregroundStyle(accent)
            }
            .keylineTint(accent)
        }
    }
}

private struct LockScreenView: View {
    let units: UnitSystem
    let state: RideActivity.ContentState
    let isWatch: Bool
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Speed(units: units, state: state, isStale: isStale, size: 52)
                Spacer(minLength: 0)
                stat("Time") { Clock(state: state) }
                stat("Distance") { Text(units.distanceText(state.distance)) }
            }
            Notice(state: state, isStale: isStale, isWatch: isWatch)
        }
        .padding(16)
        .foregroundStyle(.white)
        .fontDesign(.rounded)
        // The Lock Screen gives it a fixed height.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func stat(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.7))
            value().font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Speed: View {
    let units: UnitSystem
    let state: RideActivity.ContentState
    let isStale: Bool
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            // An old speed would be a wrong one.
            Text(isStale ? "–" : String(format: "%.0f", units.speed(state.speed)))
                .font(.system(size: size, weight: .black, design: .rounded)).monospacedDigit().contentTransition(.numericText(value: state.speed))
            Text(units.speedLabel).font(.footnote.bold()).foregroundStyle(accent)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Counts by itself between updates.
private struct Clock: View {
    let state: RideActivity.ContentState

    var body: some View {
        if let stopped = state.stoppedAt {
            Text(Format.duration(stopped)).foregroundStyle(.yellow)
        } else {
            Text(timerInterval: state.clockStart...state.clockStart.addingTimeInterval(86400), countsDown: false)
                .multilineTextAlignment(.trailing).frame(maxWidth: 82, alignment: .trailing)
        }
    }
}

/// One line: whatever matters most.
private struct Notice: View {
    let state: RideActivity.ContentState
    let isStale: Bool
    let isWatch: Bool

    var body: some View {
        HStack {
            if state.needsHelp {
                Label("Possible fall, and no answer", systemImage: "sos").foregroundStyle(warning)
            } else if isStale {
                Label(isWatch ? "Waiting for Apple Watch" : "Waiting for an update", systemImage: "clock").foregroundStyle(.yellow)
            } else if state.stoppedAt != nil {
                Label("Paused", systemImage: "pause.fill").foregroundStyle(.yellow)
            } else if state.isFuelTight {
                Label("Turn back: fuel may be tight", systemImage: "fuelpump.fill").foregroundStyle(warning)
            } else {
                Label(isWatch ? "On Apple Watch" : "Recording", systemImage: isWatch ? "applewatch" : "record.circle").foregroundStyle(accent)
            }
            Spacer()
            Label("\(state.fuelFraction.formatted(.percent.precision(.fractionLength(0)))) est.", systemImage: "fuelpump.fill").foregroundStyle(.white.opacity(0.7))
        }
        .font(.footnote.bold())
        .lineLimit(1)
    }
}
