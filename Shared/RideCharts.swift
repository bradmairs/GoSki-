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
    #else
    private let height: CGFloat = 150
    #endif

    private var length: Double { max(1, points.last.map { $0.time.timeIntervalSince(start) } ?? 1) }

    /// Whole-minute marks, about four across.
    private var timeMarks: [Double] {
        let steps: [Double] = [30, 60, 120, 300, 600, 900, 1800, 3600, 7200]
        let step = steps.first { length / $0 <= 4.5 } ?? 14400
        return Array(stride(from: 0, through: length, by: step))
    }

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
        let values = points.compactMap(value)
        let top = max(1, (values.max() ?? 1) * 1.05)
        let bottom = startsAtZero ? 0 : (values.min() ?? 0) * 0.9
        return Chart {
            ForEach(points, id: \.time) { point in
                if let y = value(point) {
                    let x = point.time.timeIntervalSince(start)
                    AreaMark(x: .value("Time", x), yStart: .value("Base", bottom), yEnd: .value("Value", y), series: .value("Segment", point.segment))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", x), y: .value("Value", y), series: .value("Segment", point.segment))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
            if let selection {
                RuleMark(x: .value("Time", selection.time.timeIntervalSince(start))).foregroundStyle(.white.opacity(0.8))
                if let y = value(selection) {
                    PointMark(x: .value("Time", selection.time.timeIntervalSince(start)), y: .value("Value", y)).foregroundStyle(.white)
                }
            }
        }
        .chartXScale(domain: 0...length)
        .chartYScale(domain: bottom...top)
        .chartXAxis {
            AxisMarks(values: timeMarks) { mark in
                AxisGridLine()
                // A label at the very edge would be cut off.
                if showsTime, let seconds = mark.as(Double.self), seconds < length * 0.9 {
                    AxisValueLabel { Text(Format.duration(seconds)) }
                }
            }
        }
        .chartYAxis {
            // Fixed-width labels keep the two plots exactly the same width, so their times line up.
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine()
                if let number = mark.as(Double.self) {
                    AxisValueLabel { Text("\(Int(number))").monospacedDigit().frame(width: 28, alignment: .trailing) }
                }
            }
        }
        .chartXSelection(value: Binding<Double?> {
            selection?.time.timeIntervalSince(start)
        } set: { seconds in
            selection = seconds.flatMap { Analysis.nearest(in: points, to: start.addingTimeInterval($0)) }
        })
        .frame(height: height)
    }
}

/// Key to the map colours, from this ride's slowest speed to its fastest.
struct SpeedLegend: View {
    let track: [TrackPoint]
    let units: UnitSystem

    var body: some View {
        HStack {
            Text("\(Int(units.speed(track.map(\.speed).min() ?? 0).rounded()))")
            LinearGradient(colors: Style.speeds, startPoint: .leading, endPoint: .trailing).frame(height: 6).clipShape(Capsule())
            Text("\(Int(units.speed(track.map(\.speed).max() ?? 0).rounded())) \(units.speedLabel)")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route colours run from blue for slowest to red for fastest")
    }
}
