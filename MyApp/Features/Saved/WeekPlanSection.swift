import Observation
import SwiftData
import SwiftUI

/// Thursday-evening "your weekend plan" push for the saved places (Plus).
/// The server owns the schedule; the app only sends the place list.
@MainActor @Observable
final class WeekendDigestModel {
    private(set) var enabled = false
    private(set) var isBusy = false
    private(set) var isLoaded = false
    private var sentIDs: Set<UUID> = []

    private var api: APIClient { AppConfig.apiClient }

    func load() async {
        guard !isLoaded else { return }
        do {
            let digest = try await api.weeklyDigest(deviceID: DeviceIdentity.deviceID)
            enabled = digest?.enabled ?? false
            sentIDs = Set(digest?.spotIds ?? [])
            isLoaded = true
        } catch {
            Log.api.error("digest load failed: \(ErrorSummary.describe(error), privacy: .public)")
        }
    }

    /// Toggle. Turning on asks for notification permission first.
    func set(_ on: Bool, spotIDs: [UUID], app: AppState) async {
        isBusy = true
        defer { isBusy = false }
        if on {
            let granted = await PushManager.shared.requestAuthorization()
            if granted { await PushManager.shared.registerIfAuthorized() }
        }
        let previous = enabled
        enabled = on
        do {
            let digest = try await api.setWeeklyDigest(deviceID: DeviceIdentity.deviceID, spotIDs: spotIDs, enabled: on)
            sentIDs = Set(digest.spotIds)
            app.track(on ? "digest_enabled" : "digest_disabled")
        } catch let error as APIError where error.code == "plan_limit" {
            enabled = previous
            app.paywall = .planner
        } catch {
            enabled = previous
            Log.api.error("digest save failed: \(ErrorSummary.describe(error), privacy: .public)")
        }
    }

    /// Keeps the server's list in step with Saved while the push is on.
    func sync(spotIDs: [UUID]) async {
        guard isLoaded, enabled, !isBusy, Set(spotIDs) != sentIDs, !spotIDs.isEmpty else { return }
        do {
            let digest = try await api.setWeeklyDigest(deviceID: DeviceIdentity.deviceID, spotIDs: spotIDs, enabled: true)
            // Merged spots come back under their new id — remember the
            // request too so we don't resend on every appearance.
            sentIDs = Set(digest.spotIds).union(spotIDs)
        } catch {
            Log.api.error("digest sync failed: \(ErrorSummary.describe(error), privacy: .public)")
        }
    }
}

/// Reload trigger for the plan: Saved list changed or plan changed.
struct PlanKey: Equatable {
    let ids: [UUID]
    let plus: Bool
}

/// S3 › This Week — best window of each day across saved places (Plus).
/// Free sees one locked row that opens the paywall (`reason: planner`).
/// Used in the Saved tab (push) and the iPad/Mac sidebar (select).
struct WeekPlanSection: View {
    let favorites: [FavoriteSpot]
    let plan: WeekPlanModel
    var rowStyle: BestNowRows.RowStyle = .push

    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var picnicPlans: [PicnicPlan]
    @State private var digest = WeekendDigestModel()
    #if os(iOS)
    @State private var calendarWindow: PlanWindow?
    #endif

    private var spotIDs: [UUID] { favorites.map(\.spotID) }

    private var freeTeaser: String? {
        guard !app.isPlus, plan.phase == .loaded, !plan.days.isEmpty,
              let peak = plan.days.map(\.score).max() else { return nil }
        let count = plan.days.count
        if count == 1 {
            return String(localized: "1 good picnic day this week · peaks at \(peak)")
        }
        return String(localized: "\(count) good picnic days this week · peaks at \(peak)")
    }

    var body: some View {
        Section {
            if app.isPlus {
                plusContent
            } else {
                Button {
                    app.plannerTeaser = freeTeaser
                    app.paywall = .planner
                } label: {
                    Label(freeTeaser ?? String(localized: "See the best times this week"), systemImage: "lock.fill")
                        .monospacedDigit()
                }
            }
        } header: {
            Text("This Week")
        } footer: {
            if app.isPlus, favorites.count > WeekPlanModel.maxSpots {
                Text("Planned from your first \(WeekPlanModel.maxSpots) places.")
            } else if !app.isPlus {
                Text("Plus finds the best 2–4 hours of each day across your saved places.")
            }
        }
    }

