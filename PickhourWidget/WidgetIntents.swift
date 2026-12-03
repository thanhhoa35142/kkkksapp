import AppIntents
import Foundation
import WidgetKit

// App Intents for configurable widgets (Best Now & This Weekend).
// Saved spots and covered cities come from the App Group (WidgetBridge),
// written by the main app whenever favorites or city packs update.

struct WidgetPlaceEntity: AppEntity, Hashable {
    enum Selection: Equatable, Sendable {
        case current
        /// All saved spots: which one is best (Plus).
        case saved
        case spot(UUID)
        case city(String)

        /// Analytics name of the place type, never the place itself.
        var analyticsName: String {
            switch self {
            case .current: "current"
            case .saved: "saved"
            case .spot: "spot"
            case .city: "city"
            }
        }
    }

    let id: String
    let title: String
    let subtitle: String?

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
    static var defaultQuery = WidgetPlaceQuery()

    var displayRepresentation: DisplayRepresentation {
        if let subtitle, !subtitle.isEmpty {
            return DisplayRepresentation(
                title: LocalizedStringResource(stringLiteral: title),
                subtitle: LocalizedStringResource(stringLiteral: subtitle)
            )
        }
        return DisplayRepresentation(title: LocalizedStringResource(stringLiteral: title))
    }

    var selection: Selection {
        if id == "saved" { return .saved }
        if id.hasPrefix("spot:"), let uuid = UUID(uuidString: String(id.dropFirst(5))) {
            return .spot(uuid)
        }
        if id.hasPrefix("city:") {
            let slug = String(id.dropFirst(5))
            if !slug.isEmpty { return .city(slug) }
        }
        return .current
    }

    static var current: WidgetPlaceEntity {
        WidgetPlaceEntity(id: "current", title: String(localized: "Current Place"), subtitle: nil)
    }

    static var saved: WidgetPlaceEntity {
        WidgetPlaceEntity(id: "saved", title: String(localized: "Saved Spots"),
                          subtitle: String(localized: "The best of your saved places"))
    }

    static func spot(_ saved: WidgetBridge.SavedSpotSnapshot) -> WidgetPlaceEntity {
        WidgetPlaceEntity(
            id: "spot:\(saved.id.uuidString)",
            title: saved.name,
            subtitle: saved.city ?? String(localized: "Saved spot")
        )
    }

    static func city(_ city: WidgetBridge.CitySnapshot) -> WidgetPlaceEntity {
        let country = Locale.current.localizedString(forRegionCode: city.country) ?? city.country
        return WidgetPlaceEntity(
            id: "city:\(city.slug)",
            title: city.name,
            subtitle: country
        )
    }
}

struct WidgetPlaceQuery: EntityStringQuery {
    func entities(for identifiers: [WidgetPlaceEntity.ID]) async throws -> [WidgetPlaceEntity] {
        let byID = Dictionary(allEntities().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { byID[$0] }
    }

    func entities(matching string: String) async throws -> [WidgetPlaceEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = allEntities()
        guard !query.isEmpty else { return all }
        return all.filter { entity in
            entity.title.localizedCaseInsensitiveContains(query)
                || (entity.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    func suggestedEntities() async throws -> [WidgetPlaceEntity] {
        allEntities()
    }

    func defaultResult() async -> WidgetPlaceEntity? {
        .current
    }

    private func allEntities() -> [WidgetPlaceEntity] {
        var result: [WidgetPlaceEntity] = [.current]
        let favorites = WidgetBridge.loadFavorites()
        if favorites.count > 1 { result.append(.saved) }
        result.append(contentsOf: favorites.map(WidgetPlaceEntity.spot))
        result.append(contentsOf: WidgetBridge.loadCities().map(WidgetPlaceEntity.city))
        return result
    }
}

struct BestNowWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Best Now"
    static var description = IntentDescription("Choose your current place, your saved spots, one saved spot, or a city.")

    @Parameter(title: "Place")
    var place: WidgetPlaceEntity?

    init() {}

    init(place: WidgetPlaceEntity?) {
        self.place = place
    }
}

struct WeekendWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "This Weekend"
    static var description = IntentDescription("Saturday or Sunday? See which weekend day is best for a picnic.")

    @Parameter(title: "Place")
    var place: WidgetPlaceEntity?

    init() {}

    init(place: WidgetPlaceEntity?) {
        self.place = place
    }
}

/// "Save" on the This Weekend widget: queues the window as a picnic plan
/// without opening the app (iOS 17 interactive widget). The app adds it to
/// Saved → Plans the next time it opens (`WidgetPlanSync`).
struct SaveWeekendPlanIntent: AppIntent {
    static var title: LocalizedStringResource = "Save Picnic Plan"
    static var isDiscoverable = false

    @Parameter(title: "Spot") var spotID: String
    @Parameter(title: "Spot Name") var spotName: String
    @Parameter(title: "Time Zone") var timeZone: String
    @Parameter(title: "Start") var start: Date
    @Parameter(title: "End") var end: Date
    @Parameter(title: "Score") var score: Int

    init() {}

    init(window: WidgetWindow) {
        spotID = window.spotID.uuidString
        spotName = window.name
        timeZone = window.timeZone.identifier
        start = window.start
        end = window.end
        score = window.score
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: spotID), end > .now else { return .result() }
        WidgetBridge.enqueuePendingPlan(WidgetBridge.PendingPlan(
            spotID: id, spotName: spotName, tz: timeZone, start: start, end: end, score: score))
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.weekendKind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.bestNowKind)
        return .result()
    }
}
