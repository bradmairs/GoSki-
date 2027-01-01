import GoSkiKit
import SwiftUI

extension Style {
    static let deep = Color(red: 0.01, green: 0.04, blue: 0.11)
    static let violet = Color(red: 0.48, green: 0.36, blue: 1.0)
    static let brand = LinearGradient(colors: [accent, Color(red: 0.16, green: 0.52, blue: 1.0), violet], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Dark water with two soft glows. Sits behind every screen.
struct OceanBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Style.deep, Color(red: 0.01, green: 0.12, blue: 0.2)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Style.accent.opacity(0.28), .clear], center: .topTrailing, startRadius: 0, endRadius: 380)
            RadialGradient(colors: [Style.violet.opacity(0.24), .clear], center: .bottomLeading, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Rolling swell. Holds still when Reduce Motion is on or the watch face is dimmed.
struct Waves: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || isDimmed)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Wave(phase: t * 0.7, height: 0.16, level: 0.42).fill(Style.violet.opacity(0.35))
                Wave(phase: t * 1.0 + 2, height: 0.13, level: 0.55).fill(Style.accent.opacity(0.35))
                Wave(phase: t * 1.4 + 4, height: 0.10, level: 0.70).fill(Style.accent.opacity(0.55))
            }
        }
        .accessibilityHidden(true)
    }

    private struct Wave: Shape {
        var phase: Double
        var height: Double
        var level: Double

        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                for step in 0...50 {
                    let x = Double(step) / 50
                    let swell: Double = sin(x * 8.2 + phase) * 0.7
                    let chop: Double = sin(x * 13.2 - phase * 0.6) * 0.3
                    let y: Double = level + height * (swell + chop)
                    path.addLine(to: CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height))
                }
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}

/// 270° speed dial with a glowing sweep and a marker at the ride's top speed.
struct SpeedDial: View {
    var speed: Double
    var topSpeed: Double
    var fullScale: Double
    var lineWidth: CGFloat

    var body: some View {
        let scale = max(fullScale, topSpeed, 1)
        let fraction = min(1, max(0, speed / scale))
        let sweep = AngularGradient(colors: [Style.accent, .blue, Style.violet, .pink, Style.danger], center: .center, startAngle: .degrees(0), endAngle: .degrees(270))
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            Circle().trim(from: 0, to: 0.75 * fraction)
                .stroke(sweep, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .shadow(color: Style.accent.opacity(0.7), radius: lineWidth * 0.6)
            if topSpeed > 0 {
                let mark = 0.75 * topSpeed / scale
                Circle().trim(from: max(0, mark - 0.004), to: mark)
                    .stroke(.white, style: StrokeStyle(lineWidth: lineWidth * 1.4))
            }
        }
        .rotationEffect(.degrees(135))
        .padding(lineWidth)
        .animation(.smooth(duration: 0.9), value: speed)
        .accessibilityHidden(true)
    }
}

struct BrandButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.bold)
            .foregroundStyle(.white)
            .background(Style.brand, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
            .shadow(color: Style.accent.opacity(0.45), radius: 14, y: 4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.snappy, value: configuration.isPressed)
    }
}

extension View {
    func glassCard(_ radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.1)))
    }
}
