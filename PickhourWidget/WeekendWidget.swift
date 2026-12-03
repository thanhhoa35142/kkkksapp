import AppIntents
import SwiftUI
import WidgetKit

// This Weekend: Saturday or Sunday? The best picnic window of each weekend
// day, side by side, for the area around the user, the saved spots, a pinned
// spot or a city.
//
// Free: a verdict per day ("Great" / "Good" / "Not great") with its peak
// score — enough to plan around, and the reason to open Plus. Plus: the spot
// and the hours, and a Save button that makes the window a picnic plan
// without opening the app.

struct WeekendWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetBridge.weekendKind, intent: WeekendWidgetIntent.self, provider: WeekendProvider()) { entry in
            WeekendWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("This Weekend")
        .description("Saturday or Sunday? The best time for a picnic this weekend.")
        .supportedFamilies(Self.families)
    }

    private static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular]
        #else
        [.systemSmall, .systemMedium]
        #endif
    }
}

// MARK: - Data

/// How good a weekend day looks.
enum WeekendVerdict: Equatable {
    case great, good, poor

    static let greatScore = 75

    init(best: WidgetWindow?) {
        guard let best else { self = .poor; return }
        self = best.score >= Self.greatScore ? .great : .good
    }

    var title: String {
        switch self {
        case .great: String(localized: "Great")
        case .good: String(localized: "Good")
        case .poor: String(localized: "Not great")
        }
    }

    var symbol: String {
        switch self {
        case .great: "sun.max.fill"
        case .good: "cloud.sun.fill"
        case .poor: "cloud.rain.fill"
        }
    }
}

/// One weekend day: its best window (nil when no window is good enough) and
/// the best hourly score in daylight.
struct WeekendDay: Equatable {
    let day: Date
    let timeZone: TimeZone
    let best: WidgetWindow?
    let peak: Int?

    var verdict: WeekendVerdict { WeekendVerdict(best: best) }
    /// The ring's score: the window's, else the day's peak hour.
    var score: Int? { best?.score ?? peak }

    /// "Sat".
    var shortName: String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = timeZone
        return day.formatted(style)
    }

    /// "Saturday".
    var longName: String {
        var style = Date.FormatStyle.dateTime.weekday(.wide)
        style.timeZone = timeZone
        return day.formatted(style)
    }
}

struct WeekendEntry: TimelineEntry {
    enum State: Equatable {
        case ready
        case noPlace
        case plusRequired
        case failed
    }

    let date: Date
    let placeName: String
    let state: State
    /// Saturday and Sunday (only Sunday on a Sunday), chronological.
    var days: [WeekendDay] = []
    /// Plus: the next best window that is not a day's best (another spot).
    var runnerUp: WidgetWindow? = nil
    /// Free: verdicts only, no spot or hours.
    var isLocked = false
    var relevance: TimelineEntryRelevance? = nil

    var bestDay: WeekendDay? {
        days.filter { $0.best != nil }.max { ($0.best?.score ?? 0) < ($1.best?.score ?? 0) }
    }

    var hasWindow: Bool { bestDay != nil }

    static var lockedPlaceholder: WeekendEntry {
        var entry = placeholder
        entry.isLocked = true
        return entry
    }

    static var placeholder: WeekendEntry {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        // The coming Saturday (today on a Saturday), whatever day it is.
        let today = calendar.startOfDay(for: .now)
        let toSaturday = (7 - calendar.component(.weekday, from: today)) % 7
        let sat = calendar.date(byAdding: .day, value: toSaturday, to: today) ?? today
        let sun = calendar.date(byAdding: .day, value: 1, to: sat) ?? sat
        let satStart = calendar.date(bySettingHour: 11, minute: 0, second: 0, of: sat) ?? sat
        let sunStart = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: sun) ?? sun
        return WeekendEntry(
            date: .now,
            placeName: "Amsterdam",
            state: .ready,
            days: [
                WeekendDay(day: sat, timeZone: .current, peak: 88, best: WidgetWindow(
                    spotID: UUID(), name: "Vondelpark", timeZone: .current,
                    start: satStart, end: satStart.addingTimeInterval(3 * 3600), score: 86)),
                WeekendDay(day: sun, timeZone: .current, peak: 74, best: WidgetWindow(
                    spotID: UUID(), name: "Westerpark", timeZone: .current,
                    start: sunStart, end: sunStart.addingTimeInterval(2 * 3600), score: 71)),
            ]
        )
    }
}

