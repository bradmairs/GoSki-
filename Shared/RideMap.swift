import GoSkiKit
import MapKit
import SwiftUI

/// A ride's map in its summary. It stays still, so it doesn't catch scrolling; tapping it opens the full one.
struct RoutePreview: View {
    let ride: Ride
    let layers: RouteLayers
    var highlight: Coordinate?
    #if os(iOS)
    var photos: RidePhotos?
    #endif
    @Environment(AppModel.self) private var model
    @State private var isExpanded = AppModel.demoScreen == "map"

    var body: some View {
        ProButton(.rideMap) { isExpanded = true } label: {
            Map(initialPosition: .rect(layers.area), interactionModes: []) { RouteContent(layers: layers, highlight: highlight) }
                .allowsHitTesting(false)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: model.pro.isPro ? "arrow.up.left.and.arrow.down.right" : "lock.fill")
                        .font(.footnote.bold()).padding(8).background(.ultraThinMaterial, in: Circle()).padding(8)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Map of this ride")
        .accessibilityHint("Opens it full screen")
        .fullScreenCover(isPresented: $isExpanded) {
            #if os(iOS)
            RideMapView(ride: ride, photos: photos)
            #else
            RideMapView(ride: ride)
            #endif
        }
    }
}

/// The whole screen for the map. Shows the ride's figures, or those of any spot picked on the route.
struct RideMapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ride: Ride
    #if os(iOS)
    var photos: RidePhotos?
    @State private var pins: [PhotoPins.Pin] = []
    @State private var shown: PhotoPins.Photo?
    #endif
    @State private var loaded: (route: RouteProgress, layers: RouteLayers)?
    @State private var camera = MapCameraPosition.automatic
    @State private var visible: MKCoordinateRegion?
    @State private var picked: Int?
    @State private var isSatellite = false
    #if os(watchOS)
    private nonisolated static let maxPoints = 500
    #else
    private nonisolated static let maxPoints = 4000
    #endif

    var body: some View {
        NavigationStack {
            Group {
                if let loaded { map(loaded.route, loaded.layers) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                #if os(iOS)
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Show the whole ride", systemImage: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left") { showAll() }
                    Button(isSatellite ? "Standard map" : "Satellite map", systemImage: isSatellite ? "map" : "globe.asia.australia.fill") { isSatellite.toggle() }
                }
                #endif
            }
            #if os(iOS)
            .navigationTitle(ride.summary.title)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .task {
            let ride = ride
            let result = await Task.detached { (RouteProgress(ride), RouteLayers(ride: ride, maxPoints: Self.maxPoints)) }.value
            camera = .rect(result.1.area)
            loaded = result
            #if os(iOS)
            // About a thumbnail's width with the whole ride in view.
            let reach = max(10, result.1.area.width / MKMapPointsPerMeterAtLatitude(ride.track.first?.coordinate.latitude ?? 0) / 10)
            pins = PhotoPins.pins(photos?.photos ?? [], on: ride.track, within: reach)
            #endif
            if AppModel.demoScreen == "map" { picked = ride.track.count / 3 }
        }
    }

    private func map(_ route: RouteProgress, _ layers: RouteLayers) -> some View {
        MapReader { proxy in
            Map(position: $camera) {
                RouteContent(layers: layers, highlight: picked.map { route.points[$0].coordinate })
                SpotPins(spots: model.settings.spots)
                #if os(iOS)
                if let photos {
                    ForEach(pins) { pin in
                        Annotation("", coordinate: pin.place.location, anchor: .bottom) { pinView(pin, photos) }
                    }
                }
                #endif
            }
            .mapStyle(isSatellite ? .hybrid : .standard)
            #if os(iOS)
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            #endif
            .onMapCameraChange(frequency: .onEnd) { visible = $0.region }
            .onTapGesture { pick(at: $0, in: route, proxy) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { panel(route) }
        #if os(iOS)
        .sheet(item: $shown) { photo in if let photos { PhotoViewer(source: photos, id: photo.id) } }
        #endif
    }

    #if os(iOS)
    private func pinView(_ pin: PhotoPins.Pin, _ photos: RidePhotos) -> some View {
        Button { shown = pin.photos[0] } label: {
            PhotoThumbnail(id: pin.id, source: photos, size: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white, lineWidth: 2))
                .overlay(alignment: .topTrailing) {
                    if pin.photos.count > 1 {
                        Text("\(pin.photos.count)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2).background(.blue, in: Capsule()).offset(x: 6, y: -6)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pin.photos.count == 1 ? "Photo" : "\(pin.photos.count) photos")
    }
    #endif

    /// Picks the spot on the route under a finger. Anywhere else goes back to the whole ride.
    private func pick(at touch: CGPoint, in route: RouteProgress, _ proxy: MapProxy) {
        guard let place = proxy.convert(touch, from: .local),
              let index = route.index(nearest: Coordinate(latitude: place.latitude, longitude: place.longitude)),
              let spot = proxy.convert(route.points[index].coordinate.location, to: .local),
              hypot(spot.x - touch.x, spot.y - touch.y) < 36 else {
            picked = nil
            return
        }
        picked = index
    }

    private func showAll() {
        if let loaded { withAnimation { camera = .rect(loaded.layers.area) } }
    }

    /// Follows the picked spot when it leaves a zoomed-in map.
    private func keepInView(_ place: Coordinate) {
        guard let visible else { return }
        let (y, x) = (abs(place.latitude - visible.center.latitude), abs(place.longitude - visible.center.longitude))
        guard y > visible.span.latitudeDelta * 0.45 || x > visible.span.longitudeDelta * 0.45 else { return }
        let moved = MKCoordinateRegion(center: place.location, span: visible.span)
        self.visible = moved
        withAnimation { camera = .region(moved) }
    }

    // MARK: Figures

    private func panel(_ route: RouteProgress) -> some View {
        #if os(watchOS)
        HStack {
            ForEach(figures(route).prefix(3), id: \.title) { figure in
                VStack(spacing: 0) {
                    Text(figure.value).font(.footnote.bold().monospacedDigit())
                    Text(figure.title).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
        #else
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(heading(route)).font(.subheadline.bold())
                Spacer()
                if picked != nil { Button("Whole ride") { picked = nil }.font(.subheadline) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .leading), count: 3), alignment: .leading, spacing: 10) {
                ForEach(figures(route), id: \.title) { figure in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(figure.title).font(.caption).foregroundStyle(.secondary)
                        Text(figure.value).font(.headline.monospacedDigit())
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityElement(children: .combine)
                }
            }
            if route.points.count > 1 {
                Slider(value: Binding { Double(picked ?? 0) } set: {
                    let index = min(route.points.count - 1, max(0, Int($0.rounded())))
                    picked = index
                    keepInView(route.points[index].coordinate)
                }, in: 0...Double(route.points.count - 1)) { Text("Moment in the ride") }
                .accessibilityValue(picked.map { Format.duration(route.points[$0].time.timeIntervalSince(ride.summary.start)) } ?? "Whole ride")
            }
            SpeedLegend(ride: ride, units: model.settings.units)
        }
        .padding()
        .background(.regularMaterial)
        // Any bigger and the figures would cover the map.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        #endif
    }

    private func heading(_ route: RouteProgress) -> String {
        guard let picked else { return "Whole ride. Tap the route for any spot." }
        return "At \(route.points[picked].time.formatted(date: .omitted, time: .standard))"
    }

    private func figures(_ route: RouteProgress) -> [(title: String, value: String)] {
        let units = model.settings.units
        let summary = ride.summary
        if let picked {
            let point = route.points[picked]
            return [("Speed", units.speedText(point.speed)), ("Distance", units.distanceText(route.distances[picked])),
                    ("Time in", Format.duration(point.time.timeIntervalSince(summary.start)))]
                + (point.heartRate.map { [("Heart rate", "\(Int($0)) bpm")] } ?? [])
                + (point.course.map { [("Heading", Angle.compassPoint($0))] } ?? [])
                + [("From launch", units.distanceText(route.points[0].coordinate.distance(to: point.coordinate)))]
        }
        return [("Max speed", units.speedText(summary.topSpeed)), ("Distance", units.distanceText(summary.distance)),
                ("Ride time", Format.duration(summary.activeDuration)), ("Avg speed", units.speedText(summary.averageMovingSpeed))]
            + (summary.averageHeartRate.map { [("Avg HR", "\(Int($0)) bpm")] } ?? [])
            + [("Jumps", "\(summary.jumps.count)")]
    }
}
