import Foundation


struct ServerPlan: Decodable, Identifiable, Equatable {
    let id: UUID
    /// "owner" | "follower"
    let role: String
    /// "upcoming" | "started" | "ended" | "canceled"
    let status: String
    let shareToken: String
    let spot: PlanSpotRef
    let start: Date
    let end: Date
    let tz: String
    /// "ok" | "worse" | "bad"; nil before the first evaluation.
    let state: String?
    let score: Int?
    let capReason: String?
    /// nil while the plan is `ok`.
    let alternative: PlanAlternative?
    let createdAt: Date?
    /// Owner only.
    let baselineScore: Int?
    let followerCount: Int?
    /// Answers so far, owner and follower alike.
    let goingCount: Int?
    let maybeCount: Int?
    /// Owner only: who answered, in answer order.
    let guests: [PlanGuest]?
    /// Follower only: this device's answer and the name it gave.
    let myResponse: String?
    let myName: String?

    /// nil before answering (or for an answer this version doesn't know).
    var response: PlanResponse? { myResponse.flatMap(PlanResponse.init(rawValue:)) }
    var isOwner: Bool { role == "owner" }
    var isFollower: Bool { role == "follower" }
    /// Not canceled and not ended.
    var isActive: Bool { status == "upcoming" || status == "started" }
    var planStatus: PlanStatus? { PlanStatus(serverState: state) }
    var timeZone: TimeZone { TimeZone(identifier: tz) ?? .current }

    /// For rows and labels; `score` 0 when the server has none yet.
    var window: PlanWindow {
        PlanWindow(spotID: spot.id, spotName: spot.displayName, timeZone: timeZone,
                   start: start, end: end, score: score ?? 0)
    }
}

struct PlanSpotRef: Decodable, Equatable {
    let id: UUID
    /// Empty for unnamed spots.
    let name: String?
    let kind: String?

    /// The name, or the kind ("Park") for unnamed spots.
    var displayName: String {
        if let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        return KindStyle.label(kind ?? "")
    }
}


struct PlanAlternative: Decodable, Equatable {
    let type: String
    let start: Date?
    let end: Date?
    let spotId: UUID?
    let spotName: String?
    let spotKind: String?
    let score: Int?
}

struct ServerPlanList: Decodable {
    let items: [ServerPlan]
}

/// `POST /v1/plans` body. Times go out as RFC 3339 (APIClient's encoder).
struct PlanCreateRequest: Encodable {
    let spotId: UUID
    let start: Date
    let end: Date
    let tz: String
}

/// `GET /v1/shared-plans/{token}` — the anonymous token view: one window,
/// no plan id, owner, followers or alternative.
struct SharedPlan: Decodable {
    let spot: PlanSpotRef
    let start: Date
    let end: Date
    let tz: String
    let state: String?
    let score: Int?
    let capReason: String?
    /// Codes of the window's worst hour (at most 3).
    let reasons: [Reason]?
    let goingCount: Int?
    let maybeCount: Int?

    var planStatus: PlanStatus? { PlanStatus(serverState: state) }
    var timeZone: TimeZone { TimeZone(identifier: tz) ?? .current }
    var window: PlanWindow {
        PlanWindow(spotID: spot.id, spotName: spot.displayName, timeZone: timeZone,
                   start: start, end: end, score: score ?? 0)
    }
}

/// A friend's answer to a shared plan.
enum PlanResponse: String, CaseIterable {
    case going, maybe, no

    var title: LocalizedStringResource {
        switch self {
        case .going: return "Going"
        case .maybe: return "Maybe"
        case .no: return "Can't Go"
        }
    }

    /// "3 going · 1 maybe"; empty before anyone answered.
    static func summary(going: Int, maybe: Int) -> String {
        var parts: [String] = []
        if going > 0 { parts.append(String(localized: "\(going) going")) }
        if maybe > 0 { parts.append(String(localized: "\(maybe) maybe")) }
        return parts.joined(separator: " · ")
    }
}

/// Owner view: one answer. No name when the friend left it empty.
struct PlanGuest: Decodable, Equatable {
    let name: String?
    let response: String

    var answer: PlanResponse? { PlanResponse(rawValue: response) }
}

/// `PUT /v1/plan-follows/{token}/response` body.
struct PlanRespondRequest: Encodable {
    let response: String
    let name: String
}

/// Body-less POST (`/v1/plan-follows/{token}`): the server reads no body.
struct EmptyBody: Encodable {}

extension PlanStatus {
    /// Server `state` → the app's three statuses (same thresholds: worse =
    /// 15 below the baseline; bad = rain/heat/cold or under 60).
    init?(serverState: String?) {
        switch serverState {
        case "ok": self = .good
        case "worse": self = .worse
        case "bad": self = .notRecommended
        default: return nil
        }
    }
}
