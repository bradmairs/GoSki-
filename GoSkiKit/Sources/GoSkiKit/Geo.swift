import Foundation

public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var mapsURL: URL {
        let at = String(format: "%.5f,%.5f", latitude, longitude)
        return URL(string: "https://maps.apple.com/?ll=\(at)&q=\(at)")!
    }

    /// To about a centimetre.
    var rounded: Coordinate { Coordinate(latitude: latitude.rounded(places: 7), longitude: longitude.rounded(places: 7)) }

    static let earthRadius = 6_371_000.0

    public func distance(to other: Coordinate) -> Double {
        let (lat1, lat2) = (latitude.radians, other.latitude.radians)
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude).radians
        let a = pow(sin(dLat / 2), 2) + cos(lat1) * cos(lat2) * pow(sin(dLon / 2), 2)
        return 2 * Self.earthRadius * asin(min(1, a.squareRoot()))
    }

    /// Initial bearing in degrees, 0..<360 clockwise from true north.
    public func bearing(to other: Coordinate) -> Double {
        let (lat1, lat2) = (latitude.radians, other.latitude.radians)
        let dLon = (other.longitude - longitude).radians
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return Angle.normalized(atan2(y, x).degrees)
    }

    public func moved(metres: Double, bearing: Double) -> Coordinate {
        let d = metres / Self.earthRadius
        let (b, lat1) = (bearing.radians, latitude.radians)
        let lat2 = asin(sin(lat1) * cos(d) + cos(lat1) * sin(d) * cos(b))
        let lon2 = longitude.radians + atan2(sin(b) * sin(d) * cos(lat1), cos(d) - sin(lat1) * sin(lat2))
        return Coordinate(latitude: lat2.degrees, longitude: lon2.degrees)
    }
}

public enum Angle {
    /// 0..<360
    public static func normalized(_ degrees: Double) -> Double {
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Shortest signed turn from `a` to `b`, in -180..<180. Positive is clockwise (starboard).
    public static func difference(from a: Double, to b: Double) -> Double {
        normalized(b - a + 180) - 180
    }

    public static func compassPoint(_ degrees: Double) -> String {
        let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return points[Int((normalized(degrees) / 45).rounded()) % 8]
    }
}

extension Double {
    func rounded(places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }

    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}
