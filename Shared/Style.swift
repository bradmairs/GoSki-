import GoSkiKit
import MapKit
import SwiftUI

enum Style {
    static let accent = Color(red: 0.0, green: 0.78, blue: 0.85)
    static let danger = Color(red: 1.0, green: 0.27, blue: 0.27)
    static let zones: [Color] = [.gray, .blue, .green, .orange, .red]
    /// Slow to fast.
    static let speeds: [Color] = [.blue, .cyan, .green, .yellow, .orange, .red]
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// Everything drawn for a ride's route. Worked out once, as a long ride has thousands of points.
struct RouteLayers: Sendable {
    let sections: [(bucket: Int, points: [CLLocationCoordinate2D])]
    let start: CLLocationCoordinate2D?
    let fastest: CLLocationCoordinate2D?
    let jumps: [CLLocationCoordinate2D]
    let waypoints: [Waypoint]
    /// The whole route with a margin. Left to itself the watch's map can open far too zoomed out.
    let area: MKMapRect

    init(ride: Ride, maxPoints: Int) {
        fastest = ride.track.max { $0.speed < $1.speed }?.coordinate.location
        let track = Analysis.thinned(ride.track, limit: maxPoints)
        sections = Analysis.colouredSections(track, buckets: Style.speeds.count).map { ($0.bucket, $0.points.map(\.location)) }
        start = ride.track.first?.coordinate.location
        #if os(watchOS)
        // They would hide the route on a map this small.
        jumps = []
        #else
        jumps = ride.summary.jumps.compactMap { $0.coordinate?.location }
        #endif
        waypoints = ride.summary.waypoints
        let route = track.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate.location), size: MKMapSize())) }
        // At least 200 m across, for a ride that barely moved.
        let smallest = 200 * MKMapPointsPerMeterAtLatitude(track.first?.coordinate.latitude ?? 0)
        let (width, height) = (max(smallest, route.width * 1.25), max(smallest, route.height * 1.25))
        area = route.isNull ? .world : MKMapRect(x: route.midX - width / 2, y: route.midY - height / 2, width: width, height: height)
    }
}

/// The route coloured by speed, with jumps and waypoints.
struct RouteContent: MapContent {
    let layers: RouteLayers
    /// The moment picked on the graphs or the map.
    var highlight: Coordinate?
    #if os(watchOS)
    private let markerSize: CGFloat = 12
    #else
    private let markerSize: CGFloat = 20
    #endif

    init(layers: RouteLayers, highlight: Coordinate?) {
        self.layers = layers
        self.highlight = highlight
    }

    var body: some MapContent {
        ForEach(layers.sections.indices, id: \.self) { i in
            MapPolyline(coordinates: layers.sections[i].points)
                .stroke(Style.speeds[layers.sections[i].bucket], style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
        if let start = layers.start {
            Annotation("", coordinate: start) {
                Image(systemName: "flag.circle.fill").font(.system(size: markerSize)).foregroundStyle(.white, .green).accessibilityLabel("Launch")
            }
        }
        if let fastest = layers.fastest {
            Annotation("", coordinate: fastest) {
                Image(systemName: "bolt.circle.fill").font(.system(size: markerSize)).foregroundStyle(.white, Style.danger).accessibilityLabel("Fastest point")
            }
        }
        ForEach(layers.jumps.indices, id: \.self) { i in
            Annotation("", coordinate: layers.jumps[i]) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: markerSize * 0.7))
                    .foregroundStyle(.white, .purple)
                    .accessibilityLabel("Jump")
            }
        }
        ForEach(layers.waypoints) { waypoint in
            Marker(waypoint.name, systemImage: "lifepreserver", coordinate: waypoint.coordinate.location).tint(Style.danger)
        }
        if let highlight {
            Annotation("", coordinate: highlight.location) {
                Circle().fill(.white).stroke(Style.deep, lineWidth: 3).frame(width: markerSize, height: markerSize).accessibilityHidden(true)
            }
        }
    }
}

struct SpotPins: MapContent {
    let spots: [Spot]

    var body: some MapContent {
        ForEach(spots) { spot in
            Annotation(spot.title, coordinate: spot.place.location) { SpotIcon(kind: spot.kind, size: 26).accessibilityHidden(false).accessibilityLabel(spot.title) }
        }
    }
}

/// Arrow to a target, relative to where the rider is facing.
struct DirectionArrow: View {
    var bearing: Double?
    var facing: Double?
    var color = Style.accent

    var body: some View {
        if let bearing, let facing {
            Image(systemName: "location.north.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(color)
                .rotationEffect(.degrees(Angle.difference(from: facing, to: bearing)))
                .accessibilityLabel("Head \(Angle.compassPoint(bearing))")
        } else {
            Image(systemName: "location.slash")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
                .accessibilityLabel("Direction unknown")
        }
    }
}

struct ZoneBars: View {
    var seconds: [TimeInterval]

    var body: some View {
        let longest = max(1, seconds.max() ?? 1)
        VStack(spacing: 6) {
            ForEach(Array(seconds.enumerated()), id: \.offset) { i, value in
                HStack {
                    Text("Z\(i + 1)").font(.caption.bold().monospacedDigit()).lineLimit(1).fixedSize()
                    GeometryReader { box in
                        Capsule().fill(Style.zones[i]).frame(width: value > 0 ? max(4, box.size.width * value / longest) : 0)
                    }
                    .frame(height: 8)
                    Text(Format.duration(value)).font(.caption).monospacedDigit().lineLimit(1).fixedSize().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(HeartRateZones.names[i]) zone, \(Format.duration(value))")
            }
        }
    }
}
