import Foundation
import GoSkiKit
import Observation

/// Loads only once the rider has asked for it, because it sends an approximate location to Open-Meteo.
@MainActor
@Observable
final class ConditionsLoader {
    enum Phase { case idle, loading, loaded(Conditions, Date?), failed(String) }

    /// Kept between visits to the page.
    static let shared = ConditionsLoader()

    private(set) var phase = Phase.idle
    private(set) var placeName = ""
    private(set) var updated = Date.distantPast
    /// Whether to keep the weather up to date without being asked each time.
    var isOn = UserDefaults.standard.bool(forKey: "showsWeather") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "showsWeather")
            if !isOn {
                loading?.cancel()
                loading = nil
                phase = .idle
            }
        }
    }
    @ObservationIgnored private var tried = Date.distantPast
    @ObservationIgnored private var loading: Task<Void, Never>?

    func load(using recorder: RideRecorder) {
        guard loading == nil else { return }
        // Keep showing what's there, unless it's too old to go by.
        if case .loaded = phase, Date.now.timeIntervalSince(updated) < 2 * 3600 {} else { phase = .loading }
        tried = .now
        recorder.requestLocationPermission()
        loading = Task {
            let result = await fetch()
            guard !Task.isCancelled else { return }
            loading = nil
            if case .failed = result, case .loaded = phase { return }
            if case .loaded = result { updated = .now }
            phase = result
        }
    }

    /// For a page that's open: loads again once the weather is a quarter of an hour old.
    func refresh(using recorder: RideRecorder) {
        guard isOn, AppModel.demoScreen == nil, Date.now.timeIntervalSince(updated) > 15 * 60,
              // Without a signal, not every minute.
              Date.now.timeIntervalSince(tried) > 3 * 60 else { return }
        load(using: recorder)
    }

    private func fetch() async -> Phase {
        do {
            let place = try await CurrentPlace.find()
            let urls = Conditions.urls(near: place)
            async let marine = try? URLSession.shared.data(from: urls.marine).0
            let weather = try await URLSession.shared.data(from: urls.weather).0
            let conditions = try Conditions(weather: weather, marine: await marine)
            #if os(iOS)
            placeName = await PlaceNames.name(of: place) ?? ""
            #endif
            return .loaded(conditions, Sun.nextSunset(after: .now, at: place))
        } catch is CurrentPlace.Unavailable {
            return .failed("PWC Tracker needs your location to look up local conditions.")
        } catch {
            return .failed("Couldn't load conditions.")
        }
    }

    #if os(iOS)
    /// Made-up weather, for a picture of the card.
    static let sample = {
        let loader = ConditionsLoader()
        loader.showDemo()
        return loader
    }()

    func showDemo() {
        var conditions = Conditions(windSpeed: 3.2)
        conditions.windGusts = 5.4
        conditions.windDirection = 158
        conditions.airTemperature = 24
        conditions.skyCode = 1
        conditions.uvIndex = 7
        conditions.waveHeight = 0.3
        conditions.waterTemperature = 21
        let hour = Calendar.current.dateInterval(of: .hour, for: .now)!.start
        conditions.windForecast = [3.2, 3.6, 4.4, 5.3, 6.8, 7.7, 6.1].enumerated().map {
            Conditions.WindHour(time: hour.addingTimeInterval(Double($0) * 3600), speed: $1)
        }
        placeName = "Miami Beach"
        updated = .now
        phase = .loaded(conditions, nil)
    }
    #endif
}
