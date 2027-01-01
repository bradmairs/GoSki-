import Charts
import GoSkiKit
import MapKit
import SwiftUI

/// This ride against another over the water they share.
struct CompareView: View {
    private struct Result {
        var comparison: RideComparison
        var samples: [RideComparison.Sample]
        var sections: [(verdict: RideComparison.Verdict, points: [CLLocationCoordinate2D])]
        var area: MKMapRect
    }

    @Environment(AppModel.self) private var model
    let ride: Ride
    @State private var otherID: UUID?
    @State private var result: Result?
    @State private var isWorking = true
    @State private var selection: RideComparison.Sample?

    /// Rides looked through for the one with the most water in common.
    private static let searched = 8

    private var others: [RideSummary] { model.rides.filter { $0.id != ride.id } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if others.isEmpty {
                    ContentUnavailableView("Only one ride so far", systemImage: "arrow.left.arrow.right", description: Text("Once there's another, you can compare them here."))
                } else {
                    // At large text sizes the two don't fit side by side.
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text("Against").font(.headline).fixedSize()
                            Spacer()
                            rivalPicker
                        }
                        VStack(alignment: .leading) {
                            Text("Against").font(.headline)
                            rivalPicker
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding().glassCard()
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    if isWorking {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    } else if let result, result.comparison.isSameRoute {
                        route(result)
                    } else {
                        Text("These rides didn't go the same way over the same water, so only their totals are compared.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let other = others.first(where: { $0.id == otherID }) { totals(other) }
                }
            }
            .padding()
        }
        .background(OceanBackground())
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: otherID) { await compare() }
    }

    private var rivalPicker: some View {
        Picker("Against", selection: $otherID) {
            if otherID == nil { Text("Searching…").tag(UUID?.none) }
            ForEach(others) { Text(name($0)).tag(Optional($0.id)) }
        }
        // Or it keeps the width of its first text and wraps the next. A date is never too long.
        .fixedSize()
    }

    /// Not the title: that can be any length, and half of them are "Morning ride".
    private func name(_ ride: RideSummary) -> String { ride.start.formatted(.dateTime.day().month().hour().minute()) }

    private func compare() async {
        guard !others.isEmpty else { return }
        isWorking = true
        selection = nil
        guard let otherID else {
            // Starts with the best match among recent rides. Setting it runs this again for that one.
            var best: (id: UUID, shared: Double)?
            for id in others.prefix(Self.searched).map(\.id) {
                guard !Task.isCancelled, let other = await model.loadRide(id) else { continue }
                let ride = ride
                let shared = await Task.detached { RideComparison(ride, with: other).sharedDistance }.value
                if shared > best?.shared ?? -1 { best = (id, shared) }
            }
            if !Task.isCancelled { self.otherID = best?.id ?? others[0].id }
            return
        }
        guard let other = await model.loadRide(otherID) else {
            result = nil
            isWorking = false
            return
        }
        let ride = ride
        let found = await Task.detached { () -> Result in
            let comparison = RideComparison(ride, with: other)
            return Result(comparison: comparison, samples: comparison.thinned(limit: 400),
                          sections: comparison.sections().map { ($0.verdict, $0.points.map(\.location)) },
                          area: RouteLayers(ride: ride, maxPoints: 1500).area)
        }.value
        guard !Task.isCancelled else { return }
        result = found
        isWorking = false
        if AppModel.demoScreen == "compare" { selection = found.samples.dropFirst(found.samples.count / 3).first }
    }

    // MARK: Shared route

    private func color(_ verdict: RideComparison.Verdict) -> Color {
        switch verdict {
        case .faster: .green
        case .same: .white
        case .slower: .orange
        }
    }

    @ViewBuilder
    private func route(_ result: Result) -> some View {
        let units = model.settings.units
        let comparison = result.comparison
        let gap = comparison.time - comparison.otherTime
        VStack(alignment: .leading, spacing: 4) {
            Text(abs(gap) < 1 ? "Neck and neck" : "\(seconds(abs(gap))) \(gap < 0 ? "quicker" : "slower")")
                .font(.title.weight(.black)).foregroundStyle(abs(gap) < 1 ? .white : color(gap < 0 ? .faster : .slower))
            Text("This ride over the \(units.distanceText(comparison.sharedDistance)) where both went the same way. Faster for \(units.distanceText(comparison.fasterDistance)) of it.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        Map(initialPosition: .rect(result.area)) {
            ForEach(Array(result.sections.enumerated()), id: \.offset) { _, section in
                MapPolyline(coordinates: section.points).stroke(color(section.verdict), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if let selection {
                Annotation("", coordinate: selection.coordinate.location) {
                    Circle().fill(.white).frame(width: 16, height: 16).overlay(Circle().stroke(.black, lineWidth: 2))
                }
            }
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        HStack(spacing: 14) {
            ForEach([(RideComparison.Verdict.faster, "Faster"), (.same, "Same"), (.slower, "Slower")], id: \.1) { verdict, label in
                HStack(spacing: 5) {
                    Circle().fill(color(verdict)).frame(width: 9, height: 9)
                    Text(label)
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        graph(result).padding().glassCard()
    }

    private func seconds(_ time: TimeInterval) -> String { time < 60 ? String(format: "%.0f s", time) : Format.duration(time) }

    private func graph(_ result: Result) -> some View {
        let units = model.settings.units
        let samples = result.samples
        let axis = ChartAxis.covering(samples.flatMap { [units.speed($0.speed), units.speed($0.otherSpeed)] }, startsAtZero: true, maxIntervals: 4)
        return VStack(alignment: .leading, spacing: 8) {
            if let selection {
                HStack {
                    Text("This ride \(units.speedText(selection.speed))").foregroundStyle(Style.accent)
                    Spacer()
                    Text("Other \(units.speedText(selection.otherSpeed))").foregroundStyle(.orange)
                }
                .font(.footnote.bold().monospacedDigit())
            } else {
                Text("Touch the graph to see where on the map").font(.footnote).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(samples) { sample in
                    LineMark(x: .value("Distance", units.distance(sample.distance)), y: .value("Speed", units.speed(sample.otherSpeed)), series: .value("Ride", "b\(sample.stretch)"))
                        .foregroundStyle(.orange.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                ForEach(samples) { sample in
                    LineMark(x: .value("Distance", units.distance(sample.distance)), y: .value("Speed", units.speed(sample.speed)), series: .value("Ride", "a\(sample.stretch)"))
                        .foregroundStyle(Style.accent).lineStyle(StrokeStyle(lineWidth: 2))
                }
                if let selection { RuleMark(x: .value("Distance", units.distance(selection.distance))).foregroundStyle(.white.opacity(0.8)) }
            }
            .chartXScale(domain: 0...max(0.01, units.distance(result.comparison.sharedDistance)))
            .chartYScale(domain: axis.lower...axis.upper)
            .chartYAxis {
                AxisMarks(position: .leading, values: axis.marks) { mark in
                    AxisGridLine()
                    AxisValueLabel { if let number = mark.as(Double.self) { Text("\(Int(number))").monospacedDigit().fixedSize() } }
                }
            }
            .chartXSelection(value: Binding<Double?> {
                selection.map { units.distance($0.distance) }
            } set: { place in
                selection = place.flatMap { place in samples.min { abs(units.distance($0.distance) - place) < abs(units.distance($1.distance) - place) } }
            })
            .frame(height: 190)
            .accessibilityLabel("Speed of both rides along the shared route")
            Text("Shared route (\(units.distanceLabel)), speed in \(units.speedLabel)").font(.caption2).foregroundStyle(.secondary)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: Totals

    private func totals(_ other: RideSummary) -> some View {
        let units = model.settings.units
        let mine = ride.summary
        return Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Whole ride").gridColumnAlignment(.leading)
                Text("This ride")
                Text("Other")
            }
            .font(.caption.bold()).foregroundStyle(.secondary)
            line("Max speed", mine.topSpeed, other.topSpeed) { units.speedText($0) }
            line("Avg speed", mine.averageMovingSpeed, other.averageMovingSpeed) { units.speedText($0) }
            line("Best 10 s", mine.bestTenSeconds, other.bestTenSeconds) { units.speedText($0) }
            line("Distance", mine.distance, other.distance) { units.distanceText($0) }
            line("Ride time", mine.activeDuration, other.activeDuration) { Format.duration($0) }
            line("Jumps", Double(mine.jumps.count), Double(other.jumps.count)) { "\(Int($0))" }
            line("Turns", Double(mine.turns.count), Double(other.turns.count)) { "\(Int($0))" }
        }
        .font(.subheadline.monospacedDigit())
        .padding().glassCard()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func line(_ title: String, _ mine: Double, _ other: Double, text: (Double) -> String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(text(mine)).fontWeight(mine > other ? .bold : .regular).foregroundStyle(mine > other ? Style.accent : .primary)
            Text(text(other)).fontWeight(other > mine ? .bold : .regular)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}