    @ViewBuilder
    private var plusContent: some View {
        switch plan.phase {
        case .idle, .loading:
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .accessibilityLabel(Text("Loading this week's plan"))
        case .failed:
            Text("Couldn't load this week's plan.")
                .foregroundStyle(.secondary)
        case .loaded:
            if plan.days.isEmpty {
                Text("No good picnic time at your saved places this week.")
                    .foregroundStyle(.secondary)
            }
            ForEach(plan.days) { window in
                row(window)
            }
        }
        Toggle(isOn: Binding(
            get: { digest.enabled },
            set: { on in Task { await digest.set(on, spotIDs: spotIDs, app: app) } }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Weekend plan on Thursday")
                Text("A heads-up with the best time this weekend.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(digest.isBusy || !digest.isLoaded)
        .task(id: spotIDs) {
            await digest.load()
            await digest.sync(spotIDs: spotIDs)
        }
        // On one stable row (plan rows come and go): the system event editor.
        #if os(iOS)
        .sheet(item: $calendarWindow) { window in
            CalendarEventSheet(
                title: String(localized: "Picnic at \(window.spotName)"),
                start: window.start, end: window.end, timeZone: window.timeZone,
                url: SpotLink.shareURL(spotID: window.spotID, at: window.start) ?? mapsURL(for: window)) { calendarWindow = nil }
                .ignoresSafeArea()
        }
        #endif
    }

    @ViewBuilder
    private func row(_ window: PlanWindow) -> some View {
        switch rowStyle {
        case .push:
            NavigationLink(value: SpotHourLink(spotID: window.spotID, hour: window.start)) { PlanWindowRow(window: window) }
                .simultaneousGesture(TapGesture().onEnded { app.track("plan_opened") })
                .contextMenu { planActions(window) }
                .swipeActions(edge: .leading) {
                    if !PicnicPlans.contains(window, in: picnicPlans) {
                        Button("Plan It", systemImage: "calendar.badge.plus") { planIt(window) }
                            .tint(.brand)
                    }
                }
        case .select:
            PlanWindowRow(window: window)
                .tag(window.spotID)
                .simultaneousGesture(TapGesture().onEnded {
                    app.detailFocus = AppState.DetailFocus(spotID: window.spotID, hour: window.start)
                    app.track("plan_opened")
                })
                .contextMenu { planActions(window) }
        }
    }

    /// Long-press / right-click: share the window as a line of text
    /// ("Sat 2 PM–6 PM · Vondelpark · 84") with the Apple Maps link, and on
    /// iOS add it to Calendar through the system event editor.
    @ViewBuilder
    private func planActions(_ window: PlanWindow) -> some View {
        let text = window.shareText
        if !PicnicPlans.contains(window, in: picnicPlans) {
            Button("Plan It", systemImage: "calendar.badge.plus") { planIt(window) }
        }
        if let url = SpotLink.shareURL(spotID: window.spotID, at: window.start) ?? mapsURL(for: window) {
            ShareLink(item: url, subject: Text(window.spotName), message: Text(text)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        } else {
            ShareLink(item: text) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        #if os(iOS)
        Button("Add to Calendar", systemImage: "calendar.badge.plus") {
            calendarWindow = window
            app.track("plan_calendar")
        }
        #endif
    }

    /// Saves the window to Saved › Plans (on device).
    private func planIt(_ window: PlanWindow) {
        guard PicnicPlans.add(window, existing: picnicPlans, context: context) else { return }
        app.track("plan_created", ["source": .string(PicnicPlans.Source.week.rawValue)])
    }

    private func mapsURL(for window: PlanWindow) -> URL? {
        guard let favorite = favorites.first(where: { $0.spotID == window.spotID }),
              let latitude = favorite.latitude, let longitude = favorite.longitude else { return nil }
        return SpotLink.mapsURL(name: window.spotName, latitude: latitude, longitude: longitude)
    }
}

/// "Saturday" / "2 PM–6 PM · Vondelpark" + score ring.
struct PlanWindowRow: View {
    let window: PlanWindow

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day)
                    .font(.headline)
                Text("\(range) · \(window.spotName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            ScoreBadge(score: window.score, diameter: 36)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(day), \(range), \(window.spotName), score \(window.score)"))
        .accessibilityIdentifier("planRow")
    }

    private var range: String { Self.rangeLabel(window) }
    private var day: String { Self.dayLabel(window) }

    /// "2 PM–6 PM" in the spot's time zone.
    static func rangeLabel(_ window: PlanWindow) -> String {
        "\(Format.hour(window.start, in: window.timeZone))–\(Format.hour(window.end, in: window.timeZone))"
    }

    /// "Today", "Tomorrow", else the full weekday in the spot's time zone.
    static func dayLabel(_ window: PlanWindow) -> String {
        var calendar = Calendar.current
        calendar.timeZone = window.timeZone
        if calendar.isDateInToday(window.start) { return String(localized: "Today") }
        if calendar.isDateInTomorrow(window.start) { return String(localized: "Tomorrow") }
        var style = Date.FormatStyle.dateTime.weekday(.wide)
        style.timeZone = window.timeZone
        return window.start.formatted(style)
    }
}

extension PlanWindow {
    /// "Sat 2 PM–6 PM · Vondelpark · 84" in the spot's time zone.
    var shareText: String {
        var weekday = Date.FormatStyle.dateTime.weekday(.abbreviated)
        weekday.timeZone = timeZone
        let range = "\(Format.hour(start, in: timeZone))–\(Format.hour(end, in: timeZone))"
        return "\(start.formatted(weekday)) \(range) · \(spotName) · \(score)"
    }
}
