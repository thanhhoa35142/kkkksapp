import CoreLocation
import SwiftUI

/// What the picnic is for. BBQ / kids / dog are presets of the "Must have"
/// filter (one source of truth: `app.filters`, so the Filters sheet and the
/// chips always agree); sunset picks the hour before sunset.
enum ActivityMode: String, CaseIterable, Identifiable {
    case bbq, kids, dog, sunset

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .bbq: return "BBQ"
        case .kids: return "With Kids"
        case .dog: return "With a Dog"
        case .sunset: return "Sunset"
        }
    }

    var symbol: String {
        switch self {
        case .bbq: return "flame"
        case .kids: return "figure.and.child.holdinghands"
        case .dog: return "dog"
        case .sunset: return "sunset"
        }
    }

    /// The amenity the mode requires; nil for sunset.
    var amenity: String? {
        switch self {
        case .bbq: return "bbq"
        case .kids: return "playground"
        case .dog: return "dog_area"
        case .sunset: return nil
        }
    }
}

/// Sunset from the NOAA solar equations (within a few minutes; enough to
/// pick an hour). nil during polar day or night.
enum SolarTime {
    static func sunset(on date: Date, latitude: Double, longitude: Double,
                       calendar: Calendar = .current) -> Date? {
        let day = calendar.startOfDay(for: date)
        guard let dayOfYear = calendar.ordinality(of: .day, in: .year, for: day) else { return nil }
        let rad = Double.pi / 180
        let gamma = 2 * Double.pi / 365 * Double(dayOfYear - 1)
        let eqTime = 229.18 * (0.000075 + 0.001868 * cos(gamma) - 0.032077 * sin(gamma)
            - 0.014615 * cos(2 * gamma) - 0.040849 * sin(2 * gamma))
        let decl = 0.006918 - 0.399912 * cos(gamma) + 0.070257 * sin(gamma)
            - 0.006758 * cos(2 * gamma) + 0.000907 * sin(2 * gamma)
            - 0.002697 * cos(3 * gamma) + 0.00148 * sin(3 * gamma)
        let lat = latitude * rad
        let cosHourAngle = cos(90.833 * rad) / (cos(lat) * cos(decl)) - tan(lat) * tan(decl)
        guard cosHourAngle >= -1, cosHourAngle <= 1 else { return nil }
        let hourAngle = acos(cosHourAngle) / rad
        // Minutes after 00:00 UTC of the same calendar date.
        let minutes = 720 - 4 * (longitude - hourAngle) - eqTime
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        guard let midnight = utc.date(from: parts) else { return nil }
        return midnight.addingTimeInterval(minutes * 60)
    }

    /// The hour that starts an hour before the next sunset (golden hour):
    /// today's, or tomorrow's once today's has passed.
    static func goldenHour(after now: Date, latitude: Double, longitude: Double,
                           calendar: Calendar = .current) -> (hour: Date, sunset: Date)? {
        for offset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  let time = Self.sunset(on: day, latitude: latitude, longitude: longitude, calendar: calendar)
            else { continue }
            let hour = time.addingTimeInterval(-3600).startOfHour
            if hour >= now.startOfHour { return (hour, time) }
        }
        return nil
    }
}

/// A row of activity chips above the Best Now results.
struct ActivityModeSection: View {
    @Environment(AppState.self) private var app
    /// The sunset the sunset chip last picked (shown under the chips).
    @State private var sunset: (hour: Date, sunset: Date)?
    @State private var locating = false

    var body: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ActivityMode.allCases) { mode in
                        chip(mode)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            if let sunset, isSelected(.sunset) {
                Text("Best spots for the hour before sunset (\(sunset.sunset, format: .dateTime.hour().minute())).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
        }
    }

    @ViewBuilder
    private func chip(_ mode: ActivityMode) -> some View {
        let selected = isSelected(mode)
        let label = Label { Text(mode.title) } icon: { Image(systemName: mode.symbol) }
        if selected {
            Button { toggle(mode) } label: { label }
                .buttonStyle(.borderedProminent)
                .accessibilityAddTraits(.isSelected)
                .accessibilityIdentifier("activityMode.\(mode.rawValue)")
        } else {
            Button { toggle(mode) } label: { label }
                .buttonStyle(.bordered)
                .disabled(mode == .sunset && locating)
                .accessibilityIdentifier("activityMode.\(mode.rawValue)")
        }
    }

    private func isSelected(_ mode: ActivityMode) -> Bool {
        if let amenity = mode.amenity {
            return app.filters.amenities == [amenity]
        }
        guard let sunset else { return false }
        return app.when == .at(sunset.hour)
    }

    private func toggle(_ mode: ActivityMode) {
        let selected = isSelected(mode)
        app.track("activity_mode", ["mode": .string(mode.rawValue), "on": .bool(!selected)])
        if let amenity = mode.amenity {
            var filters = app.filters
            filters.amenities = selected ? [] : [amenity]
            app.setFilters(filters)
            return
        }
        if selected {
            app.when = .now
            return
        }
        locating = true
        Task {
            defer { locating = false }
            guard let coordinate = await app.placeCoordinate(),
                  let golden = SolarTime.goldenHour(after: .now, latitude: coordinate.latitude,
                                                    longitude: coordinate.longitude)
            else { return }
            sunset = golden
            app.when = .at(golden.hour)
        }
    }
}
