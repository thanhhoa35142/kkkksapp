import SwiftData
import SwiftUI
import WidgetKit

/// Hands upcoming picnic plans, saved spots, covered cities and the Free / Plus
/// limit to the widgets (App Group, `WidgetBridge`) and reloads them when any
/// of these change. Applied once at the root, so it runs whichever tab is open.
struct WidgetPlanSync: ViewModifier {
    @Environment(AppState.self) private var app
    @Query(sort: \PicnicPlan.start) private var plans: [PicnicPlan]
    @Query(sort: \FavoriteSpot.sortIndex) private var favorites: [FavoriteSpot]

    private var upcoming: [PlanSnapshot] {
        let now = Date.now
        return plans.filter { !$0.isEnded(now: now) }.map(\.snapshot)
    }

    private var savedSnapshots: [WidgetBridge.SavedSpotSnapshot] {
        favorites.map {
            WidgetBridge.SavedSpotSnapshot(id: $0.spotID, name: $0.name, city: $0.city, tz: $0.tz)
        }
    }

    func body(content: Content) -> some View {
        content
            .task(id: upcoming) {
                if WidgetBridge.savePlans(upcoming) {
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.bestNowKind)
                }
            }
            .task(id: savedSnapshots) {
                if WidgetBridge.saveFavorites(savedSnapshots) {
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.bestNowKind)
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.weekendKind)
                }
            }
            .task(id: app.isPlus) {
                app.syncWidgetEntitlement()
            }
    }
}
