import SwiftUI
import WidgetKit

// Plus widget: the best upcoming weekend (Saturday / Sunday) picnic window
// across the user's saved spots, a pinned spot, or a chosen city.

struct WeekendWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetBridge.weekendKind, intent: WeekendWidgetIntent.self, provider: WeekendProvider()) { entry in
            WeekendWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("This Weekend")
        .description("The best picnic window this weekend.")
        .supportedFamilies(Self.families)
    }

    private static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .accessoryRectangular]
        #else
        [.systemSmall, .systemMedium]
        #endif
    }
}

// MARK: - Data

struct WeekendEntry: TimelineEntry {
    enum State: Equatable {
        case windows([WidgetWindow])
        case noWindow
        case noPlace
        case plusRequired
        case failed
    }

    let date: Date
    let placeName: String
    let state: State

    static var placeholder: WeekendEntry {
        let cal = Calendar.current
        let sat = WeekendSchedule.days(from: .now, calendar: cal).first ?? .now
        let start = cal.date(bySettingHour: 14, minute: 0, second: 0, of: sat) ?? sat
        let end = start.addingTimeInterval(3 * 3600)
        let sun = start.addingTimeInterval(24 * 3600)
        return WeekendEntry(
            date: .now,
            placeName: "Amsterdam",
            state: .windows([
                WidgetWindow(spotID: UUID(), name: "Vondelpark", timeZone: .current, start: start, end: end, score: 86),
                WidgetWindow(spotID: UUID(), name: "Westerpark", timeZone: .current, start: sun, end: sun.addingTimeInterval(3 * 3600), score: 79),
            ])
        )
    }
}

/// Computes the upcoming Saturday and Sunday daylight starts (08:00 local).
enum WeekendSchedule {
    static let daylightHours = 12 // 08:00–20:00

    /// Returns 1 or 2 start timestamps covering the upcoming weekend's daylight
    /// hours (`firstHour..<lastHour`). On Sunday evening, moves to next weekend.
    static func days(from now: Date, calendar: Calendar) -> [Date] {
        let thisHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let weekday = calendar.component(.weekday, from: now) // 1 = Sun, 7 = Sat
        let hour = calendar.component(.hour, from: now)
        let today = calendar.startOfDay(for: now)

        var starts: [Date] = []
        if weekday == 7 { // Saturday
            if hour < WeekPlanner.lastHour - 1 {
                let sat8 = calendar.date(bySettingHour: WeekPlanner.firstHour, minute: 0, second: 0, of: today) ?? today
                starts.append(max(thisHour, sat8))
            }
            if let sun = calendar.date(byAdding: .day, value: 1, to: today),
               let sun8 = calendar.date(bySettingHour: WeekPlanner.firstHour, minute: 0, second: 0, of: sun) {
                starts.append(sun8)
            }
        } else if weekday == 1 { // Sunday
            if hour < WeekPlanner.lastHour - 1 {
                let sun8 = calendar.date(bySettingHour: WeekPlanner.firstHour, minute: 0, second: 0, of: today) ?? today
                starts.append(max(thisHour, sun8))
            } else {
                // Sunday evening: look ahead to next Saturday (6 days out).
                if let nextSat = calendar.date(byAdding: .day, value: 6, to: today),
                   let sat8 = calendar.date(bySettingHour: WeekPlanner.firstHour, minute: 0, second: 0, of: nextSat) {
                    starts.append(sat8)
                }
            }
        } else {
            // Monday (2) through Friday (6): upcoming Saturday & Sunday.
            let daysToSat = 7 - weekday
            if let sat = calendar.date(byAdding: .day, value: daysToSat, to: today),
               let sat8 = calendar.date(bySettingHour: WeekPlanner.firstHour, minute: 0, second: 0, of: sat) {
                starts.append(sat8)
            }
            if let sun = calendar.date(byAdding: .day, value: daysToSat + 1, to: today),
               let sun8 = calendar.date(bySettingHour: WeekPlanner.firstHour, minute: 0, second: 0, of: sun) {
                starts.append(sun8)
            }
        }
        return starts
    }
}

struct WeekendProvider: AppIntentTimelineProvider {
    typealias Entry = WeekendEntry
    typealias Intent = WeekendWidgetIntent

