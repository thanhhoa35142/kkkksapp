import Foundation

/// The 7-day forecast and spot details, shared by the week plan, plan statuses
/// and spot detail. Reuses fresh entries in memory for 10 minutes, coalesces
/// concurrent asks, and persists JSON to the app Caches directory so saved
/// spots and plans stay readable offline at parks with weak signal (spec §4).
actor ForecastCache {
    static let shared = ForecastCache()

    static let maxAge: TimeInterval = 600
    /// Offline fallback horizon: a 7-day forecast still has useful hours for
    /// up to 7 days after it was fetched.
    static let staleMaxAge: TimeInterval = 7 * 86_400
    /// Bounds memory; Saved holds at most 10 spots plus a few plans/details.
    static let capacity = 40

    private struct DiskEntry<T: Codable>: Codable {
        let fetchedAt: Date
        let value: T
    }

    private var entries: [UUID: (fetchedAt: Date, points: [ForecastPoint])] = [:]
    private var detailEntries: [UUID: (fetchedAt: Date, detail: SpotDetail)] = [:]
    private var inFlight: [UUID: Task<[ForecastPoint], Error>] = [:]
    private var detailInFlight: [UUID: Task<SpotDetail, Error>] = [:]
    private let fetch: @Sendable (UUID) async throws -> [ForecastPoint]
    private let fetchDetail: @Sendable (UUID) async throws -> SpotDetail
    private let useDisk: Bool

    init(
        fetch: @escaping @Sendable (UUID) async throws -> [ForecastPoint] = { id in
            try await AppConfig.apiClient.forecast(spotID: id)
        },
        fetchDetail: @escaping @Sendable (UUID) async throws -> SpotDetail = { id in
            try await AppConfig.apiClient.spot(id: id)
        },
        useDisk: Bool = true
    ) {
        self.fetch = fetch
        self.fetchDetail = fetchDetail
        self.useDisk = useDisk
    }

    func forecast(spotID: UUID, now: Date = .now) async throws -> [ForecastPoint] {
        try await forecastWithMeta(spotID: spotID, now: now).points
    }

    /// Returns `(points, offlineAt)`. `offlineAt` is nil for live or fresh
    /// cached data, and the last-fetched timestamp when served stale offline.
    func forecastWithMeta(spotID: UUID, now: Date = .now) async throws -> (points: [ForecastPoint], offlineAt: Date?) {
        if let entry = entries[spotID], now.timeIntervalSince(entry.fetchedAt) < Self.maxAge {
            return (entry.points, nil)
        }
        if let running = inFlight[spotID] {
            return (try await running.value, nil)
        }
        let fetch = self.fetch
        let task = Task { try await fetch(spotID) }
        inFlight[spotID] = task
        defer { inFlight[spotID] = nil }
        do {
            let points = try await task.value
            let fetchedAt = Date.now
            store(points, for: spotID, at: fetchedAt)
            writeDisk(DiskEntry(fetchedAt: fetchedAt, value: points), file: "forecast-\(spotID.uuidString).json")
            return (points, nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let stale = staleForecast(for: spotID, now: now) {
                return (stale.points, stale.fetchedAt)
            }
            throw error
        }
    }

    /// Returns `(detail, offlineAt)` with the same fresh-in-RAM + stale-offline
    /// disk fallback as `forecastWithMeta`.
    func spot(id: UUID, now: Date = .now) async throws -> (detail: SpotDetail, offlineAt: Date?) {
        if let entry = detailEntries[id], now.timeIntervalSince(entry.fetchedAt) < Self.maxAge {
            return (entry.detail, nil)
        }
        if let running = detailInFlight[id] {
            return (try await running.value, nil)
        }
        let fetchDetail = self.fetchDetail
        let task = Task { try await fetchDetail(id) }
        detailInFlight[id] = task
        defer { detailInFlight[id] = nil }
        do {
            let detail = try await task.value
            let fetchedAt = Date.now
            storeDetail(detail, for: id, at: fetchedAt)
            writeDisk(DiskEntry(fetchedAt: fetchedAt, value: detail), file: "spot-\(id.uuidString).json")
            return (detail, nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let stale = staleDetail(for: id, now: now) {
                return (stale.detail, stale.fetchedAt)
            }
            throw error
        }
    }

    /// Clears RAM and on-disk caches (Settings → Delete My Data).
    func clear() {
        entries = [:]
        detailEntries = [:]
        guard let dir = cacheDir() else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - RAM & Disk helpers

    private func store(_ points: [ForecastPoint], for spotID: UUID, at date: Date) {
        entries[spotID] = (date, points)
        guard entries.count > Self.capacity else { return }
        let excess = entries.count - Self.capacity
        for key in entries.sorted(by: { $0.value.fetchedAt < $1.value.fetchedAt }).prefix(excess).map(\.key) {
            entries[key] = nil
        }
    }

    private func storeDetail(_ detail: SpotDetail, for spotID: UUID, at date: Date) {
        detailEntries[spotID] = (date, detail)
        guard detailEntries.count > Self.capacity else { return }
        let excess = detailEntries.count - Self.capacity
        for key in detailEntries.sorted(by: { $0.value.fetchedAt < $1.value.fetchedAt }).prefix(excess).map(\.key) {
            detailEntries[key] = nil
        }
    }

    private func staleForecast(for spotID: UUID, now: Date) -> (fetchedAt: Date, points: [ForecastPoint])? {
        if let entry = entries[spotID], now.timeIntervalSince(entry.fetchedAt) < Self.staleMaxAge {
            return entry
        }
        guard let disk: DiskEntry<[ForecastPoint]> = readDisk(file: "forecast-\(spotID.uuidString).json"),
              now.timeIntervalSince(disk.fetchedAt) < Self.staleMaxAge else { return nil }
        store(disk.value, for: spotID, at: disk.fetchedAt)
        return (disk.fetchedAt, disk.value)
    }

    private func staleDetail(for spotID: UUID, now: Date) -> (fetchedAt: Date, detail: SpotDetail)? {
        if let entry = detailEntries[spotID], now.timeIntervalSince(entry.fetchedAt) < Self.staleMaxAge {
            return entry
        }
        guard let disk: DiskEntry<SpotDetail> = readDisk(file: "spot-\(spotID.uuidString).json"),
              now.timeIntervalSince(disk.fetchedAt) < Self.staleMaxAge else { return nil }
        storeDetail(disk.value, for: spotID, at: disk.fetchedAt)
        return (disk.fetchedAt, disk.value)
    }

    private func cacheDir() -> URL? {
        guard useDisk, !UITestFixtures.isActive else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("pickhour-cache", isDirectory: true)
    }

    private func writeDisk<T: Codable>(_ entry: DiskEntry<T>, file: String) {
        guard let dir = cacheDir() else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(file)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entry) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func readDisk<T: Codable>(file: String) -> DiskEntry<T>? {
        guard let dir = cacheDir() else { return nil }
        let url = dir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DiskEntry<T>.self, from: data)
    }
}
