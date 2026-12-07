#if os(iOS)
import XCTest

/// Performance on fixture data (`-UITestFixtures`, no backend): memory, CPU
/// and time over one browsing session, and cold launch. Simulator numbers:
/// compare them run to run (regressions, a leak that grows every iteration),
/// not with a device — the simulator uses the Mac's RAM and iOS never kills
/// it for memory. Run by hand: codemagic.yaml › performance.
final class PerformanceTests: XCTestCase {
    private func makeApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITestFixtures",
            "-UITestPlan", "plus",
            "-UITestLocalHour", "10",
            "-onboardingDone", "YES",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        return app
    }

    private static var options: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        return options
    }

    /// Cold launch to the first frame.
    func testLaunch() {
        measure(metrics: [XCTApplicationLaunchMetric()], options: Self.options) {
            makeApp().launch()
        }
    }

    /// One app run, the same session five times: Best Now, spot detail ×5,
    /// map pans and zooms, Saved. Memory that keeps rising from one
    /// iteration to the next points to a leak.
    func testBrowsingSession() {
        let app = makeApp()
        app.launch()
        let top = app.descendants(matching: .any).matching(identifier: "spotRow.top").firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 15), "Best Now never loaded")
        measure(metrics: [XCTMemoryMetric(application: app), XCTCPUMetric(application: app), XCTClockMetric()],
                options: Self.options) {
            session(app)
        }
        app.terminate()
    }

    private func session(_ app: XCUIApplication) {
        let tabs = app.tabBars.firstMatch
        tabs.buttons["Best Now"].tap()
        for _ in 0..<5 {
            let row = Layout.firstPlainRow(app)
            guard row.exists else {
                XCTFail("no Best Now row")
                return
            }
            row.tap()
            guard app.buttons["spotAction.directions"].waitForExistence(timeout: 10) else {
                XCTFail("Spot Detail did not open")
                return
            }
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        tabs.buttons["Map"].tap()
        let map = app.maps.firstMatch
        if map.waitForExistence(timeout: 10) {
            for step in 0..<6 {
                if step.isMultiple(of: 2) { map.swipeLeft() } else { map.swipeRight() }
            }
            map.pinch(withScale: 2, velocity: 1)
            map.pinch(withScale: 0.5, velocity: -1)
        }
        tabs.buttons["Saved"].tap()
        _ = app.navigationBars.firstMatch.waitForExistence(timeout: 5)
    }
}
#endif
