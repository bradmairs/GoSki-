import Charts
import GoSkiKit
import SwiftUI

/// The newest season, for screenshots.
struct SeasonDemo: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let season = Season.all(model.rides, isSouthern: true).first { SeasonView(season: season) }
    }
}

/// A row for each season, leading to its months.
struct SeasonRows: View {
    @Environment(AppModel.self) private var model
    let rides: [RideSummary]

    var body: some View {
        ForEach(Season.all(rides, isSouthern: Season.isSouthern(region: Locale.current.region?.identifier))) { season in
            NavigationLink {
                SeasonView(season: season)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(season.name).font(.headline)
                    TotalsText(totals: season.totals)
                }
            }
        }
    }
}

private struct TotalsText: View {
    @Environment(AppModel.self) private var model
    let totals: RideTotals

    var body: some View {
        let units = model.settings.units
        Text("\(totals.rides) \(totals.rides == 1 ? "ride" : "rides") · \(Format.duration(totals.duration)) · \(units.distanceText(totals.distance)) · top \(units.speedText(totals.topSpeed))")
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct SeasonView: View {
    @Environment(AppModel.self) private var model
    let season: Season
    @State private var measure = SeasonMeasure.hours

    var body: some View {
        let units = model.settings.units
        List {
            Group {
                Section("Each month") {
                    #if os(iOS)
                    picker.pickerStyle(.segmented)
                    #else
                    // Left out of the screenshot, where it would push the graph off the screen.
                    if AppModel.demoScreen != "season" { picker }
                    #endif
                    MonthChart(months: season.months, measure: measure, units: units).frame(height: height).padding(.vertical, 6)
                }
                Section("Season") {
                    LabeledContent("Rides", value: "\(season.totals.rides)")
                    LabeledContent("Time", value: Format.duration(season.totals.duration))
                    LabeledContent("Distance", value: units.distanceText(season.totals.distance))
                    LabeledContent("Top speed", value: units.speedText(season.totals.topSpeed))
                }
                Section("By month") {
                    ForEach(season.months.reversed().filter { $0.totals.rides > 0 }) { month in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(month.start, format: .dateTime.month(.wide).year()).font(.headline)
                            TotalsText(totals: month.totals)
                        }
                    }
                }
            }
            #if os(iOS)
            .listRowBackground(Color.white.opacity(0.06))
            #endif
        }
        #if os(iOS)
        .scrollContentBackground(.hidden)
        .background(OceanBackground())
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationTitle(season.name)
    }

    private var picker: some View {
        Picker("Show", selection: $measure) { ForEach(SeasonMeasure.allCases, id: \.self) { Text($0.rawValue) } }
    }

    private var height: CGFloat {
        #if os(watchOS)
        90
        #else
        180
        #endif
    }
}

enum SeasonMeasure: String, CaseIterable { case hours = "Hours", distance = "Distance", speed = "Top speed" }

private struct MonthChart: View {
    let months: [Season.Month]
    let measure: SeasonMeasure
    let units: UnitSystem

    private func value(_ month: Season.Month) -> Double {
        switch measure {
        case .hours: month.totals.duration / 3600
        case .distance: units.distance(month.totals.distance)
        case .speed: units.speed(month.totals.topSpeed)
        }
    }

    private func text(_ month: Season.Month) -> String {
        switch measure {
        case .hours: Format.duration(month.totals.duration)
        case .distance: units.distanceText(month.totals.distance)
        case .speed: units.speedText(month.totals.topSpeed)
        }
    }

    private var unit: String {
        switch measure {
        case .hours: "h"
        case .distance: units.distanceLabel
        case .speed: units.speedLabel
        }
    }

    var body: some View {
        Chart(Array(months.enumerated()), id: \.element.id) { index, month in
            BarMark(x: .value("Month", String(index)), y: .value(measure.rawValue, value(month)), width: .ratio(0.7))
                .foregroundStyle(Style.accent)
                .cornerRadius(3)
                .accessibilityLabel(month.start.formatted(.dateTime.month(.wide)))
                .accessibilityValue(text(month))
        }
        .chartXScale(domain: months.indices.map(String.init))
        .chartXAxis {
            AxisMarks { mark in
                AxisValueLabel { Text(months[mark.index].start, format: .dateTime.month(.narrow)) }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine()
                AxisValueLabel { if let number = mark.as(Double.self) { Text("\(number.formatted()) \(unit)").fixedSize() } }
            }
        }
    }
}
