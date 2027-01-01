import Foundation

public enum Sun {
    /// Next sunset after `date` (within ~24h), or nil in polar day/night.
    /// Standard sunrise-equation approximation; good to a couple of minutes at ordinary latitudes.
    public static func nextSunset(after date: Date, at place: Coordinate) -> Date? {
        let julian = date.timeIntervalSince1970 / 86400 + 2_440_587.5
        let base = (julian - 2_451_545.0 + place.longitude / 360).rounded()
        for day in [base - 1, base, base + 1] {
            if let set = sunset(solarDay: day, at: place), set > date { return set }
        }
        return nil
    }

    private static func sunset(solarDay n: Double, at place: Coordinate) -> Date? {
        let meanNoon = n - place.longitude / 360
        let anomaly = Angle.normalized(357.5291 + 0.98560028 * meanNoon)
        let m = anomaly.radians
        let centre = 1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m)
        let ecliptic = Angle.normalized(anomaly + centre + 180 + 102.9372).radians
        let transit = 2_451_545.0 + meanNoon + 0.0053 * sin(m) - 0.0069 * sin(2 * ecliptic)
        let sinDeclination = sin(ecliptic) * sin(23.44.radians)
        let cosDeclination = cos(asin(sinDeclination))
        let lat = place.latitude.radians
        let cosHour = (sin((-0.833).radians) - sin(lat) * sinDeclination) / (cos(lat) * cosDeclination)
        guard abs(cosHour) <= 1 else { return nil }
        let set = transit + acos(cosHour).degrees / 360
        return Date(timeIntervalSince1970: (set - 2_440_587.5) * 86400)
    }
}
