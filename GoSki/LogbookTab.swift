import Charts
import GoSkiKit
import SwiftUI

struct LogbookTab: View {
    @Environment(AppModel.self) private var model
    @State private var path = AppModel.demoScreen == "detail" ? AppModel.shared.rides.prefix(1).map(\.id) : []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(model.rides) { ride in
                    NavigationLink(value: ride.id) { RideRow(ride: ride) }
                        .listRowBackground(Color.white.opacity(0.06))
                }
                .onDelete { offsets in offsets.map { model.rides[$0].id }.forEach(model.delete) }
            }
            .overlay {
                if model.rides.isEmpty {
                    ContentUnavailableView("No rides yet", systemImage: "water.waves", description: Text("Rides from your Apple Watch and this iPhone show up here."))
                }
            }
            .scrollContentBackground(.hidden)
            .background(OceanBackground())
            .navigationTitle("Logbook")
            .navigationDestination(for: UUID.self) { RideDetailView(id: $0) }
        }
    }
}

private struct RideRow: View {
    @Environment(AppModel.self) private var model
    let ride: RideSummary

    var body: some View {
        let units = model.settings.units
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(ride.title).font(.headline)
                Spacer()
                Image(systemName: ride.source == .watch ? "applewatch" : "iphone").foregroundStyle(.secondary)
                    .accessibilityLabel(ride.source == .watch ? "Recorded on Apple Watch" : "Recorded on iPhone")
            }
            Text(ride.start, format: .dateTime.weekday().day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Label(units.distanceText(ride.distance), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                Label(units.speedText(ride.topSpeed), systemImage: "gauge.with.needle")
                if !ride.jumps.isEmpty { Label("\(ride.jumps.count)", systemImage: "arrow.up").accessibilityLabel("\(ride.jumps.count) jumps") }
            }
            .font(.subheadline)
        }
    }
}

