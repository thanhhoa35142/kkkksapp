import Combine
import SwiftData
import SwiftUI

/// Keeps Plus favorites and picnic plans in sync across the user's iPhone,
/// iPad and Mac via iCloud Key-Value Storage (`CloudSyncStore`).
/// Applied once at the root so every tab and scene stays up to date.
struct CloudSyncModifier: ViewModifier {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \FavoriteSpot.sortIndex) private var favorites: [FavoriteSpot]
    @Query(sort: \PicnicPlan.start) private var plans: [PicnicPlan]

    private struct ChangeKey: Equatable {
        let isPlus: Bool
        let enabled: Bool
        let favorites: [CloudFavorite.Digest]
        let plans: [CloudPlan.Digest]
    }

    private var changeKey: ChangeKey {
        ChangeKey(
            isPlus: app.isPlus,
            enabled: app.cloudSync.isEnabled,
            favorites: favorites.filter { !$0.isDeleted }.map {
                CloudFavorite.Digest(spotID: $0.spotID, name: $0.name, sortIndex: $0.sortIndex)
            },
            plans: plans.filter { !$0.isDeleted }.map {
                CloudPlan.Digest(planID: $0.planID, spotID: $0.spotID,
                                 start: $0.start, end: $0.end, scoreAtSave: $0.scoreAtSave)
            }
        )
    }

    func body(content: Content) -> some View {
        content
            // Debounced push/merge whenever local SwiftData or Plus/enabled state changes.
            // Runs on Free / sync off too: the store then only records deletes
            // and edits, so they are not undone from iCloud when sync resumes.
            .task(id: changeKey) {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                app.cloudSync.sync(
                    favorites: favorites,
                    plans: plans,
                    isPlus: app.isPlus,
                    context: context
                )
            }
            // Pull on foreground return.
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                app.cloudSync.sync(
                    favorites: favorites,
                    plans: plans,
                    isPlus: app.isPlus,
                    context: context,
                    pullFirst: true
                )
            }
            // Live remote changes pushed from another device via iCloud.
            // Posted on a background queue; the store is main-actor only.
            .onReceive(NotificationCenter.default.publisher(
                for: NSUbiquitousKeyValueStore.didChangeExternallyNotification
            ).receive(on: DispatchQueue.main)) { _ in
                app.cloudSync.sync(
                    favorites: favorites,
                    plans: plans,
                    isPlus: app.isPlus,
                    context: context
                )
            }
    }
}