private extension WeekendDay {
    init(day: Date, timeZone: TimeZone, peak: Int?, best: WidgetWindow?) {
        self.init(day: day, timeZone: timeZone, best: best, peak: peak)
    }
}

/// The weekend days still ahead, as daylight starts (WeekPlanner hours).
enum WeekendSchedule {
    /// Daylight hours left on the day of `start` (≥ 1).
    static func daylightHours(from start: Date, calendar: Calendar) -> Int {
        let hour = calendar.component(.hour, from: start)
        return max(1, WeekPlanner.lastHour - hour)
    }

    /// Saturday and Sunday daylight starts. On Saturday the day starts at the
    /// current hour; once a day's daylight is over it is dropped. From Sunday
    /// evening on, the next weekend (Saturday and Sunday).
    static func days(from now: Date, calendar: Calendar) -> [Date] {
        let thisHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let weekday = calendar.component(.weekday, from: now) // 1 = Sun, 7 = Sat
        let hour = calendar.component(.hour, from: now)
        let today = calendar.startOfDay(for: now)
        // A day still has a window if at least WeekPlanner.minHours of daylight are left.
        let dayStillOpen = hour < WeekPlanner.lastHour - WeekPlanner.minHours + 1

        func daylightStart(daysAhead: Int) -> Date? {
            guard let day = calendar.date(byAdding: .day, value: daysAhead, to: today) else { return nil }
            return calendar.date(bySettingHour: WeekPlanner.firstHour, minute: 0, second: 0, of: day)
        }

        var starts: [Date] = []
        switch weekday {
        case 7: // Saturday
            if dayStillOpen, let sat = daylightStart(daysAhead: 0) { starts.append(max(thisHour, sat)) }
            if let sun = daylightStart(daysAhead: 1) { starts.append(sun) }
        case 1: // Sunday
            if dayStillOpen, let sun = daylightStart(daysAhead: 0) {
                starts.append(max(thisHour, sun))
            } else {
                if let sat = daylightStart(daysAhead: 6) { starts.append(sat) }
                if let sun = daylightStart(daysAhead: 7) { starts.append(sun) }
            }
        default: // Monday (2) … Friday (6)
            let toSaturday = 7 - weekday
            if let sat = daylightStart(daysAhead: toSaturday) { starts.append(sat) }
            if let sun = daylightStart(daysAhead: toSaturday + 1) { starts.append(sun) }
        }
        return starts
    }

