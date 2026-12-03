import StoreKit
import SwiftUI

/// Where the paywall was opened from — picks the one-line headline and goes
/// into `paywall_shown` so we can see which touch point converts.
enum PaywallReason: String, Identifiable {
    case general, forecast, picks, saved, alerts, planner, plans, getaways, widgets
    var id: Self { self }

    var headline: String {
        switch self {
        case .general: String(localized: "Pick the best hour for every picnic.")
        case .forecast: String(localized: "Plan the whole week, hour by hour.")
        case .picks: String(localized: "See every good spot nearby, not just the top three.")
        case .saved: String(localized: "Save as many places as you like.")
        case .alerts: String(localized: "Get alerts for all your favorite spots.")
        case .planner: String(localized: "See the best picnic times across your places this week.")
        case .plans: String(localized: "Get forecast alerts for up to \(PlanSyncStore.plusLimit) plans at once.")
        case .getaways: String(localized: "Find the best weekend weather across every city.")
        case .widgets: String(localized: "Pin favorite spots and see the best weekend time on your Home Screen.")
        }
    }
}

/// S11 · Paywall — StoreKit's own subscription view with a plain Free/Plus
/// comparison above it. No sparkles, crowns or illustrations (UI_SPEC §0).
/// Lists only what ships today (spec §15 "Đã có trong code"); add rows as
/// Plus features land — never advertise unshipped ones (App Review 2.3).
/// Opened only from Plus touch points, never on its own.
struct PaywallSheet: View {
    /// Must match App Store Connect (backend docs/API.md example ids).
    static let productIDs = ["com.pickhour.plus.yearly", "com.pickhour.plus.monthly"]

    var reason: PaywallReason = .general
    /// True when presented in its own modal sheet (adds a Close button, needed on macOS).
    var showsCloseButton = false

    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    /// What the rows show, in App Store Connect order.
    @State private var options: [PlanOption] = []
    /// The StoreKit products behind `options`, for `buy` (empty in fixture mode).
    @State private var products: [String: Product] = [:]
    @State private var selectedID: String?
    @State private var isLoadingProducts = true
    @State private var loadFailed = false
    @State private var purchasingID: String?
    @State private var isRestoring = false
    @State private var notice: String?

    private var selectedOption: PlanOption? {
        options.first { $0.id == selectedID } ?? options.first
    }