    func placeholder(in context: Context) -> WeekendEntry { .placeholder }

    func snapshot(for configuration: WeekendWidgetIntent, in context: Context) async -> WeekendEntry {
        if context.isPreview { return .placeholder }
        return await load(configuration: configuration)
    }

    func timeline(for configuration: WeekendWidgetIntent, in context: Context) async -> Timeline<WeekendEntry> {
        let now = Date.now
        let entry = await load(configuration: configuration, now: now)
        let refresh: Date = entry.state == .failed
            ? now.addingTimeInterval(15 * 60)
            : now.addingTimeInterval(3 * 3600)
        return Timeline(entries: [entry], policy: .after(refresh))
    }

    private struct Candidate {
        let id: UUID
        let name: String
        let timeZone: TimeZone
    }

    private func load(configuration: WeekendWidgetIntent, now: Date = .now) async -> WeekendEntry {
        guard let snapshot = WidgetBridge.load() else {
            return WeekendEntry(date: now, placeName: "", state: .noPlace)
        }
        let placeLabel = configuration.place.flatMap { $0.selection == .current ? nil : $0.title } ?? snapshot.placeName
        guard snapshot.isPlus == true else {
            return WeekendEntry(date: now, placeName: placeLabel, state: .plusRequired)
        }

        let selection = configuration.place?.selection ?? .current
        do {
            let (title, candidates, timeZone) = try await resolveCandidates(selection: selection, snapshot: snapshot, fallbackName: placeLabel)
            guard !candidates.isEmpty else {
                return WeekendEntry(date: now, placeName: title, state: .noWindow)
            }

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let dayStarts = WeekendSchedule.days(from: now, calendar: calendar)
            guard !dayStarts.isEmpty else {
                return WeekendEntry(date: now, placeName: title, state: .noWindow)
            }

            let ids = candidates.map(\.id)
            var merged: [UUID: [ScoredHour]] = [:]
            for start in dayStarts {
                let batch = try await WidgetAPI.hours(snapshot, ids: ids, from: start, hours: WeekendSchedule.daylightHours)
                for (id, hours) in batch {
                    merged[id, default: []].append(contentsOf: hours)
                }
            }

            // Pick the best window per weekend day (and overall top windows).
            var bestByDay: [Date: WidgetWindow] = [:]
            var allWindows: [WidgetWindow] = []
            for candidate in candidates {
                guard let raw = merged[candidate.id], !raw.isEmpty else { continue }
                let uncapped = raw.filter { $0.capReason == nil }
                let found = WeekPlanner.bestPerDay(uncapped, spotID: candidate.id, spotName: candidate.name,
                                                   timeZone: candidate.timeZone, now: now)
                var spotCal = Calendar(identifier: .gregorian)
                spotCal.timeZone = candidate.timeZone
                for w in found {
                    let window = WidgetWindow(w)
                    allWindows.append(window)
                    let dayKey = spotCal.startOfDay(for: w.start)
                    if let current = bestByDay[dayKey] {
                        if window.score > current.score { bestByDay[dayKey] = window }
                    } else {
                        bestByDay[dayKey] = window
                    }
                }
            }

            guard !allWindows.isEmpty else {
                return WeekendEntry(date: now, placeName: title, state: .noWindow)
            }

            // Lead with the highest-scoring weekend day, then the other day (if any),
            // then the runner-up spot on the peak day so Medium shows up to 3 rows.
            var picked = bestByDay.values.sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.start < $1.start
            }
            let pickedIDs = Set(picked.map { "\($0.spotID)-\($0.start.timeIntervalSince1970)" })
            let extras = allWindows
                .filter { !pickedIDs.contains("\($0.spotID)-\($0.start.timeIntervalSince1970)") }
                .sorted { $0.score > $1.score }
            picked.append(contentsOf: extras.prefix(max(0, 3 - picked.count)))

            return WeekendEntry(date: now, placeName: title, state: .windows(Array(picked.prefix(3))))
        } catch {
            return WeekendEntry(date: now, placeName: placeLabel, state: .failed)
        }
    }

    private func resolveCandidates(selection: WidgetPlaceEntity.Selection, snapshot: WidgetBridge.Snapshot,
                                   fallbackName: String) async throws -> (String, [Candidate], TimeZone) {
        switch selection {
        case .spot(let spotID):
            if let saved = WidgetBridge.loadFavorites().first(where: { $0.id == spotID }) {
                return (saved.name, [Candidate(id: saved.id, name: saved.name, timeZone: saved.timeZone)], saved.timeZone)
            }
            return (fallbackName, [Candidate(id: spotID, name: fallbackName, timeZone: .current)], .current)

        case .city(let slug):
            if let city = WidgetBridge.loadCities().first(where: { $0.slug == slug }) {
                let citySnap = WidgetBridge.Snapshot(
                    latitude: city.latitude, longitude: city.longitude, placeName: city.name,
                    apiBaseURL: snapshot.apiBaseURL, usesMetric: snapshot.usesMetric, isPlus: true)
                let response = try await WidgetAPI.recommendations(citySnap, when: nil, limit: 5)
                let list = response.items.map { Candidate(id: $0.id, name: $0.displayName, timeZone: $0.timeZone) }
                return (city.name, list, city.timeZone)
            }
            // Fallback to current snapshot if city list wasn't synced yet.
            let response = try await WidgetAPI.recommendations(snapshot, when: nil, limit: 5)
            let list = response.items.map { Candidate(id: $0.id, name: $0.displayName, timeZone: $0.timeZone) }
            return (snapshot.placeName, list, list.first?.timeZone ?? .current)

        case .current:
            let saved = Array(WidgetBridge.loadFavorites().prefix(12))
            if !saved.isEmpty {
                let list = saved.map { Candidate(id: $0.id, name: $0.name, timeZone: $0.timeZone) }
                return (String(localized: "Saved spots"), list, list.first?.timeZone ?? .current)
            }
            let response = try await WidgetAPI.recommendations(snapshot, when: nil, limit: 5)
            let list = response.items.map { Candidate(id: $0.id, name: $0.displayName, timeZone: $0.timeZone) }
            return (snapshot.placeName, list, list.first?.timeZone ?? .current)
        }
    }
}

