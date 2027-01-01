import GoSkiKit
import SwiftUI

/// Shares a picture of the ride. It shows the route's shape but no map, so it doesn't give away where you launch.
struct ShareCardLink: View {
    let ride: Ride
    let units: UnitSystem

    var body: some View {
        if let image = render() {
            ShareLink("Ride card", item: image, preview: SharePreview(ride.summary.title, image: image))
        }
    }

    @MainActor
    private func render() -> Image? {
        let renderer = ImageRenderer(content: ShareCard(ride: ride, units: units))
        renderer.scale = 3
        return renderer.uiImage.map(Image.init(uiImage:))
    }
}

struct ShareCard: View {
    let ride: Ride
    let units: UnitSystem

    var body: some View {
        let s = ride.summary
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("PWC Tracker", systemImage: "water.waves").font(.headline).foregroundStyle(Style.accent)
                Spacer()
                Text(s.start, format: .dateTime.day().month().year()).font(.subheadline).opacity(0.7)
            }
            Text(s.title).font(.title.bold())
            RouteShape(track: Analysis.thinned(ride.track, limit: 600))
                .stroke(LinearGradient(colors: [Style.accent, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .frame(height: 220)
            HStack {
                stat("Top speed", units.speedText(s.topSpeed))
                stat("Distance", units.distanceText(s.distance))
                stat("Time", Format.duration(s.activeDuration))
            }
            HStack {
                stat("Jumps", "\(s.jumps.count)")
                stat("Best air", s.longestJump.map { String(format: "%.1f s", $0.airtime) } ?? "–")
                stat("Donuts", "\(s.donuts)")
            }
        }
        .padding(24)
        .frame(width: 360)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.02, green: 0.09, blue: 0.2), Color(red: 0.02, green: 0.25, blue: 0.36)], startPoint: .top, endPoint: .bottom))
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption).opacity(0.7)
            Text(value).font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RouteShape: Shape {
    let track: [TrackPoint]

    func path(in rect: CGRect) -> Path {
        guard let first = track.first?.coordinate else { return Path() }
        // Flat projection around the start; longitude shrinks with latitude.
        let squeeze = cos(first.latitude * .pi / 180)
        let points: [CGPoint] = track.map { point in
            let x: Double = (point.coordinate.longitude - first.longitude) * squeeze
            let y: Double = first.latitude - point.coordinate.latitude
            return CGPoint(x: x, y: y)
        }
        let (xs, ys) = (points.map(\.x), points.map(\.y))
        let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
        let scale = min(rect.width / max(maxX - minX, 1e-9), rect.height / max(maxY - minY, 1e-9))
        let (offsetX, offsetY) = (rect.midX - (minX + maxX) / 2 * scale, rect.midY - (minY + maxY) / 2 * scale)
        return Path { path in
            for (i, p) in points.enumerated() {
                let q = CGPoint(x: p.x * scale + offsetX, y: p.y * scale + offsetY)
                if i == 0 || track[i].segment != track[i - 1].segment { path.move(to: q) } else { path.addLine(to: q) }
            }
        }
    }
}
