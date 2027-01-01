import GoSkiKit
import SwiftUI

/// A small picture of a ride's route.
struct RouteIcon: View {
    let outline: RouteOutline?
    @ScaledMetric(relativeTo: .headline) private var scaled = 44
    private var size: CGFloat { min(scaled, 72) }

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.03, green: 0.3, blue: 0.45), Color(red: 0.02, green: 0.14, blue: 0.32)], startPoint: .top, endPoint: .bottom))
            .overlay {
                if let outline, !outline.isEmpty {
                    RouteShape(outline: outline)
                        .stroke(Style.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .padding(8)
                } else {
                    Image(systemName: "map").foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct RouteShape: Shape {
    let outline: RouteOutline

    func path(in rect: CGRect) -> Path {
        guard let first = outline.start else { return Path() }
        // Flat projection around the start; longitude shrinks with latitude.
        let squeeze = cos(first.latitude * .pi / 180)
        let lines: [[CGPoint]] = outline.lines.map { line in
            line.map { place in
                let x: Double = (place.longitude - first.longitude).remainder(dividingBy: 360) * squeeze
                let y: Double = first.latitude - place.latitude
                return CGPoint(x: x, y: y)
            }
        }
        let points = lines.flatMap { $0 }
        let (xs, ys) = (points.map(\.x), points.map(\.y))
        let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
        let scale = min(rect.width / max(maxX - minX, 1e-9), rect.height / max(maxY - minY, 1e-9))
        let (offsetX, offsetY) = (rect.midX - (minX + maxX) / 2 * scale, rect.midY - (minY + maxY) / 2 * scale)
        return Path { path in
            for line in lines { path.addLines(line.map { CGPoint(x: $0.x * scale + offsetX, y: $0.y * scale + offsetY) }) }
        }
    }
}
