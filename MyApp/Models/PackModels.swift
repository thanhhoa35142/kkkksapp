import CoreLocation
import Foundation

/// `GET /v1/packs` — cities the app has data for.
struct CityPack: Decodable, Identifiable, Hashable {
    let slug: String
    let name: String
    let country: String
    let tz: String
    let center: [Double] // [lon, lat]
    let bbox: [Double]   // [west, south, east, north]
    let activeSpots: Int
    /// The real city centre (a landmark or the city's own point). Absent until
    /// the backend has one for this pack; `center` above is then the only point.
    var cityCenter: LatLon?
    /// Landmark name per language ("Dam Square", "Dam"...). Absent when the
    /// centre is just the city point.
    var centerLabel: [String: String]?
    /// Median distance of the pack's spots to `cityCenter`, in km. A large value
    /// means the centre is a weak anchor.
    var spreadKm: Double?

    struct LatLon: Decodable, Hashable {
        let lat: Double
        let lon: Double
    }

    var id: String { slug }

    /// The real centre when known, else the old point inside the pack.
    var coordinate: CLLocationCoordinate2D? {
        if let cityCenter {
            return CLLocationCoordinate2D(latitude: cityCenter.lat, longitude: cityCenter.lon)
        }
        guard center.count >= 2 else { return nil }
        return CLLocationCoordinate2D(latitude: center[1], longitude: center[0])
    }

    /// True when `coordinate` is inside the pack's bounding box.
    func contains(_ point: CLLocationCoordinate2D) -> Bool {
        guard bbox.count >= 4 else { return false }
        return point.longitude >= bbox[0] && point.longitude <= bbox[2]
            && point.latitude >= bbox[1] && point.latitude <= bbox[3]
    }

    var countryName: String {
        Locale.current.localizedString(forRegionCode: country) ?? country
    }
}

struct CityPackList: Decodable {
    let items: [CityPack]
}
