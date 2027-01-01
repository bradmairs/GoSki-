import GoSkiKit
import SwiftUI

/// Shares a picture of the ride. It shows the route's shape but no map, so it doesn't give away where you launch.
struct ShareCardLink: View {
    let ride: Ride
    let units: UnitSystem

    var body: some View {
        if let image = render() {
            ShareLink("Ride card", item: image, preview: SharePreview(ride.summary.titleWithoutPlace, image: image))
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
            Text(s.titleWithoutPlace).font(.title.bold())
            RouteShape(outline: RouteOutline(ride.track, limit: 600))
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
