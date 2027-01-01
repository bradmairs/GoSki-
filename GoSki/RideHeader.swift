import CoreLocation
import GoSkiKit
import SwiftUI
import UIKit

/// The top of the Ride page: the app's name standing in the sea, under a sky that follows the sun outside.
struct RideHeader: View {
    /// The height of the status bar, which the sky runs behind.
    let topInset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var place = LastPlace.saved
    private static let seaHeight: CGFloat = 196

    var body: some View {
        VStack(spacing: 6) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || phase != .active)) { context in
                let sky = Sky(altitude: altitude(at: now(context.date)))
                Canvas { canvas, size in
                    SeaScene(sky: sky, time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate, topInset: topInset).draw(in: &canvas, size: size)
                }
                // Pulling the page down shows more sky, not a gap.
                .background(alignment: .top) { sky.top.frame(height: 800).offset(y: -799) }
            }
            .frame(height: topInset + Self.seaHeight)
            .accessibilityElement()
            .accessibilityLabel("PWC Tracker")
            .accessibilityAddTraits(.isHeader)
            TimelineView(.everyMinute) { context in
                if let text = sunText(at: now(context.date)) { Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.secondary) }
            }
        }
        .task { if let found = await LastPlace.update() { place = found } }
    }

    /// Without a location, a sun that rises at six and sets at six is near enough for a picture.
    private func altitude(at date: Date) -> Double {
        if let place { return Sun.altitude(at: date, place: place) }
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hours = Double(time.hour ?? 12) + Double(time.minute ?? 0) / 60
        return 60 * sin((hours - 6) / 12 * .pi)
    }

    private func sunText(at date: Date) -> String? {
        guard let place else { return nil }
        if Sun.altitude(at: date, place: place) < -0.833 {
            return Sun.nextSunrise(after: date, at: place).map { "Sunrise \($0.formatted(date: .omitted, time: .shortened))" }
        }
        return Sun.nextSunset(after: date, at: place).map {
            let minutes = Int($0.timeIntervalSince(date) / 60)
            let left = minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
            return "Sunset \($0.formatted(date: .omitted, time: .shortened)) · \(left) left"
        }
    }

    /// With `-demo`, `-hour 13.5` shows the page at that time of day.
    private func now(_ date: Date) -> Date {
        let defaults = UserDefaults.standard
        guard ProcessInfo.processInfo.arguments.contains("-demo"), defaults.object(forKey: "hour") != nil else { return date }
        return Calendar.current.startOfDay(for: date).addingTimeInterval(defaults.double(forKey: "hour") * 3600)
    }
}

/// Where the phone last was, kept on the phone, for the time of sunset. Never asks for permission itself.
private enum LastPlace {
    private static let key = "lastPlace"

    static var saved: Coordinate? {
        guard let pair = UserDefaults.standard.array(forKey: key) as? [Double], pair.count == 2 else { return nil }
        return Coordinate(latitude: pair[0], longitude: pair[1])
    }

    static func update() async -> Coordinate? {
        guard [.authorizedWhenInUse, .authorizedAlways].contains(CLLocationManager().authorizationStatus),
              let place = try? await CurrentPlace.find() else { return nil }
        UserDefaults.standard.set([place.latitude, place.longitude], forKey: key)
        return place
    }
}

/// Colours for the height of the sun, blended so that they change slowly through the day.
private struct Sky {
    private struct Look {
        let altitude: Double
        let colors: [UInt32]
    }

    /// Top, middle and bottom of the sky, the sun, then the sea from far to near.
    private static let looks = [
        Look(altitude: -12, colors: [0x040818, 0x0E1738, 0x1B2B66, 0xFF8F4D, 0x1C2C66, 0x12275A, 0x0B4F74]),
        Look(altitude: -3, colors: [0x10163F, 0x4A2F7D, 0xC8588A, 0xFF8F4D, 0x3A3186, 0x1A3F84, 0x0A7090]),
        Look(altitude: 5, colors: [0x141B52, 0x7A3F9D, 0xFF7A59, 0xFFC875, 0x4A3C9C, 0x1D4F9E, 0x0A88A8]),
        Look(altitude: 18, colors: [0x1477D4, 0x52AAEA, 0x8FDCFF, 0xFFF6CF, 0x3F9FD8, 0x1273B8, 0x0AA5BF]),
    ]

    let altitude: Double
    let colors: [Color]
    var top: Color { colors[0] }
    /// 0 by day, 1 once it's properly dark.
    var night: Double { min(1, max(0, (-altitude - 5) / 6)) }

