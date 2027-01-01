import Charts
import GoSkiKit
import SwiftUI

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

    var body: some View {
        let units = model.settings.units
        List {
            Group {
                Section("Hours each month") {
                    MonthChart(months: season.months).frame(height: height).padding(.vertical, 6)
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

    private var height: CGFloat {
        #if os(watchOS)
        90
        #else
        180
        #endif
    }
}

private struct MonthChart: View {
    let months: [Season.Month]

    var body: some View {
        Chart(Array(months.enumerated()), id: \.element.id) { index, month in
            // A bar mark has no width to be a share of on a scale of numbers.
            RectangleMark(xStart: .value("Month", Double(index) + 0.15), xEnd: .value("Month", Double(index) + 0.85),
                          yStart: .value("Hours", 0), yEnd: .value("Hours", month.totals.duration / 3600))
                .foregroundStyle(Style.accent)
                .cornerRadius(3)
                .accessibilityLabel(month.start.formatted(.dateTime.month(.wide)))
                .accessibilityValue(Format.duration(month.totals.duration))
        }
        .chartXScale(domain: 0...12)
        .chartXAxis {
            AxisMarks(values: months.indices.map { Double($0) + 0.5 }) { mark in
                AxisValueLabel(anchor: .top) { Text(months[mark.index].start, format: .dateTime.month(.narrow)) }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine()
                AxisValueLabel { if let hours = mark.as(Double.self) { Text("\(hours.formatted()) h") } }
            }
        }
    }
}
