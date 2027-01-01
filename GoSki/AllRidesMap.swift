import GoSkiKit
import MapKit
import SwiftUI

/// Every ride's route on one map. Tapping a route lists the rides that went there.
struct AllRidesMap: View {
    @Environment(AppModel.self) private var model
    @Binding var skiID: UUID?
    @State private var picked: [UUID] = []

    var body: some View {
        let all = model.rides(on: skiID)
        let rides = all.filter { $0.outline?.isEmpty == false }
        let found = rides.filter { picked.contains($0.id) }
        RoutesMap(rides: rides, picked: Set(found.map(\.id))) { place, reach in
            picked = rides.filter { $0.outline!.distance(to: place) < reach }.map(\.id)
        }
        .ignoresSafeArea(edges: .horizontal)
        .safeAreaInset(edge: .bottom, spacing: 0) { panel(found, count: rides.count, isWaiting: all.contains { $0.outline == nil }) }
        .navigationTitle("All rides")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SkiFilter(skiID: $skiID) }
        .onAppear {
            if AppModel.demoScreen == "allrides" { picked = Array(rides.prefix(2).map(\.id)) }
        }
    }

    private func panel(_ found: [RideSummary], count: Int, isWaiting: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(found.isEmpty ? "\(count) \(count == 1 ? "ride" : "rides"). Tap a route to see which." : "\(found.count) \(found.count == 1 ? "ride" : "rides") here")
                    .font(.subheadline.bold())
                Spacer()
                if !found.isEmpty { Button("Clear") { picked = [] }.font(.subheadline) }
            }
            if isWaiting { Text("Still adding your older rides.").font(.footnote).foregroundStyle(.secondary) }
            if !found.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(found) { ride in
                            NavigationLink(value: LogbookPage.ride(ride.id)) {
                                HStack {
                                    RideRow(ride: ride)
                                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: found.count == 1 ? 100 : 190)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        // Any bigger and the list would cover the map.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// SwiftUI's map draws each line on its own, which gets slow with hundreds of rides. This one draws them all in one go.
private struct RoutesMap: UIViewRepresentable {
    let rides: [RideSummary]
    let picked: Set<UUID>
    /// The place tapped, and how near in metres counts as touching it.
    let onTap: (Coordinate, Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = SizedMap()
        map.onSized = { [coordinator = context.coordinator] in coordinator.fit($0, animated: false) }
        map.delegate = context.coordinator
        map.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)))
        map.accessibilityLabel = "Map of all rides"
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.show(rides, picked: picked, on: map)
    }

    /// Says when it first has a size. Zooming to fit means nothing before then.
    private final class SizedMap: MKMapView {
        var onSized: ((MKMapView) -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !bounds.isEmpty, let onSized else { return }
            self.onSized = nil
            onSized(self)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var onTap: (Coordinate, Double) -> Void = { _, _ in }
        private var shown: [UUID]?
        private var shownPicked: Set<UUID> = []
        private var routes: MKMultiPolyline?
        private var highlight: MKMultiPolyline?
        private var area = MKMapRect.null

        func show(_ rides: [RideSummary], picked: Set<UUID>, on map: MKMapView) {
            let ids = rides.map(\.id)
            let isNew = ids != shown
            if isNew {
                if let routes { map.removeOverlay(routes) }
                let lines = Self.lines(rides)
                let overlay = MKMultiPolyline(lines)
                map.insertOverlay(overlay, at: 0, level: .aboveRoads)
                routes = overlay
                area = lines.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
                if !map.bounds.isEmpty { fit(map, animated: shown != nil) }
                shown = ids
            }
            guard isNew || picked != shownPicked else { return }
            shownPicked = picked
            if let highlight { map.removeOverlay(highlight) }
            highlight = nil
            guard !picked.isEmpty else { return }
            let overlay = MKMultiPolyline(Self.lines(rides.filter { picked.contains($0.id) }))
            highlight = overlay
            map.addOverlay(overlay, level: .aboveRoads)
        }

        func fit(_ map: MKMapView, animated: Bool) {
            guard !area.isNull else { return }
            // At least 500 m across, for rides that barely moved.
            let margin = max(0, 500 * MKMapPointsPerMeterAtLatitude(area.origin.coordinate.latitude) - max(area.width, area.height)) / 2
            map.setVisibleMapRect(area.insetBy(dx: -margin, dy: -margin), edgePadding: UIEdgeInsets(top: 30, left: 30, bottom: 30, right: 30), animated: animated)
        }

        private static func lines(_ rides: [RideSummary]) -> [MKPolyline] {
            rides.flatMap { $0.outline?.lines ?? [] }.map { line in
                let places = line.map(\.location)
                return MKPolyline(coordinates: places, count: places.count)
            }
        }

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let lines = overlay as? MKMultiPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKMultiPolylineRenderer(multiPolyline: lines)
            let isHighlight = lines === highlight
            renderer.strokeColor = isHighlight ? .systemYellow : UIColor(Style.accent)
            renderer.lineWidth = isHighlight ? 5 : 3
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let map = tap.view as? MKMapView else { return }
            let touch = tap.location(in: map)
            let place = map.convert(touch, toCoordinateFrom: map)
            let edge = map.convert(CGPoint(x: touch.x + 24, y: touch.y), toCoordinateFrom: map)
            let spot = Coordinate(latitude: place.latitude, longitude: place.longitude)
            onTap(spot, spot.distance(to: Coordinate(latitude: edge.latitude, longitude: edge.longitude)))
        }
    }
}

/// A saved ride's full-screen map, straight from the logbook.
struct SavedRideMap: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var ride: Ride?

    var body: some View {
        if let ride {
            RideMapView(ride: ride)
        } else {
            NavigationStack {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            }
            .task {
                ride = await model.loadRide(id)
                if ride == nil {
                    dismiss()
                    model.errorMessage = "This ride couldn't be opened."
                }
            }
        }
    }
}