    init(altitude: Double) {
        self.altitude = altitude
        let looks = Self.looks
        let next = looks.firstIndex { $0.altitude > altitude } ?? looks.count - 1
        let (a, b) = (looks[max(0, next - 1)], looks[next])
        let share = a.altitude == b.altitude ? 0 : min(1, max(0, (altitude - a.altitude) / (b.altitude - a.altitude)))
        colors = zip(a.colors, b.colors).map { from, to in
            func channel(_ shift: UInt32) -> Double {
                let (x, y) = (Double((from >> shift) & 255), Double((to >> shift) & 255))
                return (x + (y - x) * share) / 255
            }
            return Color(red: channel(16), green: channel(8), blue: channel(0))
        }
    }
}

/// Drawn on a page 390 points wide and scaled to fit; y counts from under the status bar.
private struct SeaScene {
    let sky: Sky
    let time: Double
    let topInset: CGFloat

    func draw(in canvas: inout GraphicsContext, size: CGSize) {
        let scale = min(size.width / 390, 1.15)
        let middle = size.width / 2

        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: middle + CGFloat(x - 195) * scale, y: topInset + CGFloat(y)) }
        func height(_ x: Double, _ level: Double, _ swell: Double, _ phase: Double) -> Double {
            let a: Double = sin(x * 0.021 + phase) * 0.7
            let b: Double = sin(x * 0.034 - phase * 0.6) * 0.3
            return level + swell * (a + b)
        }
        func sea(_ level: Double, _ swell: Double, _ phase: Double) -> Path {
            Path { path in
                path.move(to: CGPoint(x: 0, y: size.height + 2))
                for x in stride(from: CGFloat(0), through: size.width + 8, by: 8) {
                    let across = Double((x - middle) / scale) + 195
                    let y = CGFloat(height(across, level, swell, phase))
                    path.addLine(to: CGPoint(x: x, y: topInset + y))
                }
                path.addLine(to: CGPoint(x: size.width + 8, y: size.height + 2))
                path.closeSubpath()
            }
        }

        // The page's own background shows under the last wave.
        var edge = Path(CGRect(x: -10, y: -10, width: size.width + 20, height: size.height + 20))
        edge.addPath(sea(186, 5, time * 0.8 + 5.6))
        canvas.clip(to: edge, style: FillStyle(eoFill: true))

        let colors = sky.colors
        canvas.fill(Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(Gradient(colors: Array(colors[0...2])), startPoint: .zero, endPoint: CGPoint(x: 0, y: topInset + 104)))

        func disc(_ centre: CGPoint, _ radius: Double, _ color: Color) {
            canvas.fill(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)), with: .color(color))
        }
        if sky.night > 0 {
            for i in 0..<36 {
                // Scattered, but the same every time.
                let (x, y) = (Double((i * 149 + 31) % 397) / 397, Double((i * 83 + 17) % 101) / 101)
                let twinkle = 0.65 + 0.35 * sin(time * 1.3 + Double(i))
                disc(CGPoint(x: CGFloat(x) * size.width, y: CGFloat(y) * (topInset + 80)), i % 3 == 0 ? 1.4 : 0.9, .white.opacity(sky.night * twinkle))
            }
            disc(point(92, 42), 64, Color(red: 0.62, green: 0.7, blue: 1).opacity(0.14 * sky.night))
            disc(point(92, 42), 30, Color(red: 0.91, green: 0.93, blue: 0.99).opacity(sky.night))
        }
        let sun = point(92, max(34, 96 - sky.altitude * 2.6))
        disc(sun, 76, colors[3].opacity(0.16 * (1 - sky.night)))
        disc(sun, 36, colors[3].opacity(1 - sky.night))

        canvas.fill(sea(90, 7, time * 0.5), with: .color(colors[4]))
        let surface = sea(100, 7, time * 0.7 + 1)
        canvas.fill(surface, with: .color(colors[5]))

        let name = Self.letters.applying(CGAffineTransform(translationX: point(20, 0).x, y: topInset + 142).scaledBy(x: scale, y: scale))
        canvas.fill(name, with: .color(.white.opacity(0.15)))
        canvas.drawLayer { layer in
            layer.clip(to: name)
            layer.fill(surface, with: .linearGradient(Gradient(colors: [Style.accent, Color(red: 0.2, green: 0.52, blue: 1), Style.violet]),
                                                      startPoint: point(20, 0), endPoint: point(280, 0)))
            layer.fill(sea(112, 6, time * 1.1 + 3), with: .color(.white.opacity(0.28)))
        }
        canvas.stroke(name, with: .color(.white.opacity(0.88)), lineWidth: 2)

        // Rides the swell it's drawn on.
        let slope = height(345, 100, 7, time * 0.7 + 1) - height(305, 100, 7, time * 0.7 + 1)
        let spot = point(328, height(325, 88, 7, time * 0.7 + 1))
        canvas.drawLayer { layer in
            layer.translateBy(x: spot.x, y: spot.y)
            layer.rotate(by: .radians(-0.2 + atan2(slope, 40) * 0.7))
            layer.scaleBy(x: 0.72 * scale, y: 0.72 * scale)
            layer.fill(Self.spray, with: .color(Color(red: 0.91, green: 0.98, blue: 1)))
            let dark = Color(red: 0.02, green: 0.04, blue: 0.11)
            layer.stroke(Self.ski, with: .color(Color(red: 0.66, green: 0.75, blue: 1).opacity(sky.night)), lineWidth: 3)
            layer.fill(Self.ski, with: .color(dark))
            layer.stroke(Self.handlebar, with: .color(dark), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }

        canvas.fill(sea(154, 6, time * 1.0 + 4.1), with: .color(colors[6]))
        canvas.draw(Text("TRACKER").font(.system(size: 15 * scale, weight: .heavy, design: .rounded)).tracking(12 * scale).foregroundStyle(.white),
                    at: point(201, 172))
    }

    /// "PWC" as an outline, leaning forward, with its foot at y 0.
    private static let letters: Path = {
        let plain = UIFont.systemFont(ofSize: 104, weight: .black)
        let font = UIFont(descriptor: plain.fontDescriptor.withDesign(.rounded) ?? plain.fontDescriptor, size: 104) as CTFont
        let text = Array("PWC".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: text.count)
        CTFontGetGlyphsForCharacters(font, text, &glyphs, text.count)
        var path = Path()
        var x: CGFloat = 0
        for glyph in glyphs {
            // Flipped, as type is drawn upwards.
            var lean = CGAffineTransform(a: 1, b: 0, c: 0.2, d: -1, tx: x, ty: 0)
            if let outline = CTFontCreatePathForGlyph(font, glyph, &lean) { path.addPath(Path(outline)) }
            var advance = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, [glyph], &advance, 1)
            x += advance.width - 3
        }
        return path
    }()

    private static func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private static let ski = Path { path in
        path.move(to: p(-62, 8))
        path.addCurve(to: p(-30, -7), control1: p(-58, -2), control2: p(-44, -6))
        path.addLine(to: p(-26, -15))
        path.addCurve(to: p(12, -12), control1: p(-10, -17), control2: p(4, -16))
        path.addLine(to: p(20, -20))
        path.addCurve(to: p(66, 4), control1: p(30, -18), control2: p(46, -8))
        path.addCurve(to: p(14, 18), control1: p(58, 14), control2: p(40, 18))
        path.addLine(to: p(-48, 18))
        path.addCurve(to: p(-62, 8), control1: p(-57, 18), control2: p(-62, 14))
        path.closeSubpath()
        // The rider.
        path.addEllipse(in: CGRect(x: -12.5, y: -65.5, width: 17, height: 17))
        path.move(to: p(-20, -12))
        path.addCurve(to: p(-10, -49), control1: p(-25, -30), control2: p(-20, -45))
        path.addCurve(to: p(0, -38), control1: p(-2, -50), control2: p(1, -44))
        path.addLine(to: p(9, -31))
        path.addLine(to: p(6, -26))
        path.addLine(to: p(-5, -30))
        path.addLine(to: p(-6, -22))
        path.addLine(to: p(6, -14))
        path.addLine(to: p(2, -8))
        path.closeSubpath()
    }

    private static let handlebar = Path { path in
        path.move(to: p(14, -18))
        path.addLine(to: p(6, -31))
    }

    private static let spray = Path { path in
        path.move(to: p(-54, 16))
        path.addCurve(to: p(-86, -6), control1: p(-66, 10), control2: p(-74, 0))
        path.addCurve(to: p(-76, 13), control1: p(-80, 2), control2: p(-78, 8))
        path.addCurve(to: p(-100, 15), control1: p(-84, 11), control2: p(-92, 12))
        path.addCurve(to: p(-50, 24), control1: p(-84, 18), control2: p(-70, 24))
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: -92.4, y: -14.4, width: 4.8, height: 4.8))
        path.addEllipse(in: CGRect(x: -81.8, y: -17.8, width: 3.6, height: 3.6))
    }
}
