import CoreLocation
import GoSkiKit

enum PlaceNames {
    /// Asks Apple what a place is called. "" if it has no name; nil if it couldn't ask, so try another time.
    static func name(of place: Coordinate) async -> String? {
        do {
            let found = try await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: place.latitude, longitude: place.longitude))
            guard let spot = found.first else { return "" }
            return RideName.place(water: spot.inlandWater, town: spot.locality, suburb: spot.subLocality, district: spot.subAdministrativeArea,
                                  sea: spot.ocean, region: spot.administrativeArea) ?? ""
        } catch let error as CLError where error.code == .geocodeFoundNoResult {
            return ""
        } catch {
            return nil
        }
    }
}
