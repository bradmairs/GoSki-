import Foundation

/// Puts photos on a ride's route by when they were taken.
public enum PhotoPins {
    public struct Photo: Hashable, Identifiable, Sendable {
        public let id: String
        public let time: Date

        public init(id: String, time: Date) {
            self.id = id
            self.time = time
        }
    }

    /// Photos taken in about the same place.
    public struct Pin: Hashable, Identifiable, Sendable {
        public let place: Coordinate
        public var photos: [Photo]
        public var id: String { photos[0].id }
    }

    /// `reach` is how close in metres photos share a pin. Without a route there's nowhere to put them.
    public static func pins(_ photos: [Photo], on track: [TrackPoint], within reach: Double) -> [Pin] {
        guard !track.isEmpty else { return [] }
        var pins: [Pin] = []
        for photo in photos.sorted(by: { ($0.time, $0.id) < ($1.time, $1.id) }) {
            guard let place = place(at: photo.time, on: track) else { continue }
            if let index = pins.firstIndex(where: { $0.place.distance(to: place) < reach }) {
                pins[index].photos.append(photo)
            } else {
                pins.append(Pin(place: place, photos: [photo]))
            }
        }
        return pins
    }

    /// Between the points on either side, or the nearer one if there was a gap.
    static func place(at time: Date, on track: [TrackPoint]) -> Coordinate? {
        var (low, high) = (0, track.count)
        while low < high {
            let middle = (low + high) / 2
            if track[middle].time < time { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return track.first?.coordinate }
        guard low < track.count else { return track.last?.coordinate }
        let (a, b) = (track[low - 1], track[low])
        let gap = b.time.timeIntervalSince(a.time)
        guard gap > 0, gap < 30, a.segment == b.segment else {
            return time.timeIntervalSince(a.time) < b.time.timeIntervalSince(time) ? a.coordinate : b.coordinate
        }
        let part = time.timeIntervalSince(a.time) / gap
        return Coordinate(latitude: a.coordinate.latitude + (b.coordinate.latitude - a.coordinate.latitude) * part,
                          longitude: a.coordinate.longitude + (b.coordinate.longitude - a.coordinate.longitude) * part)
    }
}
