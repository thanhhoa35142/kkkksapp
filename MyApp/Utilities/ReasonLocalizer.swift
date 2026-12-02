import Foundation

/// Maps API reason codes (`{code, params}`) to localized display strings.
/// The server never sends translated text — this is the single place that
/// turns codes into UI copy. Unknown codes fall back to the raw code so a new
/// server reason never crashes or renders blank.
///
/// Catalog source: backend/internal/modules/scoring/scorer.go.
enum ReasonLocalizer {
    static func text(for reason: Reason) -> String {
        text(code: reason.code, params: reason.params)
    }

    static func text(code: String, params: [String: JSONValue]?) -> String {
        switch code {
        // Weather
        case "weather.clear":
            return String(localized: "Clear skies, \(temp(params))")
        case "weather.rain_risk":
            return String(localized: "Rain likely, \(prob(params))% chance")
        case "weather.hot":
            return String(localized: "Hot, \(temp(params))")
        case "weather.cold":
            return String(localized: "Cold, \(temp(params))")
        case "weather.cloudy":
            return String(localized: "Overcast")

        // Ground moisture after rain (estimate, never phrased as a measurement)
        case "ground.wet":
            if let hour = dryHour(params) {
                return String(localized: "Grass may be wet · drier around \(hour)")
            }
            return String(localized: "Grass may still be wet")
        case "ground.damp":
            if let hour = dryHour(params) {
                return String(localized: "Grass may be damp · drier around \(hour)")
            }
            return String(localized: "Grass may still be damp")

        // Crowd — time-neutral: the viewed hour may be later today or
        // another day, and crowd levels are an estimate (UI_SPEC §16).
        case "crowd.low":
            return String(localized: "Usually quiet at this hour")
        case "crowd.moderate":
            return String(localized: "Some people around")
        case "crowd.high":
            return String(localized: "Usually busy at this hour")

        // Amenities / freshness
        case "amenity.well_equipped":
            return String(localized: "Good facilities nearby")
        case "fresh.recent":
            return String(localized: "Recently verified")

        // Getaways (best weather across cities)
        case "getaway.dry_day":
            return String(localized: "Dry all day")
        case "getaway.long_window":
            return String(localized: "\(hours(params)) hours of good weather")

        // Hard caps — these explain a low score, order matters in UI
        case "cap.rain":
            return String(localized: "Rain likely")
        case "cap.heat":
            return String(localized: "Too hot to sit out")
        case "cap.cold":
            return String(localized: "Too cold for a picnic")
        case "cap.dark":
            return String(localized: "Too dark for a picnic")
        case "cap.twilight":
            return String(localized: "The sun is low")

        default:
            // Unknown codes are dropped by callers via `isKnown` — never shown raw.
            return code
        }
    }

    /// Codes this build can phrase; newer server codes are skipped in UI.
    static func isKnown(_ code: String) -> Bool {
        symbol(for: code) != nil
    }

    /// SF Symbol for a reason row (Spot Detail). nil = unknown code.
    static func symbol(for code: String) -> String? {
        switch code {
        case "weather.clear": "sun.max.fill"
        case "weather.rain_risk": "cloud.rain.fill"
        case "weather.hot": "thermometer.sun.fill"
        case "weather.cold": "thermometer.snowflake"
        case "weather.cloudy": "cloud.fill"
        case "ground.wet", "ground.damp": "humidity.fill"
        case "crowd.low", "crowd.moderate", "crowd.high": "person.2.fill"
        case "amenity.well_equipped": "toilet.fill"
        case "fresh.recent": "checkmark.seal.fill"
        case "getaway.dry_day": "sun.max"
        case "getaway.long_window": "clock.fill"
        case "cap.rain": "cloud.heavyrain.fill"
        case "cap.heat": "thermometer.sun.fill"
        case "cap.cold": "snowflake"
        case "cap.dark": "moon.fill"
        case "cap.twilight": "sun.horizon.fill"
        default: nil
        }
    }

    // MARK: - Param helpers

    private static func param(_ params: [String: JSONValue]?, _ key: String) -> Double? {
        if case .number(let n)? = params?[key] { return n }
        return nil
    }

    /// `temp` arrives in °C rounded to 0.1 — formatted per unit preference.
    private static func temp(_ params: [String: JSONValue]?) -> String {
        guard let t = param(params, "temp") else { return "--" }
        return Format.temperature(celsius: t)
    }

    /// `hours` is a whole number of good hours (`getaway.long_window`).
    private static func hours(_ params: [String: JSONValue]?) -> String {
        guard let h = param(params, "hours") else { return "--" }
        return String(Int(h.rounded()))
    }

    /// `prob` is a 0–100 percentage already.
    private static func prob(_ params: [String: JSONValue]?) -> String {
        guard let p = param(params, "prob") else { return "--" }
        return String(Int(p.rounded()))
    }

    /// `dryHour` is a spot-local hour (0–23), formatted in the device's 12/24 h clock.
    private static func dryHour(_ params: [String: JSONValue]?) -> String? {
        guard let raw = param(params, "dryHour") else { return nil }
        let h = Int(raw.rounded())
        guard (0...23).contains(h),
              let date = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now) else {
            return nil
        }
        return Format.hour(date)
    }
}
