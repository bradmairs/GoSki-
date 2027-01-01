import Foundation

/// Wind and sea state from Open-Meteo.
public struct Conditions: Sendable, Equatable {
    public enum Rating: String, Sendable { case good = "Good to go", caution = "Take care", poor = "Rough out there" }

    public var airTemperature: Double?
    public var windSpeed: Double
    public var windGusts: Double?
    /// Direction the wind comes from.
    public var windDirection: Double?
    public var waveHeight: Double?
    public var wavePeriod: Double?
    public var waterTemperature: Double?

    /// A rough guide for a recreational rider, not a safety decision.
    public var rating: Rating {
        let wind = max(windSpeed, (windGusts ?? 0) * 0.75)
        let waves = waveHeight ?? 0
        if wind >= 10.5 || waves >= 1.5 { return .poor }
        if wind >= 6.5 || waves >= 0.7 { return .caution }
        return .good
    }

    /// Coordinates are rounded to ~1 km so the service never sees an exact position.
    public static func urls(near place: Coordinate) -> (weather: URL, marine: URL) {
        let at = String(format: "latitude=%.2f&longitude=%.2f", place.latitude, place.longitude)
        return (
            URL(string: "https://api.open-meteo.com/v1/forecast?\(at)&current=temperature_2m,wind_speed_10m,wind_gusts_10m,wind_direction_10m&wind_speed_unit=ms")!,
            URL(string: "https://marine-api.open-meteo.com/v1/marine?\(at)&current=wave_height,wave_period,sea_surface_temperature")!
        )
    }

    /// `marine` is optional because lakes and rivers have no marine data.
    public init(weather: Data, marine: Data?) throws {
        struct Response: Decodable { var current: [String: Value] }
        /// `current` mixes numbers with a timestamp string and nulls.
        struct Value: Decodable {
            var number: Double?
            init(from decoder: Decoder) throws { number = try? decoder.singleValueContainer().decode(Double.self) }
        }
        let w = try JSONDecoder().decode(Response.self, from: weather).current
        guard let wind = w["wind_speed_10m"]?.number else { throw CocoaError(.coderValueNotFound) }
        windSpeed = wind
        airTemperature = w["temperature_2m"]?.number
        windGusts = w["wind_gusts_10m"]?.number
        windDirection = w["wind_direction_10m"]?.number
        let m = marine.flatMap { try? JSONDecoder().decode(Response.self, from: $0).current } ?? [:]
        waveHeight = m["wave_height"]?.number
        wavePeriod = m["wave_period"]?.number
        waterTemperature = m["sea_surface_temperature"]?.number
    }
}