// MARK: - Views

struct WeekendWidgetView: View {
    let entry: WeekendEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryRectangular: rectangular
        #endif
        case .systemMedium: medium
        default: small
        }
    }

    private var windows: [WidgetWindow] {
        if case .windows(let list) = entry.state { return list }
        return []
    }

    private var focusURL: URL {
        if case .plusRequired = entry.state { return WidgetBridge.paywallURL }
        if let first = windows.first {
            return WidgetBridge.spotURL(first.spotID, at: first.start)
        }
        return WidgetBridge.appURL
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(entry.placeName.isEmpty ? String(localized: "Pickhour") : entry.placeName)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(entry.state == .plusRequired ? String(localized: "Plus") : String(localized: "Weekend"))
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            if let best = windows.first {
                WidgetScoreRing(score: best.score, diameter: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(best.name)
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    Text(WidgetFormat.when(best))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            } else {
                message
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(focusURL)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if windows.isEmpty {
                Spacer(minLength: 0)
                message
                Spacer(minLength: 0)
            } else {
                ForEach(Array(windows.prefix(3).enumerated()), id: \.offset) { _, window in
                    Link(destination: WidgetBridge.spotURL(window.spotID, at: window.start)) {
                        HStack(spacing: 10) {
                            WidgetScoreRing(score: window.score, diameter: 30)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(window.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(WidgetFormat.when(window))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(focusURL)
    }

    @ViewBuilder
    private var message: some View {
        switch entry.state {
        case .plusRequired:
            VStack(alignment: .leading, spacing: 2) {
                Label("Pickhour Plus", systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Weekend widget comes with Plus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        case .noWindow:
            Text("No good picnic window this weekend.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .noPlace:
            Text("Open Pickhour and choose a place.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed:
            Text("Can't load scores right now.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .windows:
            EmptyView()
        }
    }

    #if os(iOS)
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let best = windows.first {
                Text(WidgetFormat.when(best))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(best.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("Score \(best.score)")
                    .monospacedDigit()
                    .lineLimit(1)
            } else {
                Text("This Weekend")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                message.font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(focusURL)
    }
    #endif
}

#Preview(as: .systemMedium) {
    WeekendWidget()
} timeline: {
    WeekendEntry.placeholder
}
