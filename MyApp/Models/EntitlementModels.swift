import Foundation

// MARK: - Entitlement (Free / Plus)
// `plan` is a plain string on the wire ("free" | "plus") — kept as String so an
// unknown future plan degrades gracefully instead of failing to decode.

struct Entitlement: Codable {
    let plan: String
    let productId: String?
    let expiresAt: Date?
    let isTrial: Bool?
    let autoRenew: Bool?
    /// "purchased" | "family_shared" — set when Plus comes via Apple Family Sharing.
    let ownership: String?
    /// End of the App Store billing grace period, when a renewal failed. The
    /// server keeps Plus until then, after `expiresAt` has passed.
    var graceExpiresAt: Date? = nil

    var isPlus: Bool { plan == "plus" }
    var isFamilyShared: Bool { ownership == "family_shared" }

    /// Whether a cached entitlement is still valid offline.
    func isValid(at now: Date = .now) -> Bool {
        guard isPlus else { return false }
        if let graceExpiresAt, graceExpiresAt > now { return true }
        if let expiresAt { return expiresAt > now }
        return true
    }
}

/// `POST /v1/entitlement/link` — attach a StoreKit 2 signed transaction (JWS)
/// to a device after purchase / restore.
struct LinkTransactionRequest: Encodable {
    let signedTransaction: String
}

struct LinkTransactionResponse: Decodable {
    let plan: String
}
