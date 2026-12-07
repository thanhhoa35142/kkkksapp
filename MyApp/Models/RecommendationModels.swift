import CoreLocation
import Foundation

struct RecommendationList: Decodable {
    struct Item: Decodable {
        let id: UUID
        let kind: String
        let name: String?
        let names: [String: String]
        let coordinates: [Double]
        let country: String
        let city: String?
        let tz: String
        let lastVerifiedAt: Date?
        let distanceM: Double
        let score: ScoreSnapshot?

        var coordinate: CLLocationCoordinate2D? {
            guard coordinates.count >= 2 else { return nil }
            return CLLocationCoordinate2D(latitude: coordinates[1], longitude: coordinates[0])
        }
    }

    /// How old the data behind the scores is (`freshness` in the response).
    /// Decoded loosely: a missing field or an unknown status means fresh, so a
    /// new server value never fails the whole list.
    struct Freshness: Decodable {
        let status: String?
        /// RFC 3339; kept as text so a bad date cannot fail the decode.
        let asOf: String?

        var isStale: Bool { status == "stale" }
        var isExpired: Bool { status == "expired" }
        var asOfDate: Date? { asOf.flatMap { try? APIClient.parseDate($0) } }
    }

    let when: Date
    let items: [Item]
    var freshness: Freshness? = nil
}