    /// Smart Stack: rises from Thursday noon (planning the weekend) to
    /// Sunday afternoon, more when a day looks great.
    static func relevance(now: Date, calendar: Calendar, bestScore: Int?) -> TimelineEntryRelevance {
        let weekday = calendar.component(.weekday, from: now)
        let hour = calendar.component(.hour, from: now)
        let base: Float
        switch weekday {
        case 5 where hour >= 12: base = 0.5  // Thursday afternoon
        case 6: base = 0.7                   // Friday
        case 7 where hour < 18: base = 0.8   // Saturday
        case 1 where hour < 15: base = 0.6   // Sunday
        default: base = 0.1
        }
        let bonus = Float(max(0, (bestScore ?? 0) - 60)) / 100 // up to 0.4
        return TimelineEntryRelevance(score: base + bonus, duration: 3 * 3600)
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
        let selection = configuration.place?.selection ?? .current
        WidgetBridge.noteConfiguration(kind: WidgetBridge.weekendKind, family: context.family.analyticsName,
                                       place: selection.analyticsName)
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
        let isPlus = snapshot.isPlus == true
        let selection = configuration.place?.selection ?? .current
        let placeLabel = selection == .current ? snapshot.placeName : (configuration.place?.title ?? snapshot.placeName)

        // Free gets the verdicts around them and for their saved spots;
        // pinning one spot or a city is Plus, as in Best Now.
        switch selection {
        case .spot, .city:
            guard isPlus else { return WeekendEntry(date: now, placeName: placeLabel, state: .plusRequired) }
        case .current, .saved:
            break
        }

        do {
            let (title, candidates, timeZone) = try await resolveCandidates(
                selection: selection, snapshot: snapshot, fallbackName: placeLabel)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let dayStarts = WeekendSchedule.days(from: now, calendar: calendar)
            guard !candidates.isEmpty, !dayStarts.isEmpty else {
                return WeekendEntry(date: now, placeName: title, state: .ready, isLocked: !isPlus,
                                    relevance: WeekendSchedule.relevance(now: now, calendar: calendar, bestScore: nil))
            }

            // One request per weekend day, all candidates at once.
            let ids = candidates.map(\.id)
            var merged: [UUID: [ScoredHour]] = [:]
            for start in dayStarts {
                let count = WeekendSchedule.daylightHours(from: start, calendar: calendar)
                let batch = try await WidgetAPI.hours(snapshot, ids: ids, from: start, hours: count)
                for (id, hours) in batch {
                    merged[id, default: []].append(contentsOf: hours)
                }
            }

            var windows: [WidgetWindow] = []
            var peakByDay: [Date: Int] = [:]
            for candidate in candidates {
                guard let raw = merged[candidate.id], !raw.isEmpty else { continue }
                let uncapped = raw.filter { $0.capReason == nil }
                for point in uncapped {
                    let hour = calendar.component(.hour, from: point.tsHour)
                    guard hour >= WeekPlanner.firstHour, hour < WeekPlanner.lastHour else { continue }
                    let day = calendar.startOfDay(for: point.tsHour)
                    peakByDay[day] = max(peakByDay[day] ?? 0, point.score)
                }
                windows += WeekPlanner.bestPerDay(uncapped, spotID: candidate.id, spotName: candidate.name,
                                                  timeZone: candidate.timeZone, now: now).map(WidgetWindow.init)
            }

            var days: [WeekendDay] = []
            for start in dayStarts {
                let day = calendar.startOfDay(for: start)
                let best = windows
                    .filter { calendar.isDate($0.start, inSameDayAs: day) }
                    .max { ($0.score, $1.start) < ($1.score, $0.start) }
                days.append(WeekendDay(day: day, timeZone: timeZone, best: best, peak: peakByDay[day]))
            }
            let bestIDs = Set(days.compactMap { $0.best.map { "\($0.spotID)-\($0.start.timeIntervalSince1970)" } })
            let runnerUp = windows
                .filter { !bestIDs.contains("\($0.spotID)-\($0.start.timeIntervalSince1970)") }
                .max { $0.score < $1.score }

            let bestScore = days.compactMap(\.best?.score).max()
            return WeekendEntry(
                date: now, placeName: title, state: .ready, days: days,
                runnerUp: isPlus ? runnerUp : nil, isLocked: !isPlus,
                relevance: WeekendSchedule.relevance(now: now, calendar: calendar, bestScore: bestScore))
        } catch {
            return WeekendEntry(date: now, placeName: placeLabel, state: .failed, isLocked: !isPlus)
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

        case .saved:
            let saved = Array(WidgetBridge.loadFavorites().prefix(12))
            if !saved.isEmpty {
                let list = saved.map { Candidate(id: $0.id, name: $0.name, timeZone: $0.timeZone) }
                return (String(localized: "Saved Spots"), list, list.first?.timeZone ?? .current)
            }
            // No saved spots (all removed since): the area around the user.
            return try await nearby(snapshot)

        case .city(let slug):
            if let city = WidgetBridge.loadCities().first(where: { $0.slug == slug }) {
                let citySnap = WidgetBridge.Snapshot(
                    latitude: city.latitude, longitude: city.longitude, placeName: city.name,
                    apiBaseURL: snapshot.apiBaseURL, usesMetric: snapshot.usesMetric, isPlus: true)
                let response = try await WidgetAPI.recommendations(citySnap, when: nil, limit: 5)
                let list = response.items.map { Candidate(id: $0.id, name: $0.displayName, timeZone: $0.timeZone) }
                return (city.name, list, city.timeZone)
            }
            // The city list wasn't synced yet.
            return try await nearby(snapshot)

        case .current:
            return try await nearby(snapshot)
        }
    }

