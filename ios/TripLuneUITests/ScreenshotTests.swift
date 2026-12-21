import XCTest

/// Walks the main screens with demo data and attaches a screenshot of each (kept in the .xcresult).
/// `scripts/export_screenshots.sh` copies them to docs/screenshots/<set>/. Not a pass/fail check of the design:
/// the screenshots are reviewed by eye. Skipped unless TRIPLUNE_SCREENSHOTS=1 so CI stays fast.
@MainActor
final class ScreenshotTests: XCTestCase {
    private func launch(_ args: [String], dark: Bool = false) throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TRIPLUNE_SCREENSHOTS"] == "1", "Screenshots run on demand")
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] + args
        if dark { app.launchArguments += ["-UIUserInterfaceStyle", "dark"] }
        app.launch()
        return app
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func settle(_ seconds: TimeInterval = 1.2) { Thread.sleep(forTimeInterval: seconds) }

    func testOnboarding() throws {
        let app = try launch([])
        XCTAssertTrue(app.buttons["onboarding.start"].waitForExistence(timeout: 10))
        settle()
        shot("01-onboarding", app)
    }

    func testMainTabs() throws {
        let app = try launch(["-seedDemo"])
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        settle(2)
        shot("02-home", app)
        for (name, file) in [("Explore", "03-explore"), ("Trips", "04-trips"), ("Assistant", "05-assistant"), ("Profile", "16-profile")] {
            tabs.buttons[name].tap()
            settle()
            shot(file, app)
        }
    }

    func testTripDetailSections() throws {
        let app = try launch(["-seedDemo"])
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        tabs.buttons["Trips"].tap()
        let trip = app.staticTexts["Demo · Lisbon long weekend"].firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 10))
        trip.tap()
        settle(2)
        shot("06-trip-overview", app)
        for (section, file) in [("Plan", "07-trip-plan"), ("Map", "08-trip-map"), ("Bookings", "09-trip-bookings"),
                                ("Money", "10-trip-money"), ("Memories", "11-trip-memories")] {
            let button = app.buttons[section].firstMatch
            guard button.waitForExistence(timeout: 5) else { continue }
            button.tap()
            settle(section == "Map" ? 3 : 1.2)
            shot(file, app)
        }
    }

    func testTodayPanel() throws {
        let app = try launch(["-seedDemoToday"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        settle(2)
        shot("12-today-home", app)
    }

    func testDarkMode() throws {
        let app = try launch(["-seedDemo"], dark: true)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        settle(2)
        shot("17-home-dark", app)
    }
}