    var body: some View {
        // Custom purchase UI instead of SubscriptionStoreView: StoreKit's
        // ready-made view cannot pass `appAccountToken`, and the backend
        // requires it to bind the transaction to this device.
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pickhour Plus")
                        .font(.largeTitle.bold())
                    Text(reason.headline)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Opened from a locked day or This Week: real data from the
                // screen that triggered the paywall — never made-up numbers.
                if reason == .forecast, let teaser = app.paywallTeaser {
                    Text(teaser.text)
                        .font(.headline)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                } else if reason == .planner, let teaser = app.plannerTeaser {
                    Text(teaser)
                        .font(.headline)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                PlanComparison()
                productList
                if let notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // One line when it fits; stacked at large text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { footerLinks }
                    VStack(alignment: .leading, spacing: 8) { footerLinks }
                }
                .font(.footnote)
                Text(billingFootnote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task {
            app.paywallDidAppear(reason)
            app.track("paywall_shown", ["reason": .string(reason.rawValue)])
            await loadProducts()
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 640)
        #endif
    }

    @ViewBuilder
    private var productList: some View {
        if isLoadingProducts {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        } else if loadFailed || options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn't load subscription options. Check your connection and try again.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Try Again") {
                    Task { await loadProducts() }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 12) {
                ForEach(options) { product in
                    let isSelected = selectedOption?.id == product.id
                    Button {
                        selectedID = product.id
                        notice = nil
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.brand : Color.secondary)
                                .font(.title3)
                                .accessibilityHidden(true)
                            let saving = savings(product)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(product.displayName)
                                        .font(.headline)
                                    if let saving {
                                        Text("Save \(saving.percent)%")
                                            .font(.caption.bold())
                                            .foregroundStyle(Color.brand)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(Color.brandSoft, in: Capsule())
                                    }
                                }
                                let subtitle = [
                                    trialLabel(product),
                                    periodLabel(product),
                                    saving.map { String(localized: "\($0.perMonth)/month") },
                                ].compactMap { $0 }.joined(separator: " · ")
                                if !subtitle.isEmpty {
                                    Text(verbatim: subtitle)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(product.displayPrice)
                                .font(.headline.monospacedDigit())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(
                            isSelected ? Color.brandSoft.opacity(0.45) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.brand : Color.secondary.opacity(0.3),
                                    lineWidth: isSelected ? 2 : 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(purchasingID != nil || isRestoring)
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                }

                if let selected = selectedOption {
                    Button {
                        Task { await buy(selected.id) }
                    } label: {
                        HStack(spacing: 8) {
                            if purchasingID == selected.id {
                                ProgressView()
                                    .tint(Color.onBrand)
                            } else {
                                Text(ctaTitle(selected))
                                    .font(.headline)
                                    .foregroundStyle(Color.onBrand)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(purchasingID != nil || isRestoring)
                    .padding(.top, 4)
                    .accessibilityIdentifier("paywall.cta")
                }
            }
        }
    }

    private func ctaTitle(_ product: PlanOption) -> String {
        if let unit = product.trialUnit, product.trialValue > 0 {
            let n = product.trialValue
            switch unit {
            case .day: return String(localized: "Start \(n)-Day Free Trial")
            case .week: return String(localized: "Start \(n)-Week Free Trial")
            case .month: return String(localized: "Start \(n)-Month Free Trial")
            default: break
            }
        }
        return String(localized: "Continue · \(product.displayPrice)")
    }

    private var billingFootnote: String {
        guard let selected = selectedOption, let period = periodLabel(selected) else {
            return String(localized: "Cancel anytime in Settings. Works on iPhone, iPad and Mac.")
        }
        if let trial = trialLabel(selected) {
            return String(localized: "\(trial), then \(selected.displayPrice) \(period). Cancel anytime in Settings. Works on iPhone, iPad and Mac.")
        }
        return String(localized: "\(selected.displayPrice) \(period). Cancel anytime in Settings. Works on iPhone, iPad and Mac.")
    }

    /// Products in the order declared in App Store Connect. UI-test fixture
    /// mode has no StoreKit products, so it shows the launch prices instead
    /// (screenshots for App Review and the product page).
    private func loadProducts() async {
        isLoadingProducts = true
        loadFailed = false
        defer { isLoadingProducts = false }
        if UITestFixtures.isActive {
            options = PlanOption.fixtures
            selectedID = options.first?.id
            return
        }
        do {
            let loaded = try await Product.products(for: Self.productIDs)
            let ordered = Self.productIDs.compactMap { id in loaded.first { $0.id == id } }
            products = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, $0) })
            var built: [PlanOption] = []
            for product in ordered {
                let eligible: Bool
                if let subscription = product.subscription {
                    eligible = await subscription.isEligibleForIntroOffer
                } else {
                    eligible = false
                }
                let intro = eligible ? product.subscription?.introductoryOffer : nil
                built.append(PlanOption(product, introOffer: intro))
            }
            options = built
            selectedID = built.first?.id
            loadFailed = built.isEmpty
        } catch {
            Log.store.error("load products failed: \(ErrorSummary.describe(error), privacy: .public)")
            options = []
            loadFailed = true
        }
    }

    /// Longer plans vs. paying monthly for the same span, from the live
    /// StoreKit prices: the badge stays true whatever the prices are set to
    /// in App Store Connect. Nil under 5% (not worth a badge) or without a
    /// monthly product to compare against.
    private func savings(_ product: PlanOption) -> (percent: Int, perMonth: String)? {
        guard let months = product.months, months > 1,
              let monthly = options.first(where: { $0.months == 1 }),
              monthly.price > 0
        else { return nil }
        let ratio = 1 - product.price / (monthly.price * Decimal(months))
        let percent = Int((NSDecimalNumber(decimal: ratio).doubleValue * 100).rounded())
        guard percent >= 5 else { return nil }
        let perMonth = (product.price / Decimal(months)).formatted(product.priceFormatStyle)
        return (percent, perMonth)
    }

