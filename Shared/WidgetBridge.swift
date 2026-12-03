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
    private static let plannedKey = "widget.planned"
    private static let pendingPlansKey = "widget.pendingPlans"
    private static let configsKey = "widget.configs"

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
        defaults?.removeObject(forKey: plannedKey)
        defaults?.removeObject(forKey: pendingPlansKey)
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

    // MARK: Plans saved from a widget ("Save" on This Weekend)

    /// Spot and start of every upcoming plan (not only the 3 the Best Now
    /// widget shows), so a widget can mark a window as already planned.
    struct PlannedWindow: Codable, Equatable, Sendable {
        var spotID: UUID
        var start: Date
    }

    /// A plan the widget saved while the app was closed. The widget can't
    /// write the app's SwiftData store; the app imports these when it opens.
    struct PendingPlan: Codable, Equatable, Sendable {
        var spotID: UUID
        var spotName: String
        var tz: String
        var start: Date
        var end: Date
        var score: Int

        var timeZone: TimeZone { TimeZone(identifier: tz) ?? .current }
    }

    @discardableResult
    static func savePlanned(_ windows: [PlannedWindow]) -> Bool {
        let list = windows.sorted { $0.start < $1.start }
        guard list != loadPlanned() else { return false }
        if list.isEmpty {
            defaults?.removeObject(forKey: plannedKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: plannedKey)
        }
        return true
    }

    static func loadPlanned() -> [PlannedWindow] {
        guard let data = defaults?.data(forKey: plannedKey),
              let list = try? JSONDecoder().decode([PlannedWindow].self, from: data) else { return [] }
        return list
    }

    static func enqueuePendingPlan(_ plan: PendingPlan) {
        var list = loadPendingPlans()
        guard !list.contains(where: { $0.spotID == plan.spotID && abs($0.start.timeIntervalSince(plan.start)) < 60 })
        else { return }
        list.append(plan)
        if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: pendingPlansKey)
        }
    }

    static func loadPendingPlans() -> [PendingPlan] {
        guard let data = defaults?.data(forKey: pendingPlansKey),
              let list = try? JSONDecoder().decode([PendingPlan].self, from: data) else { return [] }
        return list
    }

    /// Hands the queued plans to the app and empties the queue.
    static func takePendingPlans() -> [PendingPlan] {
        let list = loadPendingPlans()
        if !list.isEmpty { defaults?.removeObject(forKey: pendingPlansKey) }
        return list
    }

    /// Planned already: in the app, or queued by the widget.
    static func isPlanned(spotID: UUID, start: Date) -> Bool {
        let near: (Date) -> Bool = { abs($0.timeIntervalSince(start)) < 60 }
        return loadPlanned().contains { $0.spotID == spotID && near($0.start) }
            || loadPendingPlans().contains { $0.spotID == spotID && near($0.start) }
    }

    // MARK: Widget configurations (analytics)

    /// What each placed widget shows, as last loaded by the widget: key
    /// "<kind>|<family>", value the place type ("current", "saved", "spot",
    /// "city"). The app compares it with `WidgetCenter` to send
    /// `widget_configured` — the widget itself can't send events.
    static func noteConfiguration(kind: String, family: String, place: String) {
        var map = loadConfigurations()
        let key = "\(kind)|\(family)"
        guard map[key] != place else { return }
        map[key] = place
        defaults?.set(map, forKey: configsKey)
    }

    static func loadConfigurations() -> [String: String] {
        defaults?.dictionary(forKey: configsKey) as? [String: String] ?? [:]
    }

    /// Tags a widget link with the widget kind (`w=weekend`) for analytics.
    static func tagged(_ url: URL, kind: String) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: kindKey, value: kind))
        components.queryItems = items
        return components.url ?? url
    }

    static let kindKey = "w"
    static let weekendTag = "weekend"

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