    /// "Current Place": the area around the user, as in Best Now.
    private func nearby(_ snapshot: WidgetBridge.Snapshot) async throws -> (String, [Candidate], TimeZone) {
        let response = try await WidgetAPI.recommendations(snapshot, when: nil, limit: 5)
        let list = response.items.map { Candidate(id: $0.id, name: $0.displayName, timeZone: $0.timeZone) }
        return (snapshot.placeName, list, list.first?.timeZone ?? .current)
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
        case .accessoryInline: inline
        case .accessoryCircular: circular
        #endif
        case .systemMedium: medium
        default: small
        }
    }

    // MARK: Links

    private func tagged(_ url: URL) -> URL {
        WidgetBridge.tagged(url, kind: WidgetBridge.weekendTag)
    }

    private var paywallURL: URL { tagged(WidgetBridge.paywallURL) }

    private func url(for window: WidgetWindow) -> URL {
        tagged(WidgetBridge.spotURL(window.spotID, at: window.start))
    }

    /// Free and Plus-only configurations open the paywall; Plus the best day.
    private var focusURL: URL {
        if entry.state == .plusRequired || (entry.isLocked && entry.hasWindow) { return paywallURL }
        if !entry.isLocked, let best = entry.bestDay?.best { return url(for: best) }
        return tagged(WidgetBridge.appURL)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 4) {
            Text(entry.placeName.isEmpty ? String(localized: "Pickhour") : entry.placeName)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("This Weekend")
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
    }

    /// "Sat 86 · Sun 72" — one line, both days.
    private var comparisonLine: String {
        entry.days.map { day in
            if let score = day.score { return "\(day.shortName) \(score)" }
            return "\(day.shortName) –"
        }.joined(separator: " · ")
    }

    private var plusFooter: some View {
        Label("Best spot & time with Plus", systemImage: "lock.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var message: some View {
        switch entry.state {
        case .plusRequired:
            VStack(alignment: .leading, spacing: 2) {
                Label("Pickhour Plus", systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Pinning a spot or a city comes with Plus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        case .noPlace:
            Text("Open Pickhour and choose a place.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed:
            Text("Can't load scores right now.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .ready:
            Text("No good picnic window this weekend.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Ready and something to show (days, even if none has a window).
    private var showsDays: Bool { entry.state == .ready && !entry.days.isEmpty }

    // MARK: Small

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            if showsDays, entry.isLocked {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.days, id: \.day) { day in
                        FreeDayRow(day: day)
                    }
                }
                Spacer(minLength: 0)
                if entry.hasWindow { plusFooter }
            } else if showsDays, let best = entry.bestDay?.best {
                WidgetScoreRing(score: best.score, diameter: 36)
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
                    if entry.days.count > 1 {
                        Text(comparisonLine)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
            } else if showsDays {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.days, id: \.day) { day in
                        FreeDayRow(day: day)
                    }
                }
            } else {
                message
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(focusURL)
    }

    // MARK: Medium

    private var medium: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if showsDays {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(cards, id: \.id) { card in
                        DayCard(card: card, isLocked: entry.isLocked, isBest: card.id == bestCardID,
                                link: card.window.map(url(for:)))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                if entry.isLocked && entry.hasWindow { plusFooter }
            } else {
                Spacer(minLength: 0)
                message
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(focusURL)
    }

    /// Two cards: Saturday and Sunday, or (Sunday only) the day's best and
    /// the runner-up spot.
    private var cards: [DayCard.Model] {
        var list = entry.days.map {
            DayCard.Model(id: "\($0.day.timeIntervalSince1970)", title: $0.shortName,
                          verdict: $0.verdict, score: $0.score, window: $0.best)
        }
        if list.count == 1, !entry.isLocked, let runnerUp = entry.runnerUp {
            list.append(DayCard.Model(id: "runner-up", title: String(localized: "Also good"),
                                      verdict: WeekendVerdict(best: runnerUp), score: runnerUp.score,
                                      window: runnerUp))
        }
        return Array(list.prefix(2))
    }

    private var bestCardID: String? {
        guard cards.count > 1 else { return nil }
        return cards.filter { $0.window != nil }.max { ($0.score ?? 0) < ($1.score ?? 0) }?.id
    }

    // MARK: Accessories

    #if os(iOS)
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if showsDays, !entry.isLocked, let best = entry.bestDay?.best {
                Text(WidgetFormat.when(best))
                    .font(.caption)
                    .lineLimit(1)
                Text(best.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(comparisonLine)
                    .monospacedDigit()
                    .lineLimit(1)
            } else if showsDays {
                Text("This Weekend")
                    .font(.headline)
                    .lineLimit(1)
                ForEach(entry.days, id: \.day) { day in
                    Label("\(day.shortName) · \(day.verdict.title)", systemImage: day.verdict.symbol)
                        .lineLimit(1)
                }
            } else {
                Text("This Weekend")
                    .font(.headline)
                message.font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(focusURL)
    }

    private var inline: some View {
        Group {
            if showsDays {
                Label(comparisonLine, systemImage: entry.bestDay?.verdict.symbol ?? "sun.max")
            } else {
                Label("This Weekend", systemImage: "sun.max")
            }
        }
        .widgetURL(focusURL)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if showsDays, let day = entry.bestDay ?? entry.days.first {
                VStack(spacing: 0) {
                    Text(day.shortName)
                        .font(.caption2)
                    Text(verbatim: day.score.map { "\($0)" } ?? "–")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
            } else {
                Image(systemName: "sun.max")
            }
        }
        .widgetURL(focusURL)
    }
    #endif
}

/// Free (and no-window) day: "Sat ☀️ Great 86".
private struct FreeDayRow: View {
    let day: WeekendDay

    var body: some View {
        HStack(spacing: 6) {
            Text(day.shortName)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 30, alignment: .leading)
            Image(systemName: day.verdict.symbol)
                .symbolRenderingMode(.multicolor)
                .font(.subheadline)
            Text(day.verdict.title)
                .font(.subheadline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            if let score = day.score {
                Text("\(score)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(day.verdict == .poor ? Color.secondary : Color.accentColor)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One column of the medium widget.
private struct DayCard: View {
    struct Model {
        let id: String
        let title: String
        let verdict: WeekendVerdict
        let score: Int?
        let window: WidgetWindow?
    }

    let card: Model
    let isLocked: Bool
    let isBest: Bool
    let link: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let link, !isLocked {
                Link(destination: link) { summary }
            } else {
                summary
            }
            Spacer(minLength: 0)
            if !isLocked, let window = card.window {
                SaveButton(window: window)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isBest ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(card.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isBest ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                if isBest {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Best day")
                }
                Spacer(minLength: 0)
                WidgetScoreRing(score: card.score, diameter: 26)
            }
            if isLocked || card.window == nil {
                Label(card.verdict.title, systemImage: card.verdict.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else if let window = card.window {
                Text(window.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(WidgetFormat.range(window))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}

/// Saves the window as a picnic plan without opening the app.
private struct SaveButton: View {
    let window: WidgetWindow

    var body: some View {
        if WidgetBridge.isPlanned(spotID: window.spotID, start: window.start) {
            Label("Planned", systemImage: "checkmark.circle.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
        } else {
            Button(intent: SaveWeekendPlanIntent(window: window)) {
                Label("Save", systemImage: "calendar.badge.plus")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.mini)
            .tint(.accentColor)
        }
    }
}

#Preview(as: .systemMedium) {
    WeekendWidget()
} timeline: {
    WeekendEntry.placeholder
}

#Preview("Free", as: .systemSmall) {
    WeekendWidget()
} timeline: {
    WeekendEntry.lockedPlaceholder
}
