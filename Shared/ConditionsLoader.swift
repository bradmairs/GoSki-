import CoreLocation
import GoSkiKit
import Observation

/// Loads only when asked, because it sends an approximate location to Open-Meteo.
@MainActor
@Observable
final class ConditionsLoader {
    enum Phase { case idle, loading, loaded(Conditions, Date?), failed(String) }

    private(set) var phase = Phase.idle

    func load(using recorder: RideRecorder) {
        phase = .loading
        recorder.requestLocationPermission()
        Task {
            do {
                let place = try await currentPlace()
                let urls = Conditions.urls(near: place)
                async let marine = try? URLSession.shared.data(from: urls.marine).0
                let weather = try await URLSession.shared.data(from: urls.weather).0
                phase = .loaded(try Conditions(weather: weather, marine: await marine), Sun.nextSunset(after: .now, at: place))
            } catch is LocationError {
                phase = .failed("PWC Tracker needs your location to look up local conditions.")
            } catch {
                phase = .failed("Couldn't load conditions.")
            }
        }
    }

    private struct LocationError: Error {}

    private func currentPlace() async throws -> Coordinate {
        try await withThrowingTaskGroup(of: Coordinate.self) { group in
            group.addTask {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if let c = update.location?.coordinate { return Coordinate(latitude: c.latitude, longitude: c.longitude) }
                }
                throw LocationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                throw LocationError()
            }
            defer { group.cancelAll() }
            guard let place = try await group.next() else { throw LocationError() }
            return place
        }
    }
}
