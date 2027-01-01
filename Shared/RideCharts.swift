import Charts
import GoSkiKit
import SwiftUI

/// Speed and heart rate over ride time, stacked on one shared time axis.
/// Picking a moment on either chart marks it on both.
struct RideCharts: View {
    let points: [TrackPoint]
    let start: Date
    let units: UnitSystem
    @Binding var selection: TrackPoint?
    #if os(watchOS)
    private let height: CGFloat = 62
    private let detail = (time: 4, value: 3)
    #else
    private let height: CGFloat = 150
    private let detail = (time: 6, value: 4)
    #endif

    private var length: Double { max(1, points.last.map { $0.time.timeIntervalSince(start) } ?? 1) }

    var body: some View {
        let hasHeartRate = points.contains { $0.heartRate != nil }
        VStack(alignment: .leading, spacing: 6) {
            readout
            title("Speed", units.speedLabel, Style.accent)
            chart(Style.accent, startsAtZero: true, showsTime: !hasHeartRate) { units.speed($0.speed) }
            if hasHeartRate {
                title("Heart rate", "bpm", .pink)
                chart(.pink, startsAtZero: false, showsTime: true) { $0.heartRate }
            } else {
                Text("No heart rate was recorded on this ride.").font(.caption).foregroundStyle(.secondary)
            }
        }
        // Beyond this the labels would leave no room for the graph itself.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var readout: some View {
        HStack {
            if let selection {
                Label(Format.duration(selection.time.timeIntervalSince(start)), systemImage: "clock")
                Spacer()
                Text(units.speedText(selection.speed)).foregroundStyle(Style.accent)
                if let bpm = selection.heartRate {
                    Spacer()
                    Text("\(Int(bpm)) bpm").foregroundStyle(.pink)
                }
            } else {
                Text("Touch a graph to inspect a moment").fontWeight(.regular).foregroundStyle(.secondary)
            }
        }
        .font(.footnote.bold().monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func title(_ name: String, _ unit: String, _ color: Color) -> some View {
        Text("\(name) (\(unit))").font(.caption.bold()).foregroundStyle(color)
    }

    private func chart(_ color: Color, startsAtZero: Bool, showsTime: Bool, value: @escaping (TrackPoint) -> Double?) -> some View {
        let line = Analysis.series(points, since: start, value: value)
        let axis = ChartAxis.covering(line.map(\.value), startsAtZero: startsAtZero, maxIntervals: detail.value)
        let time = ChartAxis.time(length: length, maxMarks: detail.time)
        let fill = LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom)
        return VStack(alignment: .trailing, spacing: 2) {
            Chart {
                ForEach(line, id: \.time) { point in
                    AreaMark(x: .value("Time", point.time), yStart: .value("Base", axis.lower), yEnd: .value("Value", point.value), series: .value("Run", point.run))
                        .foregroundStyle(fill)
                    LineMark(x: .value("Time", point.time), y: .value("Value", point.value), series: .value("Run", point.run))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                if let selection {
                    let x = selection.time.timeIntervalSince(start)
                    RuleMark(x: .value("Time", x)).foregroundStyle(.white.opacity(0.8))
                    if let y = value(selection) { PointMark(x: .value("Time", x), y: .value("Value", y)).foregroundStyle(.white) }
                }
            }
            .chartXScale(domain: 0...length)
            .chartYScale(domain: axis.lower...axis.upper)
            .chartXAxis {
                AxisMarks(values: time.marks) { mark in
                    AxisGridLine()
                    if showsTime, let seconds = mark.as(Double.self) {
                        AxisValueLabel { Text("\(Int(seconds / time.secondsPerUnit))").monospacedDigit().lineLimit(1).fixedSize() }
                    }
                }
            }
            .chartYAxis {
                // The same width on every label keeps the two plots exactly as wide as each other, so their times line up.
                AxisMarks(position: .leading, values: axis.marks) { mark in
                    AxisGridLine()
                    if let number = mark.as(Double.self) {
                        AxisValueLabel { AxisNumber(value: Int(number)) }
                    }
                }
            }
            .chartXSelection(value: Binding<Double?> {
                selection?.time.timeIntervalSince(start)
            } set: { seconds in
                selection = seconds.flatMap { Analysis.nearest(in: points, to: start.addingTimeInterval($0)) }
            })
            .frame(height: height)
            // Half the top label sits above the plot.
            .padding(.top, 5)
            if showsTime { Text("Time (\(time.unit))").font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

/// A graph label with room for three digits at any text size, never wrapped.
private struct AxisNumber: View {
    let value: Int

    var body: some View {
        ZStack(alignment: .trailing) {
            Text("000").hidden()
            Text("\(value)")
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

/// Key to the map colours, from this ride's slowest speed to its fastest.
struct SpeedLegend: View {
    let ride: Ride
    let units: UnitSystem

    var body: some View {
        HStack {
            Text("\(Int(units.speed(ride.track.map(\.speed).min() ?? 0).rounded()))")
            LinearGradient(colors: Style.speeds, startPoint: .leading, endPoint: .trailing).frame(height: 6).clipShape(Capsule())
            Text("\(Int(units.speed(ride.summary.topSpeed).rounded())) \(units.speedLabel)")
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route colours run from blue for slowest to red for fastest")
    }
}
