import Foundation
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
                let place = try await CurrentPlace.find()
                let urls = Conditions.urls(near: place)
                async let marine = try? URLSession.shared.data(from: urls.marine).0
                let weather = try await URLSession.shared.data(from: urls.weather).0
                phase = .loaded(try Conditions(weather: weather, marine: await marine), Sun.nextSunset(after: .now, at: place))
            } catch is CurrentPlace.Unavailable {
                phase = .failed("PWC Tracker needs your location to look up local conditions.")
            } catch {
                phase = .failed("Couldn't load conditions.")
            }
        }
    }
}
