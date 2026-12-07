#if os(iOS)
import XCTest

/// Every iPhone screen, sheet and state on fixture data (`-UITestFixtures`,
/// no backend), for review without a device: CI uploads them as the
/// `ios-screenshots` artifact. Layout is checked by LayoutTests; this only
/// captures. Each test launches fresh, so one screen never depends on
/// another, and captures even when a step fails (the failure is reported
/// next to the image).
final class PhoneScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    // MARK: - Helpers

    /// Language of the app under test; labels the tests tap are looked up in it.
    private var language = ScreenshotLanguage.current

    private func launch(plan: String = "free", localHour: Int = 10,
                        language: String = ScreenshotLanguage.current,
                        dark: Bool = false, onboardingDone: Bool = true,
                        extra: [String] = []) -> XCUIApplication {
        self.language = language
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITestFixtures",
            "-UITestPlan", plan,
            "-UITestLocalHour", String(localHour),
            "-onboardingDone", onboardingDone ? "YES" : "NO",
            "-AppleLanguages", "(\(language))", "-AppleLocale", ScreenshotLanguage.locale(language),
            "-UITestAppearance", dark ? "dark" : "light",
        ] + extra
        app.launch()
        return app
    }

    @discardableResult
    private func waitForResults(_ app: XCUIApplication, _ context: String) -> XCUIElement {
        let top = app.descendants(matching: .any).matching(identifier: "spotRow.top").firstMatch
        if !top.waitForExistence(timeout: 15) {
            XCTFail("[\(context)] Best Now never loaded")
        }
        settle(1.5)
        return top
    }

    private func settle(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: seconds)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Taps `element` (scrolling to it first); reports instead of failing hard.
    @discardableResult
    private func tap(_ element: XCUIElement, _ what: String, in app: XCUIApplication,
                     timeout: TimeInterval = 5) -> Bool {
        if !element.waitForExistence(timeout: timeout) || !element.isHittable {
            Layout.scrollTo(element, in: app)
        }
        guard element.exists, element.isHittable else {
            XCTFail("could not reach \(what)")
            return false
        }
        element.tap()
        settle(1.5)
        return true
    }

    /// The app's text for an English label, in the language under test.
    private func t(_ english: String) -> String { ScreenshotLanguage.text(english, in: language) }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", t(label))).firstMatch
    }

    private func button(_ app: XCUIApplication, beginningWith prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func id(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// iPhone Duo folded draws the tabs as a side rail outside `tabBars`,
    /// so fall back to any button, then any element, with the tab's label.
    private func openTab(_ app: XCUIApplication, _ english: String) {
        let label = t(english)
        let barButton = app.tabBars.buttons[label]
        if barButton.waitForExistence(timeout: 3) {
            tap(barButton, "\(label) tab", in: app)
            return
        }
        let byLabel = NSPredicate(format: "label == %@", label)
        let anyButton = app.buttons.matching(byLabel).firstMatch
        let target = anyButton.exists
            ? anyButton
            : app.descendants(matching: .any).matching(byLabel).firstMatch
        tap(target, "\(label) tab", in: app)
    }

    /// Spot Detail of the first "More nearby" row (the decision card opens
    /// the spot at its window hour; a plain row is the common path).
    private func openSpotDetail(_ app: XCUIApplication) {
        waitForResults(app, "detail")
        tap(Layout.firstPlainRow(app), "first nearby row", in: app)
        if !app.buttons["spotAction.directions"].waitForExistence(timeout: 10) {
            XCTFail("Spot Detail did not open")
        }
        settle(1.5)
    }

    // MARK: - Onboarding

    func test01Onboarding() {
        let app = launch(onboardingDone: false)
        let next = button(app, "Continue")
        if !next.waitForExistence(timeout: 10) { XCTFail("onboarding not shown") }
        settle(1)
        capture("01-onboarding-welcome")
        if tap(next, "Continue", in: app) {
            capture("02-onboarding-where")
            if tap(button(app, "Choose a City"), "Choose a City", in: app) {
                capture("03-onboarding-city-list")
                if tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Amsterdam")).firstMatch,
                       "Amsterdam row", in: app) {
                    capture("04-onboarding-good-day-tips")
                }
            }
        }
        app.terminate()
    }

    // MARK: - Best Now

    func test02BestNow() {
        let app = launch()
        waitForResults(app, "best now")
        capture("05-best-now")
        app.swipeUp(velocity: .slow)
        settle(1)
        capture("06-best-now-scrolled")
        app.swipeUp(velocity: .slow)
        settle(1)
        capture("07-best-now-bottom")
        app.terminate()
    }

    /// Responses held back 30 s: the skeleton rows while Best Now loads.
    func test03Loading() {
        let app = launch(extra: ["-UITestDelay", "30"])
        settle(4)
        capture("08-best-now-loading")
        app.terminate()
    }

    /// Every request fails as "not connected to the internet".
    func test04Offline() {
        let app = launch(extra: ["-UITestOffline", "YES"])
        settle(8)
        capture("09-best-now-offline")
        app.terminate()
    }

    func test05Night() {
        let app = launch(localHour: 2)
        waitForResults(app, "night")
        capture("10-best-now-night")
        app.terminate()
    }

    func test06Dark() {
        let app = launch(dark: true)
        waitForResults(app, "dark")
        capture("11-best-now-dark")
        openSpotDetail(app)
        capture("12-spot-detail-dark")
        app.terminate()
    }

    func test07German() {
        let app = launch(language: "de")
        waitForResults(app, "de")
        capture("13-best-now-de")
        openSpotDetail(app)
        capture("14-spot-detail-de")
        app.terminate()
    }

    // MARK: - Place, time, filters, getaways

    func test08PlaceMenuAndCityPicker() {
        let app = launch()
        waitForResults(app, "place")
        if tap(button(app, "Amsterdam"), "place menu", in: app) {
            capture("15-place-menu")
            if tap(button(app, "Choose a City…"), "Choose a City…", in: app) {
                capture("16-city-picker")
            }
        }
        app.terminate()
    }

    func test09Getaways() {
        let app = launch()
        waitForResults(app, "getaways")
        if tap(button(app, "Amsterdam"), "place menu", in: app),
           tap(button(app, "Where's Nice This Weekend?"), "Where's Nice This Weekend?", in: app) {
            settle(1.5)
            capture("17-getaways")
        }
        app.terminate()
    }

    func test10WhenMenuAndTimePicker() {
        let app = launch()
        waitForResults(app, "when")
        // The menu's label reads "Time: Now".
        if tap(button(app, beginningWith: ScreenshotLanguage.prefix(of: "Time: %@", in: language)),
               "When menu", in: app) {
            capture("18-when-menu")
            if tap(button(app, "Choose a Time…"), "Choose a Time…", in: app) {
                capture("19-time-picker")
            }
        }
        app.terminate()
    }

    func test11Filters() {
        let app = launch()
        waitForResults(app, "filters")
        if tap(button(app, "Filters"), "Filters", in: app) {
            capture("20-filters")
        }
        app.terminate()
    }

    // MARK: - Spot Detail and its sheets

    func test12SpotDetail() {
        let app = launch()
        openSpotDetail(app)
        capture("21-spot-detail")
        app.swipeUp(velocity: .slow)
        settle(1)
        capture("22-spot-detail-scrolled")
        app.swipeUp(velocity: .slow)
        settle(1)
        capture("23-spot-detail-bottom")
        app.terminate()
    }

    func test13ScoreBreakdown() {
        let app = launch()
        openSpotDetail(app)
        if tap(button(app, beginningWith: ScreenshotLanguage.prefix(of: "Why %lld?", in: language)),
               "Why NN?", in: app) {
            capture("24-score-breakdown")
        }
        app.terminate()
    }

    // MARK: - Website shots (no half-scrolled content at the top)

    /// Spot Detail with "Next 7 days" brought to the top of the screen.
    func test23MarketingWeek() { marketingWeek(dark: false, name: "42-marketing-week") }

    /// The score breakdown pulled up to its full height.
    func test24MarketingWhy() { marketingWhy(dark: false, name: "43-marketing-why") }

    /// The website's screens in dark appearance (the site follows the
    /// visitor's system setting and shows these then).
    func test25WebsiteDark() {
        var app = launch(dark: true)
        waitForResults(app, "dark best now")
        capture("50-dark-best-now")
        openTab(app, "Map")
        settle(2)
        capture("51-dark-map")
        app.terminate()

        app = launch(dark: true)
        openSpotDetail(app)
        capture("52-dark-spot")
        app.terminate()

        app = launch(localHour: 2, dark: true)
        waitForResults(app, "dark night")
        capture("53-dark-night")
        app.terminate()

        app = launch(dark: true)
        waitForResults(app, "dark getaways")
        if tap(button(app, "Amsterdam"), "place menu", in: app),
           tap(button(app, "Where's Nice This Weekend?"), "Where's Nice This Weekend?", in: app) {
            settle(1.5)
            capture("54-dark-getaways")
        }
        app.terminate()

        app = launch(plan: "plus", dark: true)
        waitForResults(app, "dark saved")
        openTab(app, "Saved")
        capture("55-dark-saved")
        app.terminate()
    }

    func test26WebsiteDarkWeek() { marketingWeek(dark: true, name: "56-dark-week") }

    func test27WebsiteDarkWhy() { marketingWhy(dark: true, name: "57-dark-why") }

    private func marketingWeek(dark: Bool, name: String) {
        let app = launch(dark: dark)
        openSpotDetail(app)
        let header = app.staticTexts[t("Next 7 days")]
        if !header.waitForExistence(timeout: 5) || !header.isHittable {
            Layout.scrollTo(header, in: app)
        }
        guard header.exists else { return XCTFail("no Next 7 days header") }
        bringToTop(header, in: app)
        capture(name)
        app.terminate()
    }

    private func marketingWhy(dark: Bool, name: String) {
        let app = launch(dark: dark)
        openSpotDetail(app)
        let why = ScreenshotLanguage.prefix(of: "Why %lld?", in: language)
        guard tap(button(app, beginningWith: why), "Why NN?", in: app) else { return }
        let sheetTitle = app.navigationBars.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", why)).firstMatch
        if sheetTitle.waitForExistence(timeout: 3) {
            let start = sheetTitle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow,
                        thenHoldForDuration: 0.3)
            settle(1.5)
        }
        capture(name)
        app.terminate()
    }

    /// Drags `element` up to just under the navigation bar, holding at the
    /// end so the list does not keep scrolling.
    /// Scrolls a list row into the visible area (above the floating tab
    /// bar) and taps its centre. Saved's plan row sits below the fold in
    /// longer languages, where `isHittable` throws ("activation point
    /// invalid") instead of answering, so it is never asked here.
    @discardableResult
    private func revealAndTap(_ element: XCUIElement, _ what: String, in app: XCUIApplication) -> Bool {
        guard element.waitForExistence(timeout: 10) else {
            XCTFail("could not find \(what)")
            return false
        }
        let visible = CGRect(x: 0, y: app.frame.height * 0.12,
                             width: app.frame.width, height: app.frame.height * 0.72)
        for _ in 0..<8 {
            let frame = element.frame
            if !frame.isEmpty, visible.contains(CGPoint(x: frame.midX, y: frame.midY)) { break }
            if frame.midY < visible.minY {
                app.swipeDown(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
            settle(0.8)
        }
        let frame = element.frame
        guard !frame.isEmpty, visible.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
            XCTFail("could not scroll to \(what)")
            return false
        }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        settle(1.5)
        return true
    }

    private func bringToTop(_ element: XCUIElement, in app: XCUIApplication) {
        let target = app.navigationBars.firstMatch.exists
            ? app.navigationBars.firstMatch.frame.maxY + 16
            : app.frame.height * 0.14
        let dy = element.frame.minY - target
        guard dy > 8 else { return }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        let end = start.withOffset(CGVector(dx: 0, dy: -dy))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow,
                    thenHoldForDuration: 0.5)
        settle(1)
    }

    // MARK: - Website screens (pickhour-web/public/screens)

    // One test per screen, light then dark, numbered 60+ so they sort after
    // the App Store set. scripts/website-screens.py turns an exported run
    // into the site's WebP files (see the mapping there). Each runs in the
    // CI language, so the nl/de/es jobs give the localized sets.

    /// Best Now with "With Kids" on: the chips row, the answer and the
    /// weather under it, with the chosen mode visible at the top.
    func test28WebsiteBestNow() { websiteBestNow(dark: false, name: "60-website-best-now") }
    func test29WebsiteBestNowDark() { websiteBestNow(dark: true, name: "61-website-best-now-dark") }

    /// The map once every fixture pin has landed (ten parks around the centre).
    func test30WebsiteMap() { websiteMap(dark: false, name: "62-website-map") }
    func test31WebsiteMapDark() { websiteMap(dark: true, name: "63-website-map-dark") }

    /// Saved → This Week with five saved spots whose best day differs
    /// (`-UITestVariedWeek`): the week reads across several parks.
    func test32WebsiteSaved() { websiteSaved(dark: false, name: "64-website-saved") }
    func test33WebsiteSavedDark() { websiteSaved(dark: true, name: "65-website-saved-dark") }

    /// A shared plan that turned worse (`-UITestPlanStory`): 41 now, 86 when
    /// planned, the better time and who's coming. Two captures: the top
    /// (status + Looks Better) and scrolled to Who's Coming.
    func test34WebsitePlan() { websitePlan(dark: false, name: "66-website-plan") }
    func test35WebsitePlanDark() { websitePlan(dark: true, name: "67-website-plan-dark") }

    private func websiteBestNow(dark: Bool, name: String) {
        let app = launch(dark: dark)
        waitForResults(app, "website best now")
        // Filters persist between launches: tap only when the chip is off,
        // and turn it off again after the capture so later tests (and the
        // dark run) start without it.
        let chip = id(app, "activityMode.kids")
        let wasOn = chip.waitForExistence(timeout: 5) && chip.isSelected
        if !wasOn, tap(chip, "With Kids chip", in: app) {
            waitForResults(app, "website best now, with kids")
        }
        // No swipe back to the top: the chips are the first row and the list
        // has not moved, and a swipe down there would start pull-to-refresh.
        capture(name)
        if chip.isSelected {
            chip.tap()
            settle(1)
        }
        app.terminate()
    }

    private func websiteMap(dark: Bool, name: String) {
        let app = launch(dark: dark)
        waitForResults(app, "website map")
        openTab(app, "Map")
        let pin = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Westerpark")).firstMatch
        if !pin.waitForExistence(timeout: 10) {
            XCTFail("map pins did not load")
        }
        settle(3)   // tiles and the pins' fade-in
        capture(name)
        app.terminate()
    }

    private func websiteSaved(dark: Bool, name: String) {
        let app = launch(plan: "plus", dark: dark, extra: ["-UITestVariedWeek", "YES"])
        waitForResults(app, "website saved")
        openTab(app, "Saved")
        if !id(app, "planRow").waitForExistence(timeout: 10) {
            XCTFail("This Week did not load")
        }
        settle(1.5)
        capture(name)
        app.terminate()
    }

    private func websitePlan(dark: Bool, name: String) {
        let app = launch(dark: dark, extra: ["-UITestPlanStory", "YES"])
        waitForResults(app, "website plan")
        openTab(app, "Saved")
        guard revealAndTap(id(app, "picnicPlanRow"), "the fixture plan's row", in: app) else {
            return app.terminate()
        }
        settle(1.5)
        capture(name)
        app.swipeUp(velocity: .slow)
        settle(1)
        capture("\(name)-guests")
        app.terminate()
    }

    func test14AlertEditor() {
        let app = launch()
        openSpotDetail(app)
        if tap(app.buttons["spotAction.alert"], "Alert", in: app) {
            capture("25-alert-editor")
        }
        app.terminate()
    }

    func test15Report() {
        let app = launch()
        openSpotDetail(app)
        if tap(button(app, "Is this spot still here?"), "Is this spot still here?", in: app) {
            capture("26-report")
        }
        app.terminate()
    }

    // MARK: - Plans, Saved

    /// Plan It on the decision card, then the plan in Saved and its sheet.
    func test16Plans() {
        let app = launch()
        waitForResults(app, "plans")
        if tap(id(app, "planItButton"), "Plan It", in: app) {
            capture("27-planned")
        }
        openTab(app, "Saved")
        capture("28-saved-with-plan")
        if revealAndTap(id(app, "picnicPlanRow"), "plan row", in: app) {
            capture("29-plan-sheet")
        }
        app.terminate()
    }

    func test17SavedFree() {
        let app = launch()
        waitForResults(app, "saved free")
        openTab(app, "Saved")
        capture("30-saved-free")
        app.terminate()
    }

    func test18SavedPlus() {
        let app = launch(plan: "plus")
        waitForResults(app, "saved plus")
        openTab(app, "Saved")
        capture("31-saved-plus")
        app.swipeUp(velocity: .slow)
        settle(1)
        capture("32-saved-plus-scrolled")
        app.terminate()
    }

    // MARK: - Map

    func test19Map() {
        let app = launch()
        waitForResults(app, "map")
        openTab(app, "Map")
        settle(2)   // tiles
        capture("33-map")
        let pin = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Vondelpark")).firstMatch
        if tap(pin, "Vondelpark pin", in: app) {
            settle(1)
            capture("34-map-spot-sheet")
        }
        app.terminate()
    }

    // MARK: - Settings, paywall

    func test20Settings() {
        let app = launch()
        waitForResults(app, "settings")
        openTab(app, "Settings")
        capture("35-settings")
        app.swipeUp(velocity: .slow)
        settle(1)
        capture("36-settings-bottom")
        if tap(button(app, "Delete My Data"), "Delete My Data", in: app) {
            capture("37-delete-data-confirm")
        }
        app.terminate()
    }

    func test21SettingsPlus() {
        let app = launch(plan: "plus")
        waitForResults(app, "settings plus")
        openTab(app, "Settings")
        capture("38-settings-plus")
        app.terminate()
    }

    func test22Paywall() {
        let app = launch()
        waitForResults(app, "paywall")
        if tap(button(app, "See more picks with Plus"), "See more picks with Plus", in: app) {
            settle(1)
            capture("39-paywall")
            app.swipeUp(velocity: .slow)
            settle(1)
            capture("40-paywall-bottom")
            // Dismissing may ask why (PaywallSurvey).
            app.swipeDown(velocity: .fast)
            settle(2)
            capture("41-paywall-dismissed")
        }
        app.terminate()
    }
}
#endif
