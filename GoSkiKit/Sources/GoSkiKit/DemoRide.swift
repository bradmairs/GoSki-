import Foundation

/// A synthetic but plausible ride, run through the real engine. Used by previews, screenshots and tests.
public enum DemoRide {
    public static func make(start: Date, settings: RideSettings = RideSettings(), minutes: Int = 24, seed: UInt64 = 7) -> Ride {
        let seconds = minutes * 60
        return engine(start: start, settings: settings, seconds: seconds, seed: seed).ride(endingAt: start.addingTimeInterval(Double(seconds)))
    }

    /// An engine that has just ridden for `seconds`, as if still out on the water.
    public static func engine(start: Date, settings: RideSettings = RideSettings(), seconds: Int, seed: UInt64 = 7) -> RideEngine {
        var random = SplitMix(state: seed)
        let engine = RideEngine(settings: settings, source: .watch, start: start, fuelFraction: 0.9)
        var position = Coordinate(latitude: 25.7617, longitude: -80.1400)
        var (speed, course) = (0.0, 20.0)
        for t in 0..<seconds {
            let time = start.addingTimeInterval(Double(t))
            let phase = t % 180
            let target: Double = switch phase {
            case 0..<20: 0.8
            case 20..<80: 20 + 6 * Double((t / 180) % 2)
            case 80..<115: 11
            case 115..<160: 17
            default: 4
            }
            speed += min(3, max(-4, target - speed)) + Double.random(in: -0.3...0.3, using: &random)
            speed = max(0, speed)
            let rate: Double = (85..<110).contains(phase) ? ((t / 180) % 2 == 0 ? 20 : -18) : Double.random(in: -2...2, using: &random)
            course = Angle.normalized(course + rate)
            position = position.moved(metres: speed, bearing: course)
            engine.ingest(LocationFix(time: time, coordinate: position, speed: speed, course: course, horizontalAccuracy: 5))

            let jumping = phase == 50 || phase == 135
            let airSamples = jumping ? 20 + (t / 180) * 3 : 0
            for i in 0..<50 {
                let g: Double = if i < airSamples { 0.15 } else if jumping, i < airSamples + 3 { 2.6 } else {
                    1 + Double.random(in: -0.02...0.02, using: &random) * speed
                }
                engine.ingest(MotionSample(time: time.addingTimeInterval(Double(i) / 50), g: g))
            }
            if t % 5 == 0 {
                engine.ingest(heartRate: 92 + speed * 2.6 + 12 * sin(Double(t) / 90), at: time)
                engine.update(activeEnergy: Double(t) * 0.11)
            }
        }
        return engine
    }

    /// Laps of an oval, each a little faster than the last but one. The start line is set on the first pass.
    public static func laps(start: Date, settings base: RideSettings = RideSettings(), seconds: Int = 400) -> RideEngine {
        var settings = base
        settings.mode = .laps
        let engine = RideEngine(settings: settings, source: .watch, start: start)
        var position = Coordinate(latitude: 25.7617, longitude: -80.1000)
        var (course, speed, turned) = (0.0, 0.0, 0.0)
        for t in 0..<seconds {
            let lap = Int(turned / 360)
            let pace = [15.0, 17, 16, 18.5, 17.5, 19][lap % 6]
            let straight = t % 24 < 11
            speed += min(3, max(-3, (straight ? pace + 3 : pace) - speed))
            if !straight { course += 13.85; turned += 13.85 }
            position = position.moved(metres: speed, bearing: course)
            let time = start.addingTimeInterval(Double(t))
            engine.ingest(LocationFix(time: time, coordinate: position, speed: speed, course: Angle.normalized(course), horizontalAccuracy: 5))
            if t % 5 == 0 { engine.ingest(heartRate: 120 + speed * 2, at: time) }
            if t == 8, settings.course == nil { engine.setStartLine(at: time) }
        }
        return engine
    }

    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
}
