import Foundation
import SwiftData
import SwiftUI

/// UI-test mode: launch with `-UITestFixtures` and every API call is answered
/// from the canned data below, so layout tests run on CI without a backend.
/// Debug builds only — Release compiles this to "never active".
///
/// Extra launch arguments:
/// - `-UITestPlan plus` → Plus entitlement (default Free)
/// - `-onboardingDone YES` → skip onboarding (plain UserDefaults argument)
/// - `-UIPreferredContentSizeCategoryName <category>` → Dynamic Type
/// - `-UITestLocalHour <0–23>` → the fixture city's local hour at launch (default 10)
/// - `-UITestAppearance dark|light` → color scheme for screenshots (default: system)
/// - `-UITestDelay <seconds>` → every response waits this long (loading states)
/// - `-UITestOffline YES` → every request fails as "not connected to the internet"
/// - `-UITestVariedWeek YES` → five saved spots whose best day and hours differ,
///   so This Week shows several parks (website shot of Saved)
/// - `-UITestPlanStory YES` → one synced plan for next Saturday that turned
///   worse: 41 now (86 when planned), friends' answers and a better time
///   (website shot of the plan sheet)
///
/// Names are deliberately long/awkward to catch wrapping and truncation.
enum UITestFixtures {
    typealias JSON = [String: Any]

    #if DEBUG
    static let isActive = ProcessInfo.processInfo.arguments.contains("-UITestFixtures")
    #else
    static let isActive = false
    #endif

