import Foundation

public enum Sun {
    /// Next sunset after `date` (within ~24h), or nil in polar day/night.
    /// Standard sunrise-equation approximation; good to a couple of minutes at ordinary latitudes.
    public static func nextSunset(after date: Date, at place: Coordinate) -> Date? { next(rising: false, after: date, at: place) }

    /// Next sunrise after `date`, on the same terms.
    public static func nextSunrise(after date: Date, at place: Coordinate) -> Date? { next(rising: true, after: date, at: place) }

    /// How high the sun is, in degrees. Negative below the horizon.
    public static func altitude(at date: Date, place: Coordinate) -> Double {
        let noon = noon(solarDay: solarDay(of: date, at: place), at: place)
        let hour = ((julian(date) - noon.time) * 360).radians
        let lat = place.latitude.radians
        let height = sin(lat) * noon.sinDeclination + cos(lat) * cos(asin(noon.sinDeclination)) * cos(hour)
        return asin(min(1, max(-1, height))).degrees
    }

    private static func julian(_ date: Date) -> Double { date.timeIntervalSince1970 / 86400 + 2_440_587.5 }

    private static func solarDay(of date: Date, at place: Coordinate) -> Double {
        (julian(date) - 2_451_545.0 + place.longitude / 360).rounded()
    }

    private static func next(rising: Bool, after date: Date, at place: Coordinate) -> Date? {
        let base = solarDay(of: date, at: place)
        for day in [base - 1, base, base + 1] {
            if let time = crossing(rising: rising, solarDay: day, at: place), time > date { return time }
        }
        return nil
    }

    private static func noon(solarDay n: Double, at place: Coordinate) -> (time: Double, sinDeclination: Double) {
        let meanNoon = n - place.longitude / 360
        let anomaly = Angle.normalized(357.5291 + 0.98560028 * meanNoon)
        let m = anomaly.radians
        let centre = 1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m)
        let ecliptic = Angle.normalized(anomaly + centre + 180 + 102.9372).radians
        return (2_451_545.0 + meanNoon + 0.0053 * sin(m) - 0.0069 * sin(2 * ecliptic), sin(ecliptic) * sin(23.44.radians))
    }

    private static func crossing(rising: Bool, solarDay n: Double, at place: Coordinate) -> Date? {
        let noon = noon(solarDay: n, at: place)
        let lat = place.latitude.radians
        let cosHour = (sin((-0.833).radians) - sin(lat) * noon.sinDeclination) / (cos(lat) * cos(asin(noon.sinDeclination)))
        guard abs(cosHour) <= 1 else { return nil }
        let half = acos(cosHour).degrees / 360
        return Date(timeIntervalSince1970: (noon.time + (rising ? -half : half) - 2_440_587.5) * 86400)
    }
}
