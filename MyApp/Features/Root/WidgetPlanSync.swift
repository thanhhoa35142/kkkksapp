import SwiftData
import SwiftUI
import WidgetKit

/// Hands upcoming picnic plans, saved spots, covered cities and the Free / Plus
/// limit to the widgets (App Group, `WidgetBridge`) and reloads them when any
/// of these change. Also takes in the plans saved with the This Weekend
/// widget's Save button, and reports which widgets are placed (analytics).
/// Applied once at the root, so it runs whichever tab is open.
struct WidgetPlanSync: ViewModifier {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \PicnicPlan.start) private var plans: [PicnicPlan]
    @Query(sort: \FavoriteSpot.sortIndex) private var favorites: [FavoriteSpot]

    /// Last widget set reported, so `widget_configured` fires on changes only.
    @AppStorage("widget.reportedConfigs") private var reportedConfigs = ""

    private var upcoming: [PlanSnapshot] {
        let now = Date.now
        return plans.filter { !$0.isEnded(now: now) }.map(\.snapshot)
    }

    private var planned: [WidgetBridge.PlannedWindow] {
        upcoming.map { WidgetBridge.PlannedWindow(spotID: $0.spotID, start: $0.start) }
    }

    private var savedSnapshots: [WidgetBridge.SavedSpotSnapshot] {
        favorites.map {
            WidgetBridge.SavedSpotSnapshot(id: $0.spotID, name: $0.name, city: $0.city, tz: $0.tz)
        }
    }

    func body(content: Content) -> some View {
        content
            .task(id: upcoming) {
                let changedPlans = WidgetBridge.savePlans(upcoming)
                let changedPlanned = WidgetBridge.savePlanned(planned)
                if changedPlans {
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.bestNowKind)
                }
                if changedPlanned {
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.weekendKind)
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
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                importPendingPlans()
                await reportConfigurations()
            }
    }

    /// Plans saved from the This Weekend widget while the app was closed.
    private func importPendingPlans() {
        let pending = WidgetBridge.takePendingPlans()
        guard !pending.isEmpty else { return }
        var existing = plans
        let now = Date.now
        for item in pending where item.end > now {
            let window = PlanWindow(spotID: item.spotID, spotName: item.spotName, timeZone: item.timeZone,
                                    start: item.start, end: item.end, score: item.score)
            guard !PicnicPlans.contains(window, in: existing) else { continue }
            let plan = PicnicPlan(window: window)
            context.insert(plan)
            existing.append(plan)
            app.track("plan_created", ["source": .string(PicnicPlans.Source.widget.rawValue)])
        }
        try? context.save()
    }

    /// `widget_configured`: each placed widget (kind, size, place type), sent
    /// when the set changes. Place types come from the widgets themselves
    /// (`WidgetBridge.noteConfiguration`); no place names leave the device.
    private func reportConfigurations() async {
        // The completion-handler API: the async one is iOS 18+ (app: iOS 17).
        let result = await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { continuation.resume(returning: $0) }
        }
        guard case .success(let infos) = result else { return }
        let places = WidgetBridge.loadConfigurations()
        let entries = infos.map { info -> (kind: String, family: String, place: String) in
            let family = info.family.analyticsName
            return (info.kind, family, places["\(info.kind)|\(family)"] ?? "unknown")
        }
        let signature = entries.map { "\($0.kind)|\($0.family)|\($0.place)" }.sorted().joined(separator: ",")
        guard signature != reportedConfigs else { return }
        let previous = Set(reportedConfigs.split(separator: ",").map(String.init))
        reportedConfigs = signature
        for entry in entries where !previous.contains("\(entry.kind)|\(entry.family)|\(entry.place)") {
            app.track("widget_configured", [
                "kind": .string(entry.kind),
                "family": .string(entry.family),
                "place": .string(entry.place),
                "count": .number(Double(infos.count)),
            ])
        }
    }
}