    /// `-UITestAppearance`: a fixed color scheme for screenshot runs. nil =
    /// follow the system (always, outside fixture mode).
    static var colorScheme: ColorScheme? {
        guard isActive else { return nil }
        switch UserDefaults.standard.string(forKey: "UITestAppearance") {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    /// `-UITestDelay`: seconds before each response (0 = immediate).
    static var responseDelay: TimeInterval {
        UserDefaults.standard.double(forKey: "UITestDelay")
    }

    /// `-UITestOffline YES`: requests fail the way they do without a network.
    static var isOffline: Bool {
        UserDefaults.standard.bool(forKey: "UITestOffline")
    }

    static var isPlus: Bool {
        UserDefaults.standard.string(forKey: "UITestPlan") == "plus"
    }

    /// `-UITestVariedWeek YES`: per-spot day bias and peak hour (see `score`).
    static var isVariedWeek: Bool {
        UserDefaults.standard.bool(forKey: "UITestVariedWeek")
    }

    /// `-UITestPlanStory YES`: `GET /v1/plans` answers `planStory`.
    static var isPlanStory: Bool {
        UserDefaults.standard.bool(forKey: "UITestPlanStory")
    }

    /// URLSession whose requests never leave the process.
    static var session: URLSession? {
        guard isActive else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureURLProtocol.self]
        return URLSession(configuration: config)
    }

    static let place = Place.city(slug: "amsterdam", name: "Amsterdam", latitude: 52.37, longitude: 4.89)

    /// The fixture city's clock. Scores follow the spot-local daylight curve
    /// (dark before 08:00 and from 20:00), so with the real Amsterdam zone a
    /// CI run at night saw only "It's dark out" and every Best Now layout
    /// check failed. Instead the city gets the fixed-offset zone in which it
    /// is `localHour` o'clock at launch (default 10 = mid-morning), so the
    /// screens look the same whenever CI runs. `-UITestLocalHour 2` tests the
    /// night state on purpose.
    static let localHour: Int = {
        let raw = UserDefaults.standard.object(forKey: "UITestLocalHour") as? String
        return raw.flatMap(Int.init).map { min(max($0, 0), 23) } ?? 10
    }()

    static let timeZone: TimeZone = {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var offset = localHour - utc.component(.hour, from: .now)  // hours ahead of UTC
        if offset < -12 { offset += 24 }   // IANA fixed zones span UTC−12…UTC+14
        if offset > 14 { offset -= 24 }
        // POSIX sign: "Etc/GMT-10" is UTC+10.
        let id = offset == 0 ? "Etc/GMT" : "Etc/GMT\(offset > 0 ? "-" : "+")\(abs(offset))"
        return TimeZone(identifier: id) ?? TimeZone(secondsFromGMT: offset * 3600)!
    }()

    static var timeZoneID: String { timeZone.identifier }

    // MARK: Spots

    struct Spot {
        let id: UUID
        let kind: String
        let name: String
        let lon: Double
        let lat: Double
        let distanceM: Double
        let base: Int
        let cap: String?
    }

    static let spots: [Spot] = [
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, kind: "park",
             name: "Vondelpark", lon: 4.8686, lat: 52.3580, distanceM: 1200, base: 86, cap: nil),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, kind: "park",
             name: "Koningin Wilhelminapark en Speeltuin De Bolderik aan de Amstel",
             lon: 4.9002, lat: 52.3401, distanceM: 3400, base: 74, cap: nil),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!, kind: "site",
             name: "Picknickplaats Amsterdamse Bos – Grote Vijver Noordoever",
             lon: 4.8450, lat: 52.3300, distanceM: 6800, base: 58, cap: "rain"),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000004")!, kind: "beach",
             name: "Blijburg", lon: 5.0010, lat: 52.3590, distanceM: 9100, base: 41, cap: nil),
        // Map-only fill (below the list limits): enough pins around the
        // centre that the map reads as a city of spots in screenshots.
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000005")!, kind: "park",
             name: "Westerpark", lon: 4.8760, lat: 52.3866, distanceM: 2100, base: 70, cap: nil),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000006")!, kind: "park",
             name: "Oosterpark", lon: 4.9200, lat: 52.3600, distanceM: 2400, base: 66, cap: nil),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000007")!, kind: "park",
             name: "Sarphatipark", lon: 4.8960, lat: 52.3540, distanceM: 1900, base: 62, cap: nil),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000008")!, kind: "park",
             name: "Rembrandtpark", lon: 4.8460, lat: 52.3660, distanceM: 3100, base: 55, cap: nil),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-000000000009")!, kind: "park",
             name: "Beatrixpark", lon: 4.8810, lat: 52.3420, distanceM: 3200, base: 50, cap: nil),
        Spot(id: UUID(uuidString: "00000000-0000-4000-8000-00000000000a")!, kind: "park",
             name: "Flevopark", lon: 4.9480, lat: 52.3610, distanceM: 4100, base: 45, cap: nil),
    ]

    static func spot(_ id: UUID) -> Spot? { spots.first { $0.id == id } }

    /// Hourly score: daylight curve per day, capped "dark" at night.
    static func score(_ spot: Spot, at date: Date) -> (score: Int, cap: String?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let hour = calendar.component(.hour, from: date)
        let day = calendar.component(.weekday, from: date)
        guard (8..<20).contains(hour) else { return (10, "dark") }
        var curve = sin(Double(hour - 8) / 12 * .pi)       // 0 → 1 → 0
        var wobble = Double((day * 7) % 11) - 5             // per-day variation
        if isVariedWeek, let varied = variedWeek[spot.id] {
            // Peak earlier or later per spot, and a different winner per day.
            curve = max(0, sin((Double(hour - 8) - Double(varied.peakShift)) / 12 * .pi))
            wobble += Double(varied.dayBias[day - 1])
        }
        let value = Double(spot.base) - 18 + curve * 22 + wobble
        return (max(5, min(98, Int(value.rounded()))), spot.cap)
    }

    /// One weather curve for every endpoint, so the sidebar's "Weather in",
    /// the decision card's reasons and the spot detail agree in screenshots:
    /// coolest at 03:00, warmest at 15:00 (fixture-local).
    static func tempC(at date: Date) -> Double {
        let hour = Double(localCalendar.component(.hour, from: date))
        let value = 17 + 7 * cos((hour - 15) / 24 * 2 * .pi)
        return (value * 10).rounded() / 10
    }

    /// Dry by day, a rain spell late in the evening (21:00–23:59).
    static func precipProb(at date: Date) -> Int {
        (21..<24).contains(localCalendar.component(.hour, from: date)) ? 60 : 5
    }

    private static var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// `-UITestVariedWeek`: the saved spots and how each one's week differs.
    /// `dayBias` is indexed by weekday − 1 (Sunday first). With the bases
    /// (86, 74, 70, 66, 62) the day's best is Vondelpark on Sunday and
    /// Saturday, Koningin Wilhelminapark on Monday and Wednesday, Westerpark
    /// on Tuesday, Oosterpark on Thursday and Sarphatipark on Friday.
    struct VariedSpot {
        let peakShift: Int
        let dayBias: [Int]
    }

    static let variedWeek: [UUID: VariedSpot] = [
        spots[0].id: VariedSpot(peakShift: 0, dayBias: [0, -14, -10, -16, -6, -12, 4]),
        spots[1].id: VariedSpot(peakShift: -2, dayBias: [-4, 8, -6, 10, -8, 4, -10]),
        spots[4].id: VariedSpot(peakShift: 2, dayBias: [10, -6, 12, -4, 2, -8, 0]),
        spots[5].id: VariedSpot(peakShift: -3, dayBias: [-6, 4, -8, 2, 18, -4, 6]),
        spots[6].id: VariedSpot(peakShift: 3, dayBias: [4, -2, 0, -6, -4, 20, -8]),
    ]

    // MARK: Favorites

    /// In-memory store with three saved spots (Saved, This Week), or the five
    /// of `variedWeek` with `-UITestVariedWeek`.
    static func makeModelContainer() -> ModelContainer? {
        guard isActive else { return nil }
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        guard let container = try? ModelContainer(for: FavoriteSpot.self, PicnicPlan.self, configurations: config) else { return nil }
        let context = ModelContext(container)
        let saved = isVariedWeek ? [spots[0], spots[4], spots[1], spots[5], spots[6]] : Array(spots.prefix(3))
        for (index, spot) in saved.enumerated() {
            let summary = SpotSummary(id: spot.id, kind: spot.kind, name: spot.name, names: [:], city: "Amsterdam",
                                      tz: timeZoneID, latitude: spot.lat, longitude: spot.lon,
                                      distanceM: spot.distanceM, score: nil)
            context.insert(FavoriteSpot(summary: summary, sortIndex: index))
        }
        try? context.save()
        return container
    }

    // MARK: Responses

    static func response(for request: URLRequest) -> (Int, Data) {
        guard let url = request.url else { return problem(400, "invalid_url") }
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let method = request.httpMethod ?? "GET"
        let parts = path.split(separator: "/").map(String.init)  // ["v1", ...]

        switch (method, parts.count > 1 ? parts[1] : "") {
        case ("POST", "devices"):
            return ok(["id": UUID().uuidString])
        case ("GET", "devices") where parts.last == "entitlement":
            let plus: [String: Any] = ["plan": "plus", "productId": "com.pickhour.plus.yearly",
                                       "expiresAt": iso(.now.addingTimeInterval(300 * 86_400)), "autoRenew": true]
            let free: [String: Any] = ["plan": "free"]
            return ok(isPlus ? plus : free)
        case (_, "devices") where parts.last == "digest":
            guard isPlus else { return problem(404, "not_found") }
            return ok(["spotIds": spots.prefix(3).map(\.id.uuidString), "enabled": true,
                       "sendDow": 4, "sendHour": 18, "skippedIds": [String]()] as JSON)
        case (_, "devices") where parts.last == "nudge":
            // Good-day push: DELETE is 204; GET / PUT answer an active subscription.
            if method == "DELETE" { return (204, Data()) }
            return ok(["enabled": true, "sendHour": 8, "homeSet": true, "homeUpdatedAt": iso(.now)] as JSON)
        case ("GET", "plans") where parts.count == 2:
            return ok(["items": isPlanStory ? [planStory()] : [JSON]()] as JSON)
        case ("GET", "alerts"):
            return ok(["items": [alertRule()]])
        case ("POST", "events"):
            return ok(["status": "accepted", "count": 1] as JSON)
        case ("POST", _):
            return ok(["status": "accepted"])
        case ("GET", "packs"):
            return ok(["items": [JSON]([[
                "slug": "amsterdam", "name": "Amsterdam", "country": "NL", "tz": timeZoneID,
                "center": [4.89, 52.37], "bbox": [4.73, 52.28, 5.07, 52.43], "activeSpots": 412,
            ]])])
        case ("GET", "getaways"):
            return ok(getaways(start: q("start"), days: Int(q("days") ?? "") ?? 2))
        case ("GET", "recommendations"):
            let when = q("when").flatMap(parseISO) ?? .now
            let limit = Int(q("limit") ?? "") ?? 3
            return ok(["when": iso(when), "items": spots.prefix(limit).map { recommendation($0, at: when) }] as JSON)
        case ("GET", "weather"):
            let start = Date.now.startOfHour
            return ok((0..<24).map { nearbyWeatherPoint(at: start.addingTimeInterval(Double($0) * 3600), index: $0) })
        case ("GET", "spots") where parts.count == 2:
            let when = q("when").flatMap(parseISO) ?? .now
            let from = q("from").flatMap(parseISO)
            let hours = Int(q("hours") ?? "")
            var chosen = spots
            if let ids = q("ids") {
                let wanted = Set(ids.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
                chosen = spots.filter { wanted.contains($0.id) }
            }
            return raw(["type": "FeatureCollection",
                        "features": chosen.map { feature($0, at: when, from: from, hours: hours) }] as JSON)
        case ("GET", "spots") where parts.count == 3:
            guard let id = UUID(uuidString: parts[2]), let spot = spot(id) else { return problem(404, "not_found") }
            return ok(detail(spot))
        case ("GET", "spots") where parts.last == "forecast":
            guard let id = UUID(uuidString: parts[2]), let spot = spot(id) else { return problem(404, "not_found") }
            let start = Date.now.startOfHour
            return ok((0..<(7 * 24)).map { forecastPoint(spot, at: start.addingTimeInterval(Double($0) * 3600)) })
        default:
            return problem(404, "not_found")
        }
    }

    private static func scoreJSON(_ spot: Spot, at date: Date) -> [String: Any] {
        let s = score(spot, at: date)
        return ["score": s.score, "confidence": 2, "capReason": nullable(s.cap),
                "reasons": reasons(s.cap, at: date), "computedAt": iso(.now)]
    }

    /// The weather reason follows the hour's weather (`tempC`); a rain-capped
    /// spot says rain instead of "Clear skies".
    private static func reasons(_ cap: String?, at date: Date) -> [[String: Any]] {
        var list: [[String: Any]] = [["code": "crowd.low", "params": [String: Any]()],
                                     ["code": "amenity.well_equipped", "params": [String: Any]()]]
        if cap != "rain" {
            list.insert(["code": "weather.clear", "params": ["temp": Int(tempC(at: date).rounded())]], at: 0)
        }
        if let cap { list.insert(["code": "cap.\(cap)", "params": [String: Any]()], at: 0) }
        return list
    }

    private static func recommendation(_ spot: Spot, at date: Date) -> [String: Any] {
        ["id": spot.id.uuidString, "kind": spot.kind, "name": spot.name, "names": [String: String](),
         "coordinates": [spot.lon, spot.lat], "country": "NL", "city": "Amsterdam", "tz": timeZoneID,
         "lastVerifiedAt": iso(.now.addingTimeInterval(-40 * 86_400)), "distanceM": spot.distanceM,
         "score": scoreJSON(spot, at: date)]
    }

    private static func feature(_ spot: Spot, at date: Date, from: Date?, hours: Int?) -> [String: Any] {
        var properties: [String: Any] = [
            "id": spot.id.uuidString, "kind": spot.kind, "name": spot.name, "names": [String: String](),
            "country": "NL", "city": "Amsterdam", "tz": timeZoneID,
            "lastVerifiedAt": iso(.now.addingTimeInterval(-40 * 86_400)), "when": iso(date),
            "score": scoreJSON(spot, at: date),
        ]
        if let from, let hours {
            properties["scores"] = (0..<hours).map { i -> [String: Any] in
                let t = from.addingTimeInterval(Double(i) * 3600)
                let s = score(spot, at: t)
                return ["tsHour": iso(t), "score": s.score, "capReason": nullable(s.cap)]
            }
        }
        return ["type": "Feature", "geometry": ["type": "Point", "coordinates": [spot.lon, spot.lat]] as JSON,
                "properties": properties]
    }

    private static func detail(_ spot: Spot) -> [String: Any] {
        ["id": spot.id.uuidString, "kind": spot.kind, "name": spot.name, "names": [String: String](),
         "coordinates": [spot.lon, spot.lat], "country": "NL", "city": "Amsterdam", "tz": timeZoneID,
         "lastVerifiedAt": iso(.now.addingTimeInterval(-40 * 86_400)),
         "amenities": [JSON]([["type": "toilet", "distanceM": 120, "source": "osm"],
                       ["type": "water", "distanceM": 340, "source": "osm"],
                       ["type": "playground", "distanceM": 410, "source": "osm"],
                       ["type": "bicycle_parking", "distanceM": 60, "source": "osm"]]),
         "sources": [["source": "osm", "sourceId": "way/123", "version": 4, "importedAt": iso(.now)] as JSON],
         "weatherSource": "openmeteo"]
    }

    private static func forecastPoint(_ spot: Spot, at date: Date) -> [String: Any] {
        let s = score(spot, at: date)
        return ["tsHour": iso(date), "score": s.score,
                "components": ["weather": min(100, s.score + 4), "crowd": 70, "amenity": 55, "fresh": 80],
                "capReason": nullable(s.cap), "reasons": reasons(s.cap, at: date), "confidence": 2,
                "weather": ["tempC": tempC(at: date), "feelsLikeC": tempC(at: date) - 1,
                            "precipProb": s.cap == "rain" ? 80 : precipProb(at: date),
                            "windKmh": 12.0, "uv": 4.0, "cloud": 30]] as JSON
    }

    /// `/v1/getaways`: two cities over the requested range, built from its
    /// `start` / `days` so any preset gets a valid answer. Amsterdam has no
    /// window on its second day (`weatherScore: null`). The top spot's total
    /// score is a little under the weather score, as it is in practice.
    private static func getaways(start: String?, days: Int) -> JSON {
        let first = start.flatMap { CivilDay(string: $0) } ?? CivilDay(.now, in: .current)
        let count = min(max(days, 1), 3)
        let items: [JSON] = [
            getawayCity(slug: "lisbon", name: "Lisbon", country: "PT", tz: "Europe/Lisbon",
                        center: [-9.14, 38.72], spot: "Jardim da Estrela", scores: [71, 86],
                        first: first, count: count),
            getawayCity(slug: "amsterdam", name: "Amsterdam", country: "NL", tz: "Europe/Amsterdam",
                        center: [4.89, 52.37], spot: "Vondelpark", scores: [74, nil],
                        first: first, count: count),
        ]
        return ["start": first.string, "days": count, "items": items, "computedAt": iso(.now)]
    }

    private static func getawayCity(slug: String, name: String, country: String, tz: String,
                                    center: [Double], spot: String, scores: [Int?],
                                    first: CivilDay, count: Int) -> JSON {
        let used: [Int?] = (0..<count).map { scores[$0 % scores.count] }
        let best = used.compactMap { $0 }.max() ?? 0
        let bestDay = first.adding(days: used.firstIndex { $0 == best } ?? 0)
        let begin = bestDay.date(in: TimeZone(identifier: "UTC") ?? .gmt).addingTimeInterval(12 * 3600)
        var dayScores: [JSON] = []
        for (offset, score) in used.enumerated() {
            let value: Any = score.map { $0 as Any } ?? NSNull()
            dayScores.append(["date": first.adding(days: offset).string, "weatherScore": value, "goodHours": 4])
        }
        let window: JSON = ["start": iso(begin), "end": iso(begin.addingTimeInterval(4 * 3600)), "weatherScore": best]
        let topSpot: JSON = ["id": "00000000-0000-4000-8000-0000000000b1", "name": spot, "score": max(best - 6, 0)]
        let reasons: [JSON] = [
            ["code": "getaway.dry_day", "params": JSON()],
            ["code": "getaway.long_window", "params": ["hours": 4]],
        ]
        var city: JSON = ["slug": slug, "name": name, "country": country, "tz": tz, "center": center]
        city["windowDays"] = used.compactMap { $0 }.count
        city["bestDay"] = bestDay.string
        city["window"] = window
        city["goodHours"] = 6
        city["dayScores"] = dayScores
        city["topSpot"] = topSpot
        city["reasons"] = reasons
        return city
    }

    /// `/v1/weather/nearby`: the same day as the spots (`tempC`,
    /// `precipProb`: dry by day, a late-evening rain spell) and one hour with
    /// only a temperature (every field but `ts` is optional).
    private static func nearbyWeatherPoint(at date: Date, index: Int) -> [String: Any] {
        let temp = tempC(at: date)
        var point: [String: Any] = ["ts": iso(date), "tempC": temp]
        if index == 5 { return point }
        let rain = precipProb(at: date)
        point["feelsLikeC"] = ((temp - 1) * 10).rounded() / 10
        point["precipProb"] = rain
        point["windKmh"] = 12.0
        point["uv"] = 3.0
        point["cloud"] = rain > 20 ? 90 : 20
        return point
    }

    private static func alertRule() -> [String: Any] {
        ["id": "00000000-0000-4000-8000-0000000000a1", "deviceId": UUID().uuidString,
         "spotId": spots[1].id.uuidString, "h3Cell": NSNull(), "areaCenter": NSNull(), "radiusM": NSNull(),
         "minScore": 75, "daysMask": 65, "startLocal": "10:00", "endLocal": "18:00",
         "tz": timeZoneID, "enabled": true]
    }

    // MARK: Encoding helpers

    /// `-UITestPlanStory`: Vondelpark next Saturday 16:00–19:00 (fixture-local),
    /// planned at 86, now 41 and "worse"; three going and one maybe; the
    /// server suggests the same spot on Sunday 13:00–16:00 at 84.
    private static func planStory() -> JSON {
        let calendar = localCalendar
        let today = calendar.startOfDay(for: .now)
        let saturday = calendar.nextDate(after: today, matching: DateComponents(weekday: 7),
                                         matchingPolicy: .nextTime) ?? today.addingTimeInterval(86_400)
        func at(_ day: Date, _ hour: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        let sunday = calendar.date(byAdding: .day, value: 1, to: saturday) ?? saturday
        let spot = spots[0]
        let guests: [JSON] = [
            ["name": "Anna", "response": "going"],
            ["name": "Tom", "response": "going"],
            ["name": NSNull(), "response": "going"],
            ["name": "Sam", "response": "maybe"],
        ]
        return [
            "id": "00000000-0000-4000-8000-0000000000f1", "role": "owner", "status": "upcoming",
            "shareToken": "uiTestPlanStoryToken01", "tz": timeZoneID,
            "spot": ["id": spot.id.uuidString, "name": spot.name, "kind": spot.kind] as JSON,
            "start": iso(at(saturday, 16)), "end": iso(at(saturday, 19)),
            "state": "worse", "score": 41, "capReason": NSNull(),
            "alternative": ["type": "time", "start": iso(at(sunday, 13)), "end": iso(at(sunday, 16)),
                            "score": 84] as JSON,
            "createdAt": iso(.now.addingTimeInterval(-2 * 86_400)),
            "baselineScore": 86, "followerCount": 4, "goingCount": 3, "maybeCount": 1,
            "guests": guests,
        ]
    }

    private static func ok(_ data: Any) -> (Int, Data) { raw(["data": data]) }

    private static func nullable(_ value: String?) -> Any { value.map { $0 as Any } ?? NSNull() }

    private static func raw(_ object: Any) -> (Int, Data) {
        (200, (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8))
    }

    private static func problem(_ status: Int, _ code: String) -> (Int, Data) {
        let body: [String: Any] = ["type": "about:blank", "code": code, "title": code, "status": status]
        return (status, (try? JSONSerialization.data(withJSONObject: body)) ?? Data())
    }

    private static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    private static func parseISO(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }
}

/// Answers every request from `UITestFixtures.response(for:)`.
final class FixtureURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private let lock = NSLock()
    private var stopped = false

    override func startLoading() {
        let delay = UITestFixtures.responseDelay
        guard delay > 0 else { return answer() }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in self?.answer() }
    }

    private func answer() {
        lock.lock()
        let isStopped = stopped
        lock.unlock()
        guard !isStopped else { return }
        if UITestFixtures.isOffline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let (status, body) = UITestFixtures.response(for: request)
        let url = request.url ?? URL(string: "about:blank")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        lock.lock()
        stopped = true
        lock.unlock()
    }
}
