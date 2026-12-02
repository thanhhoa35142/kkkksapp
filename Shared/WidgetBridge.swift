import Foundation


enum WidgetBridge {
    /// Must match `com.apple.security.application-groups` in the app's and
    /// the widget's entitlements (rename together with the bundle ID).
    static let appGroup = "group.app.pickhour"
    static let bestNowKind = "BestNowWidget"
    static let weekendKind = "WeekendWidget"

    struct Snapshot: Codable, Equatable {
        var latitude: Double
        var longitude: Double
        var placeName: String
        var apiBaseURL: String
        var usesMetric: Bool
        /// Free widgets stop at tomorrow, like the app. Optional so snapshots
        /// saved by older builds still decode (nil = Free).
        var isPlus: Bool? = nil
    }

    /// A saved spot the user can pin in widget configuration (App Intents).
    struct SavedSpotSnapshot: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var city: String?
        var tz: String

        var timeZone: TimeZone { TimeZone(identifier: tz) ?? .current }
    }

    /// A covered city the user can pin in widget configuration (App Intents).
    struct CitySnapshot: Codable, Equatable, Sendable {
        var slug: String
        var name: String
        var country: String
        var tz: String
        var latitude: Double
        var longitude: Double

        var timeZone: TimeZone { TimeZone(identifier: tz) ?? .current }
    }

    private static let key = "widget.snapshot"
    private static let plansKey = "widget.plans"
    private static let favoritesKey = "widget.favorites"
    private static let citiesKey = "widget.cities"

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func save(_ snapshot: Snapshot) {
        var coarse = snapshot
        coarse.latitude = (snapshot.latitude * 100).rounded() / 100
        coarse.longitude = (snapshot.longitude * 100).rounded() / 100
        guard let data = try? JSONEncoder().encode(coarse) else { return }
        defaults?.set(data, forKey: key)
    }

    static func load() -> Snapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    static func clear() {
        defaults?.removeObject(forKey: key)
        defaults?.removeObject(forKey: plansKey)
        defaults?.removeObject(forKey: favoritesKey)
        defaults?.removeObject(forKey: citiesKey)
    }

    // MARK: Plans

    /// Upcoming picnic plans (not ended), soonest first, at most `maxPlans`.
    /// Returns true when the stored list changed.
    static let maxPlans = 3

    @discardableResult
    static func savePlans(_ plans: [PlanSnapshot]) -> Bool {
        let list = Array(plans.sorted { $0.start < $1.start }.prefix(maxPlans))
        guard list != loadPlans() else { return false }
        if list.isEmpty {
            defaults?.removeObject(forKey: plansKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: plansKey)
        }
        return true
    }

    static func loadPlans() -> [PlanSnapshot] {
        guard let data = defaults?.data(forKey: plansKey),
              let list = try? JSONDecoder().decode([PlanSnapshot].self, from: data) else { return [] }
        return list
    }

    // MARK: Saved spots & cities (App Intents widget picker)

    static let maxFavorites = 50
    static let maxCities = 100

    @discardableResult
    static func saveFavorites(_ favorites: [SavedSpotSnapshot]) -> Bool {
        let list = Array(favorites.prefix(maxFavorites))
        guard list != loadFavorites() else { return false }
        if list.isEmpty {
            defaults?.removeObject(forKey: favoritesKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: favoritesKey)
        }
        return true
    }

    static func loadFavorites() -> [SavedSpotSnapshot] {
        guard let data = defaults?.data(forKey: favoritesKey),
              let list = try? JSONDecoder().decode([SavedSpotSnapshot].self, from: data) else { return [] }
        return list
    }

    @discardableResult
    static func saveCities(_ cities: [CitySnapshot]) -> Bool {
        let list = Array(cities.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .prefix(maxCities))
        guard list != loadCities() else { return false }
        if list.isEmpty {
            defaults?.removeObject(forKey: citiesKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: citiesKey)
        }
        return true
    }

    static func loadCities() -> [CitySnapshot] {
        guard let data = defaults?.data(forKey: citiesKey),
              let list = try? JSONDecoder().decode([CitySnapshot].self, from: data) else { return [] }
        return list
    }

    /// `pickhour://spot/<id>` — same scheme the app handles in RootView.
    static func spotURL(_ id: UUID) -> URL {
        URL(string: "pickhour://spot/\(id.uuidString)")!
    }

    /// Widget tap: the spot at an hour, tagged `src=widget` for the
    /// `widget_opened` event.
    static func spotURL(_ id: UUID, at hour: Date?) -> URL {
        PlanLink.url(spotURL(id), at: hour, source: PlanLink.widgetSource)
    }

    /// Widget tap with no spot (empty states): opens the app, tagged.
    static var appURL: URL {
        URL(string: "pickhour://open?src=widget")!
    }

    /// Widget tap on a Plus-gated configuration: opens the paywall in the app.
    static var paywallURL: URL {
        URL(string: "pickhour://paywall?src=widget")!
    }
}
