import GoSkiKit
import SwiftUI

/// A saved ride, in sections to save scrolling.
struct RideDetailView: View {
    private enum Part: String { case summary = "Summary", laps = "Laps", runs = "Runs", graphs = "Graphs", jumps = "Jumps" }

    @Environment(AppModel.self) private var model
    let id: UUID
    @State private var ride: Ride?
    @State private var part: Part = ["charts": .graphs, "graphs": .graphs, "jumps": .jumps, "lapresults": .laps][AppModel.demoScreen ?? ""] ?? .summary
    @State private var layers: RouteLayers?
    @State private var chart: [TrackPoint] = []
    @State private var runs: [SpeedRun] = []
    @State private var selection: TrackPoint?
    @State private var gpx: URL?
    @State private var failed = false
    @State private var isEditing = false
    @State private var isComparing = AppModel.demoScreen == "compare"
    @State private var photos = RidePhotos()
    @State private var shownPhoto: PhotoPins.Photo?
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
        // Each section starts at its top.
        .id(part)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let ride {
                Picker("Section", selection: $part) { ForEach(parts(of: ride), id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8).background(.ultraThinMaterial)
            }
        }
        .frame(maxWidth: .infinity)
        .background(OceanBackground())
        .navigationTitle(part == .summary ? "" : listed?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let ride {
                ToolbarItemGroup {
                    Button("Compare", systemImage: "arrow.left.arrow.right") { isComparing = true }.disabled(ride.track.count < 2)
                    Button("Edit", systemImage: "pencil") {
                        // Its place may have been found since it was opened.
                        if let listed {
                            self.ride?.summary.title = listed.title
                            self.ride?.summary.place = listed.place
                        }
                        isEditing = true
                    }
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
        .sheet(item: $shownPhoto) { PhotoViewer(source: photos, id: $0.id) }
        .task { if ride == nil { await load() } }
    }

    private var listed: RideSummary? { model.rides.first { $0.id == id } }

    private func parts(of ride: Ride) -> [Part] {
        let summary = ride.summary
        return [.summary]
            + (summary.laps?.isEmpty == false ? [.laps] : [])
            + (summary.towRuns?.isEmpty == false ? [.runs] : [])
            + (chart.count > 1 || summary.averageHeartRate != nil ? [.graphs] : [])
            + [.jumps]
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
        await photos.load(from: loaded.summary.start, to: loaded.summary.end)
        if ["charts", "graphs"].contains(AppModel.demoScreen) { selection = chart[chart.count / 3] }
        // Takes as long as all the rest, so the ride doesn't wait for it.
        gpx = await Task.detached(priority: .utility) { () -> URL? in
            let day = loaded.summary.start.formatted(.iso8601.year().month().day())
            let url = FileManager.default.temporaryDirectory.appending(path: "PWC-Tracker-\(day)-\(loaded.id.uuidString.prefix(4)).gpx")
            return (try? GPX.export(loaded).write(to: url, atomically: true, encoding: .utf8)) != nil ? url : nil
        }.value
    }

    private func content(_ ride: Ride) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            switch part {
            case .summary: overview(ride)
            case .laps, .runs: section(part == .laps ? "Laps" : "Tow runs") { ModeResults(summary: ride.summary) }
            case .graphs: graphs(ride)
            case .jumps: jumps(ride.summary)
            }
        }
        .padding()
    }

    @ViewBuilder private func map(_ ride: Ride, height: CGFloat) -> some View {
        if !ride.track.isEmpty, let layers {
            RoutePreview(ride: ride, layers: layers, highlight: selection?.coordinate, photos: photos)
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            SpeedLegend(ride: ride, units: model.settings.units)
        }
    }

    @ViewBuilder private func overview(_ ride: Ride) -> some View {
        let units = model.settings.units
        let summary = ride.summary
        // In full here: the title bar has little room beside its buttons.
        VStack(alignment: .leading, spacing: 2) {
            Text(listed?.title ?? summary.title).font(.title2.bold())
            Text(summary.start, format: .dateTime.weekday().day().month().year().hour().minute()).font(.subheadline).foregroundStyle(.secondary)
        }
        map(ride, height: 280)
        if ride.track.isEmpty { Text("No GPS route was recorded, so there's no map or graph.").font(.footnote).foregroundStyle(.secondary) }
        if !summary.notes.isEmpty { Text(summary.notes) }
        SummaryTiles(summary: summary, show: .riding)
        PhotoStrip(source: photos, summary: summary, shown: $shownPhoto)
        if model.settings.skis.count > 1 {
            HStack {
                Text("Jet ski").font(.headline)
                Spacer()
                RideSkiPicker(ride: summary)
            }
            .padding()
            .glassCard()
        }
        if !runs.isEmpty {
            section("Fastest runs") {
                ForEach(runs) { run in
                    row(units.speedText(run.topSpeed), "\(units.distanceText(run.distance)) in \(Format.duration(run.duration))")
                }
            }
        }
        if !summary.waypoints.isEmpty {
            section("Marks") {
                ForEach(summary.waypoints) { row($0.name, $0.time.formatted(date: .omitted, time: .shortened)) }
            }
        }
    }

