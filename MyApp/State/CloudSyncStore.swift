import Foundation
import Observation
import SwiftData

/// Pure, Codable payloads synced across the user's iPhone, iPad and Mac via
/// iCloud Key-Value Storage (`NSUbiquitousKeyValueStore`) on Plus.
///
/// Why KVS instead of CloudKit-backed SwiftData:
/// - Keeps `@Attribute(.unique)` on `FavoriteSpot` and `PicnicPlan` intact
///   (zero SwiftData migration risk).
/// - Gates cleanly on Plus at runtime without recreating `ModelContainer`.
/// - Total payload is only a few KB (KVS limit is 1 MB).
struct CloudFavorite: Codable, Equatable {
    let spotID: UUID
    var name: String
    var kind: String
    var city: String?
    var tz: String
    var latitude: Double?
    var longitude: Double?
    var sortIndex: Int
    var addedAt: Date
    var updatedAt: Date

    /// Fields whose change means the user edited/reordered this favorite.
    struct Digest: Equatable {
        let spotID: UUID
        let name: String
        let sortIndex: Int
    }

    var digest: Digest { Digest(spotID: spotID, name: name, sortIndex: sortIndex) }
}

struct CloudFavoritesPayload: Codable, Equatable {
    var items: [CloudFavorite]
    var deleted: [UUID: Date]
}

struct CloudPlan: Codable, Equatable {
    let planID: UUID
    let spotID: UUID
    var spotName: String
    var tz: String
    var start: Date
    var end: Date
    var scoreAtSave: Int
    var createdAt: Date
    var updatedAt: Date

    struct Digest: Equatable {
        let planID: UUID
        let spotID: UUID
        let start: Date
        let end: Date
        let scoreAtSave: Int
    }

    var digest: Digest {
        Digest(planID: planID, spotID: spotID, start: start, end: end, scoreAtSave: scoreAtSave)
    }
}

struct CloudPlansPayload: Codable, Equatable {
    var items: [CloudPlan]
    var deleted: [UUID: Date]
}

/// Deterministic conflict resolution for favorites and plans (tombstone wins
/// when `deletedAt >= item.updatedAt`; otherwise newer `updatedAt` wins).
enum CloudSyncRules {
    static let tombstoneMaxAge: TimeInterval = 30 * 86_400
    static let endedPlanRetention: TimeInterval = 7 * 86_400

    static func mergeFavorites(
        local: CloudFavoritesPayload,
        remote: CloudFavoritesPayload,
        now: Date = .now
    ) -> CloudFavoritesPayload {
        let cutoff = now.addingTimeInterval(-tombstoneMaxAge)
        var deleted: [UUID: Date] = [:]
        for (id, date) in local.deleted where date > cutoff {
            deleted[id] = max(deleted[id] ?? .distantPast, date)
        }
        for (id, date) in remote.deleted where date > cutoff {
            deleted[id] = max(deleted[id] ?? .distantPast, date)
        }

        var byID: [UUID: CloudFavorite] = [:]
        for item in local.items {
            byID[item.spotID] = item
        }
        for item in remote.items {
            if let existing = byID[item.spotID] {
                if item.updatedAt >= existing.updatedAt {
                    byID[item.spotID] = item
                }
            } else {
                byID[item.spotID] = item
            }
        }

        var live: [CloudFavorite] = []
        for (id, item) in byID {
            if let delAt = deleted[id], delAt >= item.updatedAt {
                continue
            }
            deleted[id] = nil
            live.append(item)
        }
        live.sort {
            if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
            return $0.addedAt < $1.addedAt
        }
        return CloudFavoritesPayload(items: live, deleted: deleted)
    }

    static func mergePlans(
        local: CloudPlansPayload,
        remote: CloudPlansPayload,
        now: Date = .now
    ) -> CloudPlansPayload {
        let tombstoneCutoff = now.addingTimeInterval(-tombstoneMaxAge)
        let planCutoff = now.addingTimeInterval(-endedPlanRetention)

        var deleted: [UUID: Date] = [:]
        for (id, date) in local.deleted where date > tombstoneCutoff {
            deleted[id] = max(deleted[id] ?? .distantPast, date)
        }
        for (id, date) in remote.deleted where date > tombstoneCutoff {
            deleted[id] = max(deleted[id] ?? .distantPast, date)
        }

        var byID: [UUID: CloudPlan] = [:]
        for item in local.items where item.end > planCutoff {
            byID[item.planID] = item
        }
        for item in remote.items where item.end > planCutoff {
            if let existing = byID[item.planID] {
                if item.updatedAt >= existing.updatedAt {
                    byID[item.planID] = item
                }
            } else {
                byID[item.planID] = item
            }
        }

        var live: [CloudPlan] = []
        for (id, item) in byID {
            if let delAt = deleted[id], delAt >= item.updatedAt {
                continue
            }
            deleted[id] = nil
            live.append(item)
        }
        live.sort {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.createdAt < $1.createdAt
        }
        return CloudPlansPayload(items: live, deleted: deleted)
    }
}

