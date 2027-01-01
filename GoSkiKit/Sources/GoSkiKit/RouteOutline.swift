import Foundation

/// A ride's route in a few hundred bytes, small enough for the logbook to keep every ride's in memory.
/// Written as Google's encoded polyline, to about a metre, with ";" where the recording broke off.
public struct RouteOutline: Hashable, Sendable {
    /// Lines of at least one point each.
    public let lines: [[Coordinate]]

    public var start: Coordinate? { lines.first?.first }
    public var isEmpty: Bool { lines.isEmpty }

    public init(_ track: [TrackPoint], limit: Int = 150) {
        var lines: [[Coordinate]] = []
        var segment: Int?
        // Plenty for the shape, and a six-hour ride stays quick.
        for point in Analysis.thinned(track, limit: 3000) {
            if point.segment == segment { lines[lines.count - 1].append(point.coordinate) } else { lines.append([point.coordinate]) }
            segment = point.segment
        }
        // Looser until it fits. Breaks can't be dropped, so give up in the end on a ride with very many.
        var tolerance = 4.0
        var result = lines
        while result.reduce(0, { $0 + $1.count }) > limit, tolerance < 5000 {
            result = lines.map { Self.simplified($0, tolerance: tolerance) }
            tolerance *= 1.5
        }
        self.lines = result
    }

    /// Douglas–Peucker: drops the points that lie within `tolerance` metres of the line without them.
    private static func simplified(_ line: [Coordinate], tolerance: Double) -> [Coordinate] {
        guard line.count > 2 else { return line }
        var keeps = Array(repeating: false, count: line.count)
        keeps[0] = true
        keeps[line.count - 1] = true
        var open = [(0, line.count - 1)]
        while let (first, last) = open.popLast() {
            guard last - first > 1 else { continue }
            var (furthest, distance) = (first, tolerance)
            for i in (first + 1)..<last {
                let d = Self.distance(from: line[i], to: line[first], line[last])
                if d > distance { (furthest, distance) = (i, d) }
            }
            guard furthest != first else { continue }
            keeps[furthest] = true
            open.append((first, furthest))
            open.append((furthest, last))
        }
        return line.indices.filter { keeps[$0] }.map { line[$0] }
    }

    /// Metres from a place to the nearest part of the route.
    public func distance(to place: Coordinate) -> Double {
        lines.reduce(.infinity) { nearest, line in
            guard line.count > 1 else { return min(nearest, Self.distance(from: place, to: line[0], line[0])) }
            return zip(line, line.dropFirst()).reduce(nearest) { min($0, Self.distance(from: place, to: $1.0, $1.1)) }
        }
    }

    /// Metres from a place to the line between two others, on a flat map centred on the place.
    private static func distance(from place: Coordinate, to a: Coordinate, _ b: Coordinate) -> Double {
        let metres = Coordinate.earthRadius * .pi / 180
        let squeeze = cos(place.latitude.radians)
        func flat(_ c: Coordinate) -> (x: Double, y: Double) {
            // The short way round, for a ride across the 180th meridian.
            let east = (c.longitude - place.longitude).remainder(dividingBy: 360)
            return (east * squeeze * metres, (c.latitude - place.latitude) * metres)
        }
        let (p, q) = (flat(a), flat(b))
        let (dx, dy) = (q.x - p.x, q.y - p.y)
        let length = dx * dx + dy * dy
        let along = length > 0 ? min(1, max(0, -(p.x * dx + p.y * dy) / length)) : 0
        return hypot(p.x + along * dx, p.y + along * dy)
    }
}

extension RouteOutline: Codable {
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        lines = text.utf8.split(separator: UInt8(ascii: ";")).map(Self.decode).filter { !$0.isEmpty }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(lines.map(Self.encode).joined(separator: ";"))
    }

    private static func encode(_ line: [Coordinate]) -> String {
        var bytes: [UInt8] = []
        var (lat, lon) = (0, 0)
        func add(_ change: Int) {
            var value = change < 0 ? ~(change << 1) : change << 1
            while value >= 0x20 {
                bytes.append(UInt8(0x20 | (value & 0x1f)) + 63)
                value >>= 5
            }
            bytes.append(UInt8(value) + 63)
        }
        for c in line {
            let (newLat, newLon) = (Int((c.latitude * 1e5).rounded()), Int((c.longitude * 1e5).rounded()))
            add(newLat - lat)
            add(newLon - lon)
            (lat, lon) = (newLat, newLon)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Stops at anything it can't read.
    private static func decode(_ bytes: Substring.UTF8View.SubSequence) -> [Coordinate] {
        var numbers: [Int] = []
        var (value, shift) = (0, 0)
        for byte in bytes {
            guard (63...126).contains(byte), shift < 60 else { break }
            let part = Int(byte) - 63
            value |= (part & 0x1f) << shift
            shift += 5
            if part < 0x20 {
                numbers.append(value & 1 == 1 ? ~(value >> 1) : value >> 1)
                (value, shift) = (0, 0)
            }
        }
        var (lat, lon) = (0, 0)
        return stride(from: 0, to: numbers.count - 1, by: 2).map { i in
            lat &+= numbers[i]
            lon &+= numbers[i + 1]
            return Coordinate(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5)
        }
    }
}
