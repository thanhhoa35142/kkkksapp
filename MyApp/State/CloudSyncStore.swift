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
    struct Digest: Codable, Equatable {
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

    struct Digest: Codable, Equatable {
        let planID: UUID
        let spotID: UUID
        let start: Date
        let end: Date
        let scoreAtSave: Int

        init(planID: UUID, spotID: UUID, start: Date, end: Date, scoreAtSave: Int) {
            self.planID = planID
            self.spotID = spotID
            self.start = CloudSyncRules.whole(start)
            self.end = CloudSyncRules.whole(end)
            self.scoreAtSave = scoreAtSave
        }
    }

    var digest: Digest {
        Digest(planID: planID, spotID: spotID, start: start, end: end, scoreAtSave: scoreAtSave)
    }

    /// The same spot and window: one picnic, however many ids it got (saved on
    /// two devices, or a server plan re-imported under a new id).
    struct DuplicateKey: Hashable {
        let spotID: UUID
        let start: Int
        let end: Int

        init(spotID: UUID, start: Date, end: Date) {
            self.spotID = spotID
            self.start = Int(CloudSyncRules.whole(start).timeIntervalSince1970)
            self.end = Int(CloudSyncRules.whole(end).timeIntervalSince1970)
        }
    }

    var duplicateKey: DuplicateKey { DuplicateKey(spotID: spotID, start: start, end: end) }

    /// Deterministic on every device: the older copy, then the lower id.
    func wins(over other: CloudPlan) -> Bool {
        if createdAt != other.createdAt { return createdAt < other.createdAt }
        return planID.uuidString < other.planID.uuidString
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

    /// Payload dates go through ISO 8601 without fractional seconds, so local
    /// dates are cut to whole seconds before they are compared with remote ones
    /// (otherwise every sync sees a "change" and every device picks a
    /// different winner).
    static func whole(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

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

        var alive: [CloudPlan] = []
        for (id, item) in byID {
            if let delAt = deleted[id], delAt >= item.updatedAt {
                continue
            }
            deleted[id] = nil
            alive.append(item)
        }

        // One picnic saved under several ids: every device keeps the same
        // winner and tombstones the other copies, so they converge on one id.
        var winners: [CloudPlan.DuplicateKey: CloudPlan] = [:]
        for item in alive {
            if let current = winners[item.duplicateKey], !item.wins(over: current) { continue }
            winners[item.duplicateKey] = item
        }
        var live: [CloudPlan] = []
        for item in alive {
            if winners[item.duplicateKey]?.planID == item.planID {
                live.append(item)
            } else {
                deleted[item.planID] = max(deleted[item.planID] ?? .distantPast, item.updatedAt)
            }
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
        /// What local SwiftData looked like after the last sync. Persisted (not
        /// in memory only) so a delete made after a relaunch, or while sync is
        /// paused, is still seen and tombstoned. nil until the first sync.
        var favoriteDigests: [UUID: CloudFavorite.Digest]?
        var planDigests: [UUID: CloudPlan.Digest]?
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let kvs: NSUbiquitousKeyValueStore
    @ObservationIgnored private var meta: LocalMeta
    @ObservationIgnored private var isApplyingRemote = false
    /// Called with the server id of a plan that a remote change removed here,
    /// so its server plan (forecast alerts, share link) is canceled too —
    /// otherwise plan sync re-imports it and the delete undoes itself.
    @ObservationIgnored var onPlanRemoved: (@MainActor (UUID) -> Void)?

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
    /// On Free or when disabled in Settings it only records local edits and
    /// deletes (once a first sync happened), so they win when sync resumes.
    /// No-op in UI test fixtures.
    func sync(
        favorites: [FavoriteSpot],
        plans: [PicnicPlan],
        isPlus: Bool,
        context: ModelContext,
        pullFirst: Bool = false,
        now: Date = .now
    ) {
        guard !UITestFixtures.isActive, !isApplyingRemote else { return }
        guard isPlus, isEnabled else {
            if meta.favoriteDigests != nil || meta.planDigests != nil {
                recordLocalChanges(favorites: favorites, plans: plans, now: now)
                saveMeta()
            }
            return
        }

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
                    addedAt: CloudSyncRules.whole(fav.addedAt),
                    updatedAt: CloudSyncRules.whole(meta.favoriteUpdatedAt[fav.spotID] ?? fav.addedAt)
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
                    start: CloudSyncRules.whole(plan.start),
                    end: CloudSyncRules.whole(plan.end),
                    scoreAtSave: plan.scoreAtSave,
                    createdAt: CloudSyncRules.whole(plan.createdAt),
                    updatedAt: CloudSyncRules.whole(meta.planUpdatedAt[plan.planID] ?? plan.createdAt)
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
        meta.favoriteUpdatedAt = Self.keyed(mergedFavs.items.map { ($0.spotID, $0.updatedAt) })
        meta.planDeleted = mergedPlans.deleted
        meta.planUpdatedAt = Self.keyed(mergedPlans.items.map { ($0.planID, $0.updatedAt) })
        // After apply, local SwiftData holds exactly the merged items.
        meta.favoriteDigests = Self.keyed(mergedFavs.items.map { ($0.spotID, $0.digest) })
        meta.planDigests = Self.keyed(mergedPlans.items.map { ($0.planID, $0.digest) })
        saveMeta()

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

    /// Clears local sync state. With `clearCloud` (Delete My Data) every
    /// item in iCloud is replaced by a tombstone: removing the keys alone
    /// would let the user's other devices upload everything again.
    func reset(clearCloud: Bool, now: Date = .now) {
        if clearCloud && !UITestFixtures.isActive {
            _ = kvs.synchronize()
            let stamp = CloudSyncRules.whole(now)
            let favs = readPayload(CloudFavoritesPayload.self, forKey: Self.favoritesKey)
            var favDeleted = favs?.deleted ?? [:]
            for item in favs?.items ?? [] { favDeleted[item.spotID] = max(stamp, item.updatedAt) }
            for id in meta.favoriteUpdatedAt.keys { favDeleted[id] = max(stamp, favDeleted[id] ?? stamp) }
            writePayload(CloudFavoritesPayload(items: [], deleted: favDeleted), forKey: Self.favoritesKey)

            let plans = readPayload(CloudPlansPayload.self, forKey: Self.plansKey)
            var planDeleted = plans?.deleted ?? [:]
            for item in plans?.items ?? [] { planDeleted[item.planID] = max(stamp, item.updatedAt) }
            for id in meta.planUpdatedAt.keys { planDeleted[id] = max(stamp, planDeleted[id] ?? stamp) }
            writePayload(CloudPlansPayload(items: [], deleted: planDeleted), forKey: Self.plansKey)
            _ = kvs.synchronize()
        }
        meta = LocalMeta()
        lastSyncedAt = nil
        defaults.removeObject(forKey: Self.metaKey)
    }

    // MARK: - Local change tracking

    private func recordLocalChanges(favorites: [FavoriteSpot], plans: [PicnicPlan], now: Date) {
        let currentFavs = Self.keyed(favorites.filter { !$0.isDeleted }.map { fav in
            (fav.spotID, CloudFavorite.Digest(spotID: fav.spotID, name: fav.name, sortIndex: fav.sortIndex))
        })
        if let previous = meta.favoriteDigests {
            for id in previous.keys where currentFavs[id] == nil {
                meta.favoriteDeleted[id] = now
                meta.favoriteUpdatedAt[id] = nil
            }
            for (id, digest) in currentFavs where previous[id] != digest {
                meta.favoriteUpdatedAt[id] = now
                meta.favoriteDeleted[id] = nil
            }
        }
        meta.favoriteDigests = currentFavs

        let currentPlans = Self.keyed(plans.filter { !$0.isDeleted }.map { plan in
            (plan.planID, CloudPlan.Digest(planID: plan.planID, spotID: plan.spotID,
                                           start: plan.start, end: plan.end, scoreAtSave: plan.scoreAtSave))
        })
        if let previous = meta.planDigests {
            for id in previous.keys where currentPlans[id] == nil {
                meta.planDeleted[id] = now
                meta.planUpdatedAt[id] = nil
            }
            for (id, digest) in currentPlans where previous[id] != digest {
                meta.planUpdatedAt[id] = now
                meta.planDeleted[id] = nil
            }
        }
        meta.planDigests = currentPlans
    }

    /// Like `Dictionary(uniqueKeysWithValues:)` but never traps: SwiftData
    /// can briefly hand back two rows with the same id (an unsaved insert).
    private static func keyed<Key: Hashable, Value>(_ pairs: [(Key, Value)]) -> [Key: Value] {
        Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Apply merged results to SwiftData

    private func applyFavorites(_ merged: CloudFavoritesPayload, local: [FavoriteSpot], context: ModelContext) {
        let localByID = Self.keyed(local.filter { !$0.isDeleted }.map { ($0.spotID, $0) })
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
        let localByID = Self.keyed(local.filter { !$0.isDeleted }.map { ($0.planID, $0) })
        // The merge already collapsed duplicates (same spot and window), so
        // local ends up holding exactly `merged.items`.
        var keptByKey: [CloudPlan.DuplicateKey: PicnicPlan] = [:]
        for item in merged.items {
            if let existing = localByID[item.planID] {
                if existing.spotName != item.spotName { existing.spotName = item.spotName }
                if existing.tz != item.tz { existing.tz = item.tz }
                if CloudSyncRules.whole(existing.start) != item.start { existing.start = item.start }
                if CloudSyncRules.whole(existing.end) != item.end { existing.end = item.end }
                if existing.scoreAtSave != item.scoreAtSave { existing.scoreAtSave = item.scoreAtSave }
                keptByKey[item.duplicateKey] = existing
            } else {
                let inserted = PicnicPlan(cloud: item)
                context.insert(inserted)
                keptByKey[item.duplicateKey] = inserted
            }
        }

        let liveIDs = Set(merged.items.map(\.planID))
        for (id, existing) in localByID where !liveIDs.contains(id) {
            if let serverID = existing.serverID {
                let key = CloudPlan.DuplicateKey(spotID: existing.spotID, start: existing.start, end: existing.end)
                if let winner = keptByKey[key], winner.serverID == nil {
                    // A duplicate of a kept plan: the alerts move over to it.
                    winner.adoptServerState(from: existing)
                } else {
                    onPlanRemoved?(serverID)
                }
            }
            context.delete(existing)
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

private extension PicnicPlan {
    /// Takes over another copy's server plan (alerts and share link).
    func adoptServerState(from other: PicnicPlan) {
        serverID = other.serverID
        shareToken = other.shareToken
        serverState = other.serverState
        serverScore = other.serverScore
        serverCapReason = other.serverCapReason
        altType = other.altType
        altStart = other.altStart
        altEnd = other.altEnd
        altSpotID = other.altSpotID
        altSpotName = other.altSpotName
        altSpotKind = other.altSpotKind
        altScore = other.altScore
        alertOpenedAt = other.alertOpenedAt
    }
}
