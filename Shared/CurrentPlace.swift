import CoreLocation
import GoSkiKit

enum CurrentPlace {
    struct Unavailable: LocalizedError {
        var errorDescription: String? { "Your location isn't available right now." }
    }

    /// One fix, for use outside a ride. Gives up after 20 seconds.
    static func find() async throws -> Coordinate {
        try await withThrowingTaskGroup(of: Coordinate.self) { group in
            group.addTask {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if let c = update.location?.coordinate { return Coordinate(latitude: c.latitude, longitude: c.longitude) }
                }
                throw Unavailable()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                throw Unavailable()
            }
            defer { group.cancelAll() }
            guard let place = try await group.next() else { throw Unavailable() }
            return place
        }
    }
}
