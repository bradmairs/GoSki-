import GoSkiKit
import SwiftUI

struct LogbookTab: View {
    @Environment(AppModel.self) private var model
    @State private var path = ["detail", "charts", "graphs", "map", "replay", "lapresults", "compare"].contains(AppModel.demoScreen)
        ? AppModel.shared.rides.filter { ($0.laps == nil) != (AppModel.demoScreen == "lapresults") }.prefix(1).map(\.id) : []
    @State private var ski = AppModel.demoScreen == "filter" ? AppModel.shared.settings.skis.last?.id : nil

    var body: some View {
        let rides = model.rides(on: ski)
        NavigationStack(path: $path) {
            List {
                SkiFilterPicker(ski: $ski).listRowBackground(Color.white.opacity(0.06))
                ForEach(rides) { ride in
                    NavigationLink(value: ride.id) { RideRow(ride: ride) }
                        .listRowBackground(Color.white.opacity(0.06))
                }
                .onDelete { offsets in offsets.map { rides[$0].id }.forEach(model.delete) }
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
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { figures(units) }.lineLimit(1)
                VStack(alignment: .leading, spacing: 4) { figures(units) }
            }
            .font(.subheadline)
            if model.settings.skis.count > 1 { Label(model.settings.skiName(of: ride), systemImage: "water.waves").font(.caption).foregroundStyle(.secondary) }
        }
        .labelStyle(SnugLabelStyle())
    }

    @ViewBuilder private func figures(_ units: UnitSystem) -> some View {
        Label(units.distanceText(ride.distance), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        Label(units.speedText(ride.topSpeed), systemImage: "gauge.with.needle")
        if !ride.jumps.isEmpty { Label("\(ride.jumps.count)", systemImage: "arrow.up").accessibilityLabel("\(ride.jumps.count) jumps") }
    }
}

/// A list sets aside a wide column for each label's icon, which leaves too little room for several in a row.
private struct SnugLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(Style.accent)
            configuration.title
        }
    }
}

struct RideDetailView: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    @State private var ride: Ride?
    @State private var layers: RouteLayers?
    @State private var chart: [TrackPoint] = []
    @State private var runs: [SpeedRun] = []
    @State private var selection: TrackPoint?
    @State private var gpx: URL?
    @State private var failed = false
    @State private var isEditing = false
    @State private var isComparing = AppModel.demoScreen == "compare"
    @State private var isReplaying = AppModel.demoScreen == "replay"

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
                    Button("Compare", systemImage: "arrow.left.arrow.right") { isComparing = true }.disabled(ride.track.count < 2)
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                    Menu("Share", systemImage: "square.and.arrow.up") {
                        Button("Replay video", systemImage: "film") { isReplaying = true }.disabled(ride.track.count < 2)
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
        .sheet(isPresented: Binding { isReplaying && ride != nil } set: { isReplaying = $0 }) {
            if let ride { ReplayView(ride: ride) }
        }
        .navigationDestination(isPresented: Binding { isComparing && ride != nil } set: { isComparing = $0 }) {
            if let ride { CompareView(ride: ride) }
        }
        .task { if ride == nil { await load() } }
    }

    private func load() async {
        guard let loaded = await model.loadRide(id) else {
            failed = true
            return
        }
        let result = await Task.detached { () -> (RouteLayers, [TrackPoint], [SpeedRun]) in
            let runs = Analysis.speedRuns(RouteProgress(loaded).points, threshold: max(8, loaded.summary.topSpeed * 0.7))
            return (RouteLayers(ride: loaded, maxPoints: 1500), Analysis.charted(loaded, limit: 400), Array(runs.prefix(5)))
        }.value
        (layers, chart, runs) = result
        ride = loaded
        if ["charts", "graphs"].contains(AppModel.demoScreen) { selection = chart[chart.count / 3] }
        // Takes as long as all the rest, so the ride doesn't wait for it.
        gpx = await Task.detached(priority: .utility) { () -> URL? in
            let day = loaded.summary.start.formatted(.iso8601.year().month().day())
            let url = FileManager.default.temporaryDirectory.appending(path: "PWC-Tracker-\(day)-\(loaded.id.uuidString.prefix(4)).gpx")
            return (try? GPX.export(loaded).write(to: url, atomically: true, encoding: .utf8)) != nil ? url : nil
        }.value
    }

    private func content(_ ride: Ride) -> some View {
        let units = model.settings.units
        let summary = ride.summary
        return VStack(alignment: .leading, spacing: 20) {
            if !ride.track.isEmpty, let layers, AppModel.demoScreen != "graphs" {
                RoutePreview(ride: ride, layers: layers, highlight: selection?.coordinate)
                    .frame(height: AppModel.demoScreen == "charts" ? 200 : 320)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                SpeedLegend(ride: ride, units: units)
            }
            if !(summary.laps ?? []).isEmpty { section("Laps") { ModeResults(summary: summary) } }
            if !(summary.towRuns ?? []).isEmpty { section("Tow runs") { ModeResults(summary: summary) } }
            if ride.track.isEmpty { Text("No GPS route was recorded, so there's no map or graph.").font(.footnote).foregroundStyle(.secondary) }
            if chart.count > 1 {
                RideCharts(points: chart, start: summary.start, units: units, selection: $selection).padding().glassCard()
            }
            if !summary.notes.isEmpty { Text(summary.notes) }
            SummaryTiles(summary: summary)
            if model.settings.skis.count > 1 {
                HStack {
                    Text("Jet ski").font(.headline)
                    Spacer()
                    RideSkiPicker(ride: summary)
                }
                .padding()
                .glassCard()
            }

            if summary.averageHeartRate != nil {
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

struct SummaryTiles: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary

    var body: some View {
        let units = model.settings.units
        TileGrid {
            Tile(title: "Max speed", value: units.speedText(summary.topSpeed), color: Style.accent)
            Tile(title: "Distance", value: units.distanceText(summary.distance))
            Tile(title: "Ride time", value: Format.duration(summary.activeDuration))
            Tile(title: "Moving", value: Format.duration(summary.movingDuration))
            Tile(title: "Avg speed", value: units.speedText(summary.averageMovingSpeed))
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
            if let held = summary.heldG {
                Tile(title: "Max G (1 s)", value: String(format: "%.1f g", held))
            } else if summary.maxG > 0 {
                // Older rides only kept the split-second peak, which a wave slap sets.
                Tile(title: "Hardest hit", value: String(format: "%.1f g", summary.maxG))
            }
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