struct RideDetailView: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    @State private var ride: Ride?
    @State private var chart: [TrackPoint] = []
    @State private var runs: [SpeedRun] = []
    @State private var gpx: URL?
    @State private var failed = false
    @State private var isEditing = false

    var body: some View {
        ScrollView {
            if let ride {
                content(ride)
            } else if failed {
                ContentUnavailableView("This ride couldn't be opened", systemImage: "exclamationmark.triangle")
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .frame(maxWidth: .infinity)
        .background(OceanBackground())
        .navigationTitle(ride?.summary.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let ride {
                ToolbarItemGroup {
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                    Menu("Share", systemImage: "square.and.arrow.up") {
                        ShareCardLink(ride: ride, units: model.settings.units)
                        if let gpx { ShareLink("GPX file", item: gpx) }
                    }
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            if let ride {
                EditRideView(ride: ride) {
                    self.ride = $0
                    model.update($0)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let loaded = await model.loadRide(id) else {
            failed = true
            return
        }
        let result = await Task.detached { () -> ([TrackPoint], [SpeedRun], URL?) in
            let runs = Analysis.speedRuns(loaded.track, threshold: max(8, loaded.summary.topSpeed * 0.7))
            let day = loaded.summary.start.formatted(.iso8601.year().month().day())
            let url = FileManager.default.temporaryDirectory.appending(path: "GoSki-\(day)-\(loaded.id.uuidString.prefix(4)).gpx")
            let written = (try? GPX.export(loaded).write(to: url, atomically: true, encoding: .utf8)) != nil
            return (Analysis.thinned(loaded.track, limit: 400), Array(runs.prefix(5)), written ? url : nil)
        }.value
        (chart, runs, gpx) = result
        ride = loaded
    }

    private func content(_ ride: Ride) -> some View {
        let units = model.settings.units
        let summary = ride.summary
        return VStack(alignment: .leading, spacing: 20) {
            if !ride.track.isEmpty {
                RouteMap(ride: ride, maxPoints: 1500)
                    .frame(height: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                SpeedLegend(top: ride.track.map(\.speed).max() ?? 0, units: units)
            }
            if !summary.notes.isEmpty { Text(summary.notes) }
            SummaryTiles(summary: summary)

            if chart.count > 1 {
                section("Speed (\(units.speedLabel))") {
                    TrackChart(points: chart, color: Style.accent) { units.speed($0.speed) }
                }
            }
            if chart.contains(where: { $0.heartRate != nil }) {
                section("Heart rate (bpm)") {
                    TrackChart(points: chart.filter { $0.heartRate != nil }, color: .red) { $0.heartRate ?? 0 }
                }
                section("Heart rate zones") { ZoneBars(seconds: summary.zoneSeconds) }
            }
            if !runs.isEmpty {
                section("Fastest runs") {
                    ForEach(runs) { run in
                        row(units.speedText(run.topSpeed), "\(units.distanceText(run.distance)) in \(Format.duration(run.duration))")
                    }
                }
            }
            if !summary.jumps.isEmpty {
                section("Biggest jumps") {
                    ForEach(summary.jumps.sorted { $0.airtime > $1.airtime }.prefix(5), id: \.self) { jump in
                        row(String(format: "%.2f s air", jump.airtime),
                            "≈\(units.heightText(jump.height)) at \(units.speedText(jump.speed)), \(String(format: "%.1f", jump.landingG)) g landing")
                    }
                }
            }
            if !summary.waypoints.isEmpty {
                section("Marks") {
                    ForEach(summary.waypoints) { row($0.name, $0.time.formatted(date: .omitted, time: .shortened)) }
                }
            }
        }
        .padding()
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassCard()
    }

    private func row(_ title: String, _ detail: String) -> some View {
        HStack {
            Text(title).bold()
            Spacer()
            Text(detail).foregroundStyle(.secondary)
        }
        .font(.subheadline.monospacedDigit())
    }
}

private struct TrackChart: View {
    let points: [TrackPoint]
    let color: Color
    let value: (TrackPoint) -> Double

    var body: some View {
        Chart(points, id: \.time) { point in
            LineMark(x: .value("Time", point.time), y: .value("Value", value(point)), series: .value("Segment", point.segment))
                .foregroundStyle(color)
                .interpolationMethod(.monotone)
            AreaMark(x: .value("Time", point.time), y: .value("Value", value(point)), series: .value("Segment", point.segment), stacking: .unstacked)
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
        }
        .frame(height: 160)
    }
}

private struct SpeedLegend: View {
    let top: Double
    let units: UnitSystem

    var body: some View {
        HStack {
            Text("0")
            LinearGradient(colors: Style.speeds, startPoint: .leading, endPoint: .trailing).frame(height: 6).clipShape(Capsule())
            Text("\(Int(units.speed(top).rounded())) \(units.speedLabel)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

struct SummaryTiles: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary

    var body: some View {
        let units = model.settings.units
        LazyVGrid(columns: tileColumns, spacing: 10) {
            Tile(title: "Top speed", value: units.speedText(summary.topSpeed), color: Style.accent)
            Tile(title: "Distance", value: units.distanceText(summary.distance))
            Tile(title: "Ride time", value: Format.duration(summary.activeDuration))
            Tile(title: "Moving", value: Format.duration(summary.movingDuration))
            Tile(title: "Avg moving", value: units.speedText(summary.averageMovingSpeed))
            Tile(title: "Best 10 s", value: units.speedText(summary.bestTenSeconds))
            ForEach(model.settings.launchTargets, id: \.self) { target in
                if let launch = summary.bestLaunch(to: target) {
                    Tile(title: "0–\(Int(units.speed(target).rounded())) \(units.speedLabel)", value: String(format: "%.1f s", launch.duration))
                }
            }
            Tile(title: "Jumps", value: "\(summary.jumps.count)")
            if let jump = summary.longestJump { Tile(title: "Best air", value: String(format: "%.1f s", jump.airtime)) }
            Tile(title: "Turns / donuts", value: "\(summary.turns.count) / \(summary.donuts)")
            if let turn = summary.hardestTurn { Tile(title: "Hardest turn", value: String(format: "%.1f g", turn.peakLateralG)) }
            Tile(title: "Max G", value: String(format: "%.1f g", summary.maxG))
            if let average = summary.averageHeartRate { Tile(title: "Avg HR", value: "\(Int(average)) bpm") }
            if let peak = summary.maxHeartRate { Tile(title: "Max HR", value: "\(Int(peak)) bpm") }
            if let energy = summary.activeEnergy { Tile(title: "Active energy", value: "\(Int(energy)) kcal") }
            Tile(title: "From launch", value: units.distanceText(summary.furthestFromLaunch))
            Tile(title: "Fuel (est.)", value: String(format: "%.1f L", summary.fuelUsed))
            if let feel = summary.waterFeel { Tile(title: "Water", value: feel.rawValue) }
        }
    }
}

private struct EditRideView: View {
    @Environment(\.dismiss) private var dismiss
    @State var ride: Ride
    let onSave: (Ride) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $ride.summary.title)
                TextField("Ski", text: $ride.summary.craftName)
                TextField("Notes", text: $ride.summary.notes, axis: .vertical).lineLimit(4...10)
            }
            .navigationTitle("Edit ride")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(ride)
                        dismiss()
                    }
                }
            }
        }
    }
}
