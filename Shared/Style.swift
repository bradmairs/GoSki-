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

/// The route coloured by speed, with jumps and waypoints.
struct RouteMap: View {
    private let sections: [(bucket: Int, points: [CLLocationCoordinate2D])]
    private let start: CLLocationCoordinate2D?
    private let fastest: CLLocationCoordinate2D?
    private let highlight: CLLocationCoordinate2D?
    private let jumps: [Jump]
    #if os(watchOS)
    private let markerSize: CGFloat = 12
    #else
    private let markerSize: CGFloat = 20
    #endif
    private let waypoints: [Waypoint]

    /// `highlight` is the moment picked on the charts.
    init(ride: Ride, maxPoints: Int, highlight: Coordinate? = nil) {
        self.highlight = highlight?.location
        fastest = ride.track.max { $0.speed < $1.speed }?.coordinate.location
        let track = Analysis.thinned(ride.track, limit: maxPoints)
        sections = Analysis.colouredSections(track, buckets: Style.speeds.count).map { ($0.bucket, $0.points.map(\.location)) }
        start = ride.track.first?.coordinate.location
        #if os(watchOS)
        // They would hide the route on a map this small.
        jumps = []
        #else
        jumps = ride.summary.jumps
        #endif
        waypoints = ride.summary.waypoints
    }

    var body: some View {
        Map {
            ForEach(sections.indices, id: \.self) { i in
                MapPolyline(coordinates: sections[i].points)
                    .stroke(Style.speeds[sections[i].bucket], style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if let start {
                Annotation("", coordinate: start) {
                    Image(systemName: "flag.circle.fill").font(.system(size: markerSize)).foregroundStyle(.white, .green).accessibilityLabel("Launch")
                }
            }
            if let fastest {
                Annotation("", coordinate: fastest) {
                    Image(systemName: "bolt.circle.fill").font(.system(size: markerSize)).foregroundStyle(.white, Style.danger).accessibilityLabel("Fastest point")
                }
            }
            if let highlight {
                Annotation("", coordinate: highlight) {
                    Circle().fill(.white).stroke(Style.deep, lineWidth: 3).frame(width: markerSize, height: markerSize).accessibilityHidden(true)
                }
            }
            ForEach(jumps.indices, id: \.self) { i in
                if let place = jumps[i].coordinate {
                    Annotation("", coordinate: place.location) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: markerSize * 0.7))
                            .foregroundStyle(.white, .purple)
                            .accessibilityLabel("Jump")
                    }
                }
            }
            ForEach(waypoints) { waypoint in
                Marker(waypoint.name, systemImage: "lifepreserver", coordinate: waypoint.coordinate.location).tint(Style.danger)
            }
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