    private func periodLabel(_ product: PlanOption) -> String? {
        guard let unit = product.periodUnit else { return nil }
        // Whole phrases per unit: "every 3 \(unit)s" only pluralises in English.
        let n = product.periodValue
        switch unit {
        case .day: return n == 1 ? String(localized: "per day") : String(localized: "every \(n) days")
        case .week: return n == 1 ? String(localized: "per week") : String(localized: "every \(n) weeks")
        case .month: return n == 1 ? String(localized: "per month") : String(localized: "every \(n) months")
        case .year: return n == 1 ? String(localized: "per year") : String(localized: "every \(n) years")
        @unknown default: return nil
        }
    }

    private func trialLabel(_ product: PlanOption) -> String? {
        guard let unit = product.trialUnit, product.trialValue > 0 else { return nil }
        let n = product.trialValue
        switch unit {
        case .day: return String(localized: "\(n)-day free trial")
        case .week: return String(localized: "\(n)-week free trial")
        case .month: return String(localized: "\(n)-month free trial")
        default: return nil
        }
    }

    private func buy(_ id: String) async {
        // Fixture mode: no StoreKit product, nothing to buy.
        guard let product = products[id] else { return }
        purchasingID = product.id
        notice = nil
        defer { purchasingID = nil }
        do {
            // appAccountToken binds this transaction to our device UUID —
            // the backend rejects links without a matching token.
            let result = try await product.purchase(options: [
                .appAccountToken(DeviceIdentity.deviceID),
            ])
            switch result {
            case .success(let verification):
                // The signed JWS lives on the VerificationResult, not on the
                // decoded Transaction.
                guard case .verified(let transaction) = verification else {
                    notice = String(localized: "Purchase could not be verified. Try again or contact support.")
                    break
                }
                // Paid either way: no "why not Plus?" survey after this paywall.
                app.paywallDidPurchase()
                let isTrial = transaction.offerType == .introductory
                let linked = await app.link(signedTransaction: verification.jwsRepresentation)
                if linked {
                    await transaction.finish()
                    app.track("plus_purchased", ["reason": .string(reason.rawValue), "trial": .bool(isTrial)])
                    if isTrial {
                        app.track("trial_started", ["reason": .string(reason.rawValue), "product": .string(product.id)])
                    }
                    dismiss()
                } else {
                    notice = String(localized: "Purchase succeeded, but Plus could not be activated right now. Tap Restore purchases once you're online.")
                }
            case .userCancelled:
                break
            case .pending:
                notice = String(localized: "Purchase pending approval.")
            @unknown default:
                break
            }
        } catch {
            notice = error.localizedDescription
        }
    }

    private func restore() async {
        isRestoring = true
        notice = nil
        defer { isRestoring = false }
        let active = await app.restorePurchases()
        if active {
            app.paywallDidPurchase()
            dismiss()
        } else {
            notice = String(localized: "No active Plus subscription found.")
        }
    }

    /// Restore + the policy links App Review requires next to a subscription
    /// offer (Guideline 3.1.2).
    @ViewBuilder
    private var footerLinks: some View {
        Button(isRestoring ? "Restoring…" : "Restore purchases") {
            Task { await restore() }
        }
        .disabled(isRestoring || purchasingID != nil)
        if let url = AppConfig.privacyPolicyURL {
            Link("Privacy Policy", destination: url)
        }
        if let url = AppConfig.termsOfUseURL {
            Link("Terms of Use", destination: url)
        }
    }
}

/// Three-column table: feature · Free · Plus. Each row reads as one
/// VoiceOver element ("Hourly scores, Free: today and tomorrow, Plus: 7 days").
private struct PlanComparison: View {
    private struct Row: Identifiable {
        /// `free` nil = not on Free (shows a dash, VoiceOver says "not included").
        let feature: String, free: String?, plus: String
        var id: String { feature }
    }

