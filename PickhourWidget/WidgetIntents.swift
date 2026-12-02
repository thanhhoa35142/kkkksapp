import AppIntents
import Foundation
import WidgetKit

// App Intents for configurable widgets (Best Now & This Weekend).
// Saved spots and covered cities come from the App Group (WidgetBridge),
// written by the main app whenever favorites or city packs update.

struct WidgetPlaceEntity: AppEntity, Hashable {
    enum Selection: Equatable, Sendable {
        case current
        case spot(UUID)
        case city(String)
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
        let byID = Dictionary(uniqueKeysWithValues: allEntities().map { ($0.id, $0) })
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
        result.append(contentsOf: WidgetBridge.loadFavorites().map(WidgetPlaceEntity.spot))
        result.append(contentsOf: WidgetBridge.loadCities().map(WidgetPlaceEntity.city))
        return result
    }
}

struct BestNowWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Best Now"
    static var description = IntentDescription("Choose your current place, a saved spot, or a city.")

    @Parameter(title: "Place")
    var place: WidgetPlaceEntity?

    init() {}

    init(place: WidgetPlaceEntity?) {
        self.place = place
    }
}

struct WeekendWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "This Weekend"
    static var description = IntentDescription("See the best picnic window this weekend.")

    @Parameter(title: "Place")
    var place: WidgetPlaceEntity?

    init() {}

    init(place: WidgetPlaceEntity?) {
        self.place = place
    }
}