/// Manages Plus iCloud sync for `FavoriteSpot` and `PicnicPlan`.
@MainActor @Observable
final class CloudSyncStore {
    static let favoritesKey = "pickhour.favorites.v1"
    static let plansKey = "pickhour.plans.v1"
    private static let enabledKey = "cloudSync.enabled"
    private static let metaKey = "cloudSync.meta.v1"

    /// User preference (Settings → iCloud Sync). Defaults on for Plus users.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    private(set) var lastSyncedAt: Date?

    private struct LocalMeta: Codable {
        var favoriteUpdatedAt: [UUID: Date] = [:]
        var favoriteDeleted: [UUID: Date] = [:]
        var planUpdatedAt: [UUID: Date] = [:]
        var planDeleted: [UUID: Date] = [:]
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let kvs: NSUbiquitousKeyValueStore
    @ObservationIgnored private var meta: LocalMeta
    @ObservationIgnored private var lastFavoriteDigests: [UUID: CloudFavorite.Digest]?
    @ObservationIgnored private var lastPlanDigests: [UUID: CloudPlan.Digest]?
    @ObservationIgnored private var isApplyingRemote = false

    init(
        defaults: UserDefaults = .standard,
        kvs: NSUbiquitousKeyValueStore = .default
    ) {
        self.defaults = defaults
        self.kvs = kvs
        if defaults.object(forKey: Self.enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        }
        if let data = defaults.data(forKey: Self.metaKey),
           let decoded = try? JSONDecoder().decode(LocalMeta.self, from: data) {
            self.meta = decoded
        } else {
            self.meta = LocalMeta()
        }
    }

    /// Reconciles local SwiftData favorites & plans with iCloud KVS.
    /// No-op on Free, when disabled in Settings, or in UI test fixtures.
    func sync(
        favorites: [FavoriteSpot],
        plans: [PicnicPlan],
        isPlus: Bool,
        context: ModelContext,
        pullFirst: Bool = false,
        now: Date = .now
    ) {
        guard isPlus, isEnabled, !UITestFixtures.isActive, !isApplyingRemote else { return }

        if pullFirst {
            _ = kvs.synchronize()
        }

        // 1. Detect local edits / deletions since the last observation so any
        //    delete or reorder from any screen gets stamped cleanly.
        recordLocalChanges(favorites: favorites, plans: plans, now: now)

        // 2. Build local payloads and merge with remote KVS payloads.
        let localFavs = CloudFavoritesPayload(
            items: favorites.filter { !$0.isDeleted }.map { fav in
                CloudFavorite(
                    spotID: fav.spotID,
                    name: fav.name,
                    kind: fav.kind,
                    city: fav.city,
                    tz: fav.tz,
                    latitude: fav.latitude,
                    longitude: fav.longitude,
                    sortIndex: fav.sortIndex,
                    addedAt: fav.addedAt,
                    updatedAt: meta.favoriteUpdatedAt[fav.spotID] ?? fav.addedAt
                )
            },
            deleted: meta.favoriteDeleted
        )
        let remoteFavs = readPayload(CloudFavoritesPayload.self, forKey: Self.favoritesKey)
            ?? CloudFavoritesPayload(items: [], deleted: [:])
        let mergedFavs = CloudSyncRules.mergeFavorites(local: localFavs, remote: remoteFavs, now: now)

        let localPlans = CloudPlansPayload(
            items: plans.filter { !$0.isDeleted }.map { plan in
                CloudPlan(
                    planID: plan.planID,
                    spotID: plan.spotID,
                    spotName: plan.spotName,
                    tz: plan.tz,
                    start: plan.start,
                    end: plan.end,
                    scoreAtSave: plan.scoreAtSave,
                    createdAt: plan.createdAt,
                    updatedAt: meta.planUpdatedAt[plan.planID] ?? plan.createdAt
                )
            },
            deleted: meta.planDeleted
        )
        let remotePlans = readPayload(CloudPlansPayload.self, forKey: Self.plansKey)
            ?? CloudPlansPayload(items: [], deleted: [:])
        let mergedPlans = CloudSyncRules.mergePlans(local: localPlans, remote: remotePlans, now: now)

        // 3. Apply merged changes back to SwiftData (without triggering echo).
        isApplyingRemote = true
        applyFavorites(mergedFavs, local: favorites, context: context)
        applyPlans(mergedPlans, local: plans, context: context)
        isApplyingRemote = false

        // 4. Persist updated metadata & push to iCloud only when changed.
        meta.favoriteDeleted = mergedFavs.deleted
        meta.favoriteUpdatedAt = Dictionary(uniqueKeysWithValues: mergedFavs.items.map { ($0.spotID, $0.updatedAt) })
        meta.planDeleted = mergedPlans.deleted
        meta.planUpdatedAt = Dictionary(uniqueKeysWithValues: mergedPlans.items.map { ($0.planID, $0.updatedAt) })
        saveMeta()

        lastFavoriteDigests = Dictionary(uniqueKeysWithValues: mergedFavs.items.map { ($0.spotID, $0.digest) })
        lastPlanDigests = Dictionary(uniqueKeysWithValues: mergedPlans.items.map { ($0.planID, $0.digest) })

        var pushed = false
        if mergedFavs != remoteFavs {
            writePayload(mergedFavs, forKey: Self.favoritesKey)
            pushed = true
        }
        if mergedPlans != remotePlans {
            writePayload(mergedPlans, forKey: Self.plansKey)
            pushed = true
        }
        if pushed {
            _ = kvs.synchronize()
        }
        lastSyncedAt = now
    }

