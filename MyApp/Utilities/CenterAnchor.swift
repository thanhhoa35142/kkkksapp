import CoreLocation
import Foundation

/// "1.8 km from Dam Square": where a spot is relative to the city's real centre.
///
/// The label is only shown when it helps and is true:
/// - the pack has a real `cityCenter` (not just the old point inside it);
/// - the pack is compact: `spreadKm` (median spot distance to the centre) is at
///   most `maxSpreadKm`. In a sprawling city (Denver 15 km, Los Angeles) "from
///   the centre" says little, so the plain distance stays;
/// - the user is not near: their location is unknown, or more than
///   `nearCenterMeters` from the centre. A user standing in the city reads
///   distances from where they are.
enum CenterAnchor {
    /// Spread above which the centre is a weak anchor (the content brief uses the same 8 km).
    static let maxSpreadKm = 8.0
    /// Closer than this to the centre = "in the city": no label.
    static let nearCenterMeters = 10_000.0

    static func applies(to pack: CityPack, userLocation: CLLocationCoordinate2D?) -> Bool {
        guard pack.cityCenter != nil, let center = pack.coordinate,
              let spread = pack.spreadKm, spread <= maxSpreadKm else { return false }
        guard let userLocation else { return true }
        return userLocation.distanceMeters(to: center) > nearCenterMeters
    }

    /// The landmark name in the device language, falling back to English; nil
    /// when the pack has none (then the text says "city center").
    static func label(for pack: CityPack, languageCode: String? = Locale.current.language.languageCode?.identifier) -> String? {
        guard let labels = pack.centerLabel, !labels.isEmpty else { return nil }
        if let languageCode, let value = labels[languageCode], !value.isEmpty { return value }
        if let value = labels["en"], !value.isEmpty { return value }
        return nil
    }

    /// "1.8 km from Dam Square" / "1.8 km from the city center", the distance
    /// formatted by the user's unit preference. nil without a centre.
    static func text(for spot: CLLocationCoordinate2D, pack: CityPack,
                     languageCode: String? = Locale.current.language.languageCode?.identifier) -> String? {
        guard let center = pack.coordinate else { return nil }
        let distance = Format.distance(meters: spot.distanceMeters(to: center))
        if let label = label(for: pack, languageCode: languageCode) {
            // Labels carry their article for the language ("de Dam",
            // "el Loop"); Spanish contracts "de el" to "del".
            let text = String(localized: "\(distance) from \(label)")
            return text.replacingOccurrences(of: " de el ", with: " del ")
        }
        return String(localized: "\(distance) from the city center")
    }
}