    private var rows: [Row] {
        [
            Row(feature: String(localized: "Best times this week"),
                free: nil,
                plus: String(localized: "Included")),
            Row(feature: String(localized: "Weekend plan on Thursday"),
                free: nil,
                plus: String(localized: "Included")),
            Row(feature: String(localized: "Hourly scores"),
                free: String(localized: "Today and tomorrow"),
                plus: String(localized: "7 days")),
            Row(feature: String(localized: "Best nearby"),
                free: "\(BestNowModel.freeLimit)",
                plus: "\(BestNowModel.plusLimit)"),
            Row(feature: String(localized: "Getaways"),
                free: "\(GetawayRules.freeLimit)",
                plus: String(localized: "All cities")),
            Row(feature: String(localized: "Plans with forecast alerts"),
                free: "\(PlanSyncStore.freeLimit)",
                plus: "\(PlanSyncStore.plusLimit)"),
            Row(feature: String(localized: "Score alerts"),
                free: "\(AlertsStore.freeLimit)",
                plus: "\(AlertsStore.plusLimit)"),
            Row(feature: String(localized: "Saved places"),
                free: "\(Favorites.freeLimit)",
                plus: String(localized: "Unlimited")),
            Row(feature: String(localized: "Custom & weekend widgets"),
                free: nil,
                plus: String(localized: "Included")),
            Row(feature: String(localized: "iCloud sync"),
                free: nil,
                plus: String(localized: "Included")),
        ]
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Text("Free")
                    .foregroundStyle(.secondary)
                Text("Plus")
                    .foregroundStyle(Color.brand)
            }
            .font(.subheadline.weight(.semibold))
            .accessibilityHidden(true)

            ForEach(rows) { row in
                Divider()
                // A GridRow is not a view of its own: accessibility modifiers
                // on it reach no element (VoiceOver read three loose cells and
                // UI tests found no `plan.row`). The feature cell carries the
                // whole row; the value cells are folded into its label.
                GridRow {
                    Text(row.feature)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(Text("\(row.feature), Free: \(row.free ?? String(localized: "not included")), Plus: \(row.plus)"))
                        .accessibilityIdentifier("plan.row")
                    Text(row.free ?? "—")
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(row.plus)
                        .fontWeight(.semibold)
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .monospacedDigit()
            }
        }
    }
}

/// One row of the paywall: a StoreKit product, or fixed launch prices in
/// UI-test fixture mode (no StoreKit there). Holds only what the rows and the
/// "Save N%" badge read.
struct PlanOption: Identifiable {
    let id: String
    let displayName: String
    let displayPrice: String
    let price: Decimal
    let priceFormatStyle: Decimal.FormatStyle.Currency
    /// nil for a non-subscription product.
    let periodUnit: Product.SubscriptionPeriod.Unit?
    let periodValue: Int
    /// Free trial offer, if eligible and configured in App Store Connect.
    let trialUnit: Product.SubscriptionPeriod.Unit?
    let trialValue: Int

    init(_ product: Product, introOffer: Product.SubscriptionOffer? = nil) {
        id = product.id
        displayName = product.displayName
        displayPrice = product.displayPrice
        price = product.price
        priceFormatStyle = product.priceFormatStyle
        periodUnit = product.subscription?.subscriptionPeriod.unit
        periodValue = product.subscription?.subscriptionPeriod.value ?? 0
        if let introOffer, introOffer.paymentMode == .freeTrial {
            trialUnit = introOffer.period.unit
            trialValue = introOffer.period.value
        } else {
            trialUnit = nil
            trialValue = 0
        }
    }

    private init(id: String, displayName: String, usd: String,
                 unit: Product.SubscriptionPeriod.Unit,
                 trialUnit: Product.SubscriptionPeriod.Unit? = nil,
                 trialValue: Int = 0) {
        let style = Decimal.FormatStyle.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        let price = Decimal(string: usd, locale: Locale(identifier: "en_US_POSIX")) ?? 0
        self.id = id
        self.displayName = displayName
        self.displayPrice = price.formatted(style)
        self.price = price
        self.priceFormatStyle = style
        self.periodUnit = unit
        self.periodValue = 1
        self.trialUnit = trialUnit
        self.trialValue = trialValue
    }

    /// Subscription length in months; nil for products billed by day/week.
    var months: Int? {
        switch periodUnit {
        case .month?: periodValue
        case .year?: periodValue * 12
        default: nil
        }
    }

    /// Launch prices and App Store Connect display names (US storefront, spec §15).
    static let fixtures: [PlanOption] = [
        PlanOption(id: PaywallSheet.productIDs[0], displayName: "Plus Yearly", usd: "14.99",
                   unit: .year, trialUnit: .day, trialValue: 7),
        PlanOption(id: PaywallSheet.productIDs[1], displayName: "Plus Monthly", usd: "2.99",
                   unit: .month),
    ]
}
