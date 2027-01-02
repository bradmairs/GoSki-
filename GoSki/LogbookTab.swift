import GoSkiKit
import SwiftUI

enum LogbookPage: Hashable { case ride(UUID), map }

struct LogbookTab: View {
    @Environment(AppModel.self) private var model
    @State private var path: [LogbookPage] = AppModel.demoScreen == "allrides" ? [.map]
        : ["detail", "charts", "graphs", "jumps", "map", "replay", "lapresults", "compare"].contains(AppModel.demoScreen)
        ? AppModel.shared.rides.filter { ($0.laps == nil) != (AppModel.demoScreen == "lapresults") }.prefix(1).map { .ride($0.id) } : []
    /// The ride whose map is open.
    @State private var mapped: RideSummary?
    /// The Pro feature asked for without having it.
    @State private var wanted: Pro.Feature?
    @State private var skiID = AppModel.demoScreen == "filter" ? AppModel.shared.settings.skis.last?.id : nil

    var body: some View {
        let rides = model.rides(on: skiID)
        NavigationStack(path: $path) {
            List {
                ForEach(rides) { ride in
                    NavigationLink(value: LogbookPage.ride(ride.id)) { RideRow(ride: ride) { if model.pro.isPro { mapped = ride } else { wanted = .rideMap } } }
                        .listRowBackground(Color.white.opacity(0.06))
                }
                .onDelete { offsets in offsets.map { rides[$0].id }.forEach(model.delete) }
            }
            .overlay {
                if model.rides.isEmpty {
                    ContentUnavailableView {
                        Label("No rides yet", systemImage: "water.waves")
                    } description: {
                        Text("Rides from your Apple Watch and this iPhone show up here.")
                    } actions: {
                        ImportButton()
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(OceanBackground())
            .navigationTitle("Logbook")
            .toolbar {
                SkiFilter(skiID: $skiID)
                if !model.rides.isEmpty { Button("All rides on a map", systemImage: "map") { if model.pro.isPro { path.append(.map) } else { wanted = .allRides } } }
            }
            .navigationDestination(for: LogbookPage.self) { page in
                switch page {
                case .ride(let id): RideDetailView(id: id)
                case .map: AllRidesMap(skiID: $skiID)
                }
            }
            .sheet(item: $wanted) { feature in NavigationStack { ProView(reason: feature) } }
            .fullScreenCover(item: $mapped) { SavedRideMap(id: $0.id) }
        }
    }
}

struct RideRow: View {
    @Environment(AppModel.self) private var model
    let ride: RideSummary
    /// Opens the ride's map. Without it, the picture is only a picture.
    var onMap: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            if let onMap, ride.outline?.isEmpty == false {
                Button(action: onMap) { RouteIcon(outline: ride.outline) }.buttonStyle(.borderless).accessibilityLabel("Map of this ride")
            } else {
                RouteIcon(outline: ride.outline)
            }
            details
        }
        .labelStyle(SnugLabelStyle())
    }

    private var details: some View {
        let units = model.settings.units
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(ride.title).font(.headline)
                Spacer()
                Image(systemName: ride.source == .watch ? "applewatch" : "iphone").foregroundStyle(.secondary)
                    .accessibilityLabel(ride.source == .watch ? "Recorded on Apple Watch" : "Recorded on iPhone")
            }
            Text(ride.start, format: .dateTime.weekday().day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { figures(units) }.lineLimit(1)
                HStack(spacing: 7) { figures(units) }.lineLimit(1).font(.caption)
                VStack(alignment: .leading, spacing: 4) { figures(units) }
            }
            .font(.subheadline)
            if model.settings.skis.count > 1 { Label(model.settings.skiName(of: ride), systemImage: "water.waves").font(.caption).foregroundStyle(.secondary) }
        }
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