    /// Clears local sync state (and iCloud payloads when requested by Delete My Data).
    func reset(clearCloud: Bool) {
        meta = LocalMeta()
        lastFavoriteDigests = nil
        lastPlanDigests = nil
        lastSyncedAt = nil
        defaults.removeObject(forKey: Self.metaKey)
        if clearCloud && !UITestFixtures.isActive {
            kvs.removeObject(forKey: Self.favoritesKey)
            kvs.removeObject(forKey: Self.plansKey)
            _ = kvs.synchronize()
        }
    }

    // MARK: - Local change tracking

    private func recordLocalChanges(favorites: [FavoriteSpot], plans: [PicnicPlan], now: Date) {
        let currentFavs = Dictionary(uniqueKeysWithValues: favorites.filter { !$0.isDeleted }.map { fav in
            (fav.spotID, CloudFavorite.Digest(spotID: fav.spotID, name: fav.name, sortIndex: fav.sortIndex))
        })
        if let previous = lastFavoriteDigests {
            for id in previous.keys where currentFavs[id] == nil {
                meta.favoriteDeleted[id] = now
                meta.favoriteUpdatedAt[id] = nil
            }
            for (id, digest) in currentFavs where previous[id] != digest {
                meta.favoriteUpdatedAt[id] = now
                meta.favoriteDeleted[id] = nil
            }
        }
        lastFavoriteDigests = currentFavs

        let currentPlans = Dictionary(uniqueKeysWithValues: plans.filter { !$0.isDeleted }.map { plan in
            (plan.planID, CloudPlan.Digest(planID: plan.planID, spotID: plan.spotID,
                                           start: plan.start, end: plan.end, scoreAtSave: plan.scoreAtSave))
        })
        if let previous = lastPlanDigests {
            for id in previous.keys where currentPlans[id] == nil {
                meta.planDeleted[id] = now
                meta.planUpdatedAt[id] = nil
            }
            for (id, digest) in currentPlans where previous[id] != digest {
                meta.planUpdatedAt[id] = now
                meta.planDeleted[id] = nil
            }
        }
        lastPlanDigests = currentPlans
    }

    // MARK: - Apply merged results to SwiftData

    private func applyFavorites(_ merged: CloudFavoritesPayload, local: [FavoriteSpot], context: ModelContext) {
        let localByID = Dictionary(uniqueKeysWithValues: local.filter { !$0.isDeleted }.map { ($0.spotID, $0) })
        let liveIDs = Set(merged.items.map(\.spotID))

        for (id, existing) in localByID where !liveIDs.contains(id) {
            context.delete(existing)
        }
        for item in merged.items {
            if let existing = localByID[item.spotID] {
                if existing.name != item.name { existing.name = item.name }
                if existing.kind != item.kind { existing.kind = item.kind }
                if existing.city != item.city { existing.city = item.city }
                if existing.tz != item.tz { existing.tz = item.tz }
                if existing.latitude != item.latitude { existing.latitude = item.latitude }
                if existing.longitude != item.longitude { existing.longitude = item.longitude }
                if existing.sortIndex != item.sortIndex { existing.sortIndex = item.sortIndex }
            } else {
                context.insert(FavoriteSpot(cloud: item))
            }
        }
    }

    private func applyPlans(_ merged: CloudPlansPayload, local: [PicnicPlan], context: ModelContext) {
        let localByID = Dictionary(uniqueKeysWithValues: local.filter { !$0.isDeleted }.map { ($0.planID, $0) })
        let liveIDs = Set(merged.items.map(\.planID))

        for (id, existing) in localByID where !liveIDs.contains(id) {
            context.delete(existing)
        }
        for item in merged.items {
            if let existing = localByID[item.planID] {
                if existing.spotName != item.spotName { existing.spotName = item.spotName }
                if existing.tz != item.tz { existing.tz = item.tz }
                if existing.start != item.start { existing.start = item.start }
                if existing.end != item.end { existing.end = item.end }
                if existing.scoreAtSave != item.scoreAtSave { existing.scoreAtSave = item.scoreAtSave }
            } else if !local.contains(where: {
                !$0.isDeleted && $0.spotID == item.spotID && abs($0.start.timeIntervalSince(item.start)) < 60
            }) {
                context.insert(PicnicPlan(cloud: item))
            }
        }
    }

    // MARK: - Serialization

    private func readPayload<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = kvs.data(forKey: key) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private func writePayload<T: Encodable>(_ payload: T, forKey key: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        kvs.set(data, forKey: key)
    }

    private func saveMeta() {
        guard let data = try? JSONEncoder().encode(meta) else { return }
        defaults.set(data, forKey: Self.metaKey)
    }
}
