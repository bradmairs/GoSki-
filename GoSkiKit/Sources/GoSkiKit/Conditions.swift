import Foundation

/// Wind, weather and sea state from Open-Meteo.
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
    public var uvIndex: Double?
    /// The sky, as a WMO weather code.
    public var skyCode: Int?
    public var isDay = true
    /// The forecast around now, in the forecast's own steps.
    public var windForecast: [WindHour] = []

    public struct WindHour: Sendable, Equatable, Identifiable {
        public var time: Date
        public var speed: Double
        public var id: Date { time }

        public init(time: Date, speed: Double) {
            self.time = time
            self.speed = speed
        }
    }

    public init(windSpeed: Double) { self.windSpeed = windSpeed }

    /// Where the wind comes from, to the sixteen points forecasts use.
    public var windPoint: String? {
        let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        return windDirection.map { points[Int((Angle.normalized($0) / 22.5).rounded()) % 16] }
    }

    /// The wind's name on the Beaufort scale.
    public var windName: String {
        let names = ["Calm", "Light air", "Light breeze", "Gentle breeze", "Moderate breeze", "Fresh breeze", "Strong breeze",
                     "Near gale", "Gale", "Strong gale", "Storm", "Violent storm", "Hurricane force"]
        return names[[0.3, 1.6, 3.4, 5.5, 8, 10.8, 13.9, 17.2, 20.8, 24.5, 28.5, 32.7].filter { windSpeed >= $0 }.count]
    }

    /// Wind on the hour by the local clock, from the current hour. The forecast has whole hours in UTC, which fall on the
    /// half hour in places like South Australia, so this reads between them.
    public func hourlyWind(from now: Date, count: Int = 7, calendar: Calendar = .current) -> [WindHour] {
        guard let first = calendar.dateInterval(of: .hour, for: now)?.start else { return [] }
        return (0..<count).compactMap { step in
            let time = first.addingTimeInterval(Double(step) * 3600)
            guard let after = windForecast.firstIndex(where: { $0.time >= time }) else { return nil }
            let next = windForecast[after]
            if next.time == time { return next }
            guard after > 0 else { return nil }
            let last = windForecast[after - 1]
            // A hole in the forecast isn't filled in.
            guard next.time.timeIntervalSince(last.time) <= 3600 else { return nil }
            let share = time.timeIntervalSince(last.time) / next.time.timeIntervalSince(last.time)
            return WindHour(time: time, speed: last.speed + (next.speed - last.speed) * share)
        }
    }

    /// A rough guide for a recreational rider, not a safety decision.
    public var rating: Rating {
        let wind = Self.rating(wind: max(windSpeed, (windGusts ?? 0) * 0.75))
        let waves = waveHeight ?? 0
        if wind == .poor || waves >= 1.5 { return .poor }
        if wind == .caution || waves >= 0.7 { return .caution }
        return .good
    }

    public static func rating(wind: Double) -> Rating { wind >= 10.5 ? .poor : wind >= 6.5 ? .caution : .good }

    /// Coordinates are rounded to ~1 km so the service never sees an exact position.
    public static func urls(near place: Coordinate) -> (weather: URL, marine: URL) {
        let at = String(format: "latitude=%.2f&longitude=%.2f", place.latitude, place.longitude)
        return (
            URL(string: "https://api.open-meteo.com/v1/forecast?\(at)&current=temperature_2m,wind_speed_10m,wind_gusts_10m,wind_direction_10m,weather_code,is_day,uv_index&hourly=wind_speed_10m&past_hours=2&forecast_hours=9&timeformat=unixtime&wind_speed_unit=ms")!,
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
        uvIndex = w["uv_index"]?.number
        skyCode = w["weather_code"]?.number.map { Int($0) }
        isDay = w["is_day"]?.number != 0
        struct Forecast: Decodable {
            struct Hourly: Decodable {
                var time: [Double]
                var wind_speed_10m: [Double?]
            }
            var hourly: Hourly
        }
        // Worth showing the rest without it.
        if let hourly = try? JSONDecoder().decode(Forecast.self, from: weather).hourly {
            windForecast = zip(hourly.time, hourly.wind_speed_10m).compactMap { time, speed in
                speed.map { WindHour(time: Date(timeIntervalSince1970: time), speed: $0) }
            }
        }
        let m = marine.flatMap { try? JSONDecoder().decode(Response.self, from: $0).current } ?? [:]
        waveHeight = m["wave_height"]?.number
        wavePeriod = m["wave_period"]?.number
        waterTemperature = m["sea_surface_temperature"]?.number
    }
}
