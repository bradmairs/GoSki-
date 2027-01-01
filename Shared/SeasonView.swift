import Charts
import GoSkiKit
import SwiftUI

/// Hours, distance and top speed by month.
struct SeasonView: View {
    private enum Measure: String, CaseIterable { case hours = "Hours", distance = "Distance", speed = "Top speed" }

    @Environment(AppModel.self) private var model
    @State var ski: UUID?
    @State private var year: Date?
    @State private var measure = Measure.hours

    var body: some View {
        let seasons = Season.all(model.rides(on: ski))
        List {
            Group {
                SkiFilterPicker(ski: $ski)
                if let season = seasons.first(where: { $0.id == year }) ?? seasons.first {
                    if seasons.count > 1 {
                        Picker("Year", selection: Binding { season.id } set: { year = $0 }) {
                            ForEach(seasons) { Text($0.id, format: .dateTime.year()).tag($0.id) }
                        }
                    }
                    Section {
                        #if os(iOS)
                        Picker("Show", selection: $measure) { ForEach(Measure.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                        #else
                        // Left out of the screenshot, where it would push the graph off the screen.
                        if AppModel.demoScreen != "season" {
                            Picker("Show", selection: $measure) { ForEach(Measure.allCases, id: \.self) { Text($0.rawValue) } }
                        }
                        #endif
                        chart(season)
                    }
                    Section { figures(season.total) } header: { Text("All of \(season.id, format: .dateTime.year())") }
                    ForEach(season.months.reversed().filter { $0.rideCount > 0 }) { month in
                        Section { figures(month) } header: { Text(month.start, format: .dateTime.month(.wide)) }
                    }
                }
            }
            .themedRow()
        }
        .themedList()
        .overlay {
            if seasons.isEmpty { ContentUnavailableView("No rides yet", systemImage: "calendar") }
        }
        .navigationTitle("Season totals")
    }

    @ViewBuilder
    private func figures(_ totals: RideTotals) -> some View {
        let units = model.settings.units
        LabeledContent("Rides", value: "\(totals.rideCount)")
        LabeledContent("Time", value: Format.duration(totals.duration))
        LabeledContent("Distance", value: units.distanceText(totals.distance))
        LabeledContent("Top speed", value: units.speedText(totals.topSpeed))
    }

    private func chart(_ season: Season) -> some View {
        let units = model.settings.units
        let unit = switch measure {
        case .hours: "hours"
        case .distance: units.distanceLabel
        case .speed: units.speedLabel
        }
        func value(_ month: RideTotals) -> Double {
            switch measure {
            case .hours: month.duration / 3600
            case .distance: units.distance(month.distance)
            case .speed: units.speed(month.topSpeed)
            }
        }
        // By number, not by date: bars on a date axis would be as uneven as the months are.
        return VStack(alignment: .leading, spacing: 6) {
            Text(unit).font(.caption).foregroundStyle(.secondary)
            Chart(Array(season.months.enumerated()), id: \.offset) { index, month in
                // With explicit edges: a bar on a number axis has no width of its own.
                RectangleMark(xStart: .value("Month", Double(index) - 0.33), xEnd: .value("Month", Double(index) + 0.33),
                              yStart: .value("None", 0), yEnd: .value(measure.rawValue, value(month)))
                    .foregroundStyle(Style.accent)
                    .cornerRadius(3)
                    .accessibilityLabel(month.start.formatted(.dateTime.month(.wide)))
                    .accessibilityValue("\(value(month).formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
            }
            .chartXScale(domain: -0.5...11.5)
            .chartXAxis {
                AxisMarks(values: Array(0..<12)) { mark in
                    AxisValueLabel(anchor: .top) {
                        if let index = mark.as(Int.self), season.months.indices.contains(index) {
                            Text(season.months[index].start, format: .dateTime.month(.narrow)).font(.caption2).fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine()
                    AxisValueLabel { if let number = mark.as(Double.self) { Text(number, format: .number).font(.caption2).fixedSize() } }
                }
            }
            .frame(height: height)
        }
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    #if os(watchOS)
    private let height: CGFloat = 90
    #else
    private let height: CGFloat = 190
    #endif
}