    @ViewBuilder private func graphs(_ ride: Ride) -> some View {
        if AppModel.demoScreen != "graphs" { map(ride, height: 200) }
        if chart.count > 1, !model.pro.isPro { ProRow(feature: .graphs).padding().glassCard() }
        if chart.count > 1, model.pro.isPro {
            RideCharts(points: chart, start: ride.summary.start, units: model.settings.units, selection: $selection).padding().glassCard()
        }
        SummaryTiles(summary: ride.summary, show: .body)
        if ride.summary.averageHeartRate != nil {
            section("Heart rate zones") { ZoneBars(seconds: ride.summary.zoneSeconds) }
        }
    }

    @ViewBuilder private func jumps(_ summary: RideSummary) -> some View {
        let units = model.settings.units
        SummaryTiles(summary: summary, show: .jumps)
        if !summary.jumps.isEmpty {
            section("Biggest jumps") {
                ForEach(summary.jumps.sorted { $0.airtime > $1.airtime }.prefix(5), id: \.self) { jump in
                    row(String(format: "%.2f s air", jump.airtime),
                        "≈\(units.heightText(jump.height)) at \(units.speedText(jump.speed)), \(String(format: "%.1f", jump.landingG)) g landing")
                }
            }
        }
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
    struct Parts: OptionSet {
        let rawValue: Int
        static let riding = Parts(rawValue: 1), jumps = Parts(rawValue: 2), body = Parts(rawValue: 4)
        static let all: Parts = [.riding, .jumps, .body]
    }

    @Environment(AppModel.self) private var model
    let summary: RideSummary
    var show = Parts.all

    var body: some View {
        TileGrid {
            if show.contains(.riding) { riding }
            if show.contains(.jumps) { jumps }
            if show.contains(.body) { heart }
        }
    }

    @ViewBuilder private var riding: some View {
        let units = model.settings.units
        Tile(title: "Max speed", value: units.speedText(summary.topSpeed), color: Style.accent)
        Tile(title: "Avg speed", value: units.speedText(summary.averageMovingSpeed))
        Tile(title: "Best 10 s", value: units.speedText(summary.bestTenSeconds))
        Tile(title: "Distance", value: units.distanceText(summary.distance))
        Tile(title: "Ride time", value: Format.duration(summary.activeDuration))
        Tile(title: "Moving", value: Format.duration(summary.movingDuration))
        ForEach(model.settings.launchTargets, id: \.self) { target in
            if let launch = summary.bestLaunch(to: target) {
                Tile(title: "0–\(Int(units.speed(target).rounded())) \(units.speedLabel)", value: String(format: "%.1f s", launch.duration))
            }
        }
        Tile(title: "From launch", value: units.distanceText(summary.furthestFromLaunch))
        Tile(title: "Fuel (est.)", value: String(format: "%.1f L", summary.fuelUsed))
    }

    @ViewBuilder private var jumps: some View {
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
        if let feel = summary.waterFeel { Tile(title: "Water", value: feel.rawValue) }
    }

    @ViewBuilder private var heart: some View {
        if let average = summary.averageHeartRate { Tile(title: "Avg HR", value: "\(Int(average)) bpm") }
        if let peak = summary.maxHeartRate { Tile(title: "Max HR", value: "\(Int(peak)) bpm") }
        if let energy = summary.activeEnergy { Tile(title: "Active energy", value: "\(Int(energy)) kcal") }
    }
}

private struct EditRideView: View {
    @Environment(\.dismiss) private var dismiss
    @State var ride: Ride
    let onSave: (Ride) -> Void
    @State private var name: String

    init(ride: Ride, onSave: @escaping (Ride) -> Void) {
        _ride = State(initialValue: ride)
        _name = State(initialValue: ride.summary.title)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Automatic name", text: $name)
                } header: {
                    Text("Name")
                } footer: {
                    Text("Leave it empty to name the ride after the part of day and the place.")
                }
                TextField("Notes", text: $ride.summary.notes, axis: .vertical).lineLimit(4...10)
            }
            .navigationTitle("Edit ride")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if name != ride.summary.title { ride.summary.rename(name) }
                        onSave(ride)
                        dismiss()
                    }
                }
            }
        }
    }
}
