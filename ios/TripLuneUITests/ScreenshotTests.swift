import XCTest

/// Walks the main screens with demo data and attaches a screenshot of each (kept in the .xcresult).
/// `scripts/export_screenshots.sh` copies them to docs/screenshots/<set>/. Not a pass/fail check of the design:
/// the screenshots are reviewed by eye. Skipped unless TRIPLUNE_SCREENSHOTS=1 so CI stays fast.
@MainActor
final class ScreenshotTests: XCTestCase {
    private func launch(_ args: [String]) throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TRIPLUNE_SCREENSHOTS"] == "1", "Screenshots run on demand")
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] + args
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

    /// Tab buttons can take a moment to become available after launch or a sheet closing; wait instead of failing.
    private func openTab(_ name: String, _ app: XCUIApplication) {
        let button = app.tabBars.firstMatch.buttons[name]
        if !button.waitForExistence(timeout: 8) {
            app.swipeDown(velocity: .slow)  // a minimised tab bar comes back on scroll
            _ = button.waitForExistence(timeout: 4)
        }
        button.tap()
    }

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
            openTab(name, app)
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

    func testCalendar() throws {
        let app = try launch(["-seedDemo"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        openTab("Trips", app)
        let trip = app.staticTexts["Demo · Lisbon long weekend"].firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 10))
        trip.tap()
        let plan = app.buttons["Plan"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        plan.tap()
        for (mode, file) in [("Week", "19-calendar-week"), ("Month", "20-calendar-month"), ("Timeline", "21-timeline")] {
            let button = app.buttons[mode].firstMatch
            guard button.waitForExistence(timeout: 5) else { continue }
            button.tap()
            settle(1.5)
            shot(file, app)
        }
    }

    // MARK: Against a local backend (`make api`): real providers, so this spends a few provider requests.

    private func serverUp() -> Bool {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var ok = false
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8000/health")!) { _, resp, _ in
            ok = (resp as? HTTPURLResponse)?.statusCode == 200
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3)
        return ok
    }

    func testAgentResearchAndPlan() throws {
        let app = try launch(["-skipOnboarding", "-devSignIn", "shots\(Int.random(in: 1000...9999))"])
        try XCTSkipUnless(serverUp(), "Needs the local backend")
        openTab("Assistant", app)
        let input = app.textFields["assistant.input"].exists ? app.textFields["assistant.input"] : app.textViews["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: input)
        waitForExpectations(timeout: 15)
        input.tap()
        input.typeText(ProcessInfo.processInfo.environment["TRIPLUNE_SHOT_PROMPT"]
            ?? "3 days in Rome from London in March for two under 900 euros")
        app.buttons["assistant.send"].tap()
        settle(4)
        shot("13-research-active", app)
        let create = app.buttons["Create this trip"]
        XCTAssertTrue(create.waitForExistence(timeout: 240))
        settle(1.5)
        shot("14-plan-end", app)
        // Put the keyboard away first (a swipe over it would type), then scroll back up through the plan.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        settle(1)
        for i in 1...8 {
            top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
            settle(0.8)
            shot(String(format: "15-plan-%02d", i), app)
        }
        // Checkout review: create the trip, then "Book…" on an offer. Only the review screen is captured; nothing is
        // confirmed (the sheet re-checks the price with the provider, which is a read).
        let down = { top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))) }
        for _ in 0..<14 where !create.isHittable { down() }
        if create.isHittable {
            create.tap()
            settle(3)
            openTab("Assistant", app)
            settle(1.5)
            let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Book'")).firstMatch
            for _ in 0..<16 where !book.isHittable { top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))) }
            if book.isHittable {
                book.tap()
                let tripRow = app.cells.firstMatch
                if tripRow.waitForExistence(timeout: 5) {
                    tripRow.tap()
                    settle(8)
                    shot("22-checkout-review", app)
                    if app.buttons["Cancel"].firstMatch.exists { app.buttons["Cancel"].firstMatch.tap() }
                }
            }
        }

        openTab("Profile", app)
        let studio = app.buttons["Developer Studio"].firstMatch
        for _ in 0..<6 where !studio.isHittable { app.swipeUp(velocity: .slow) }
        if studio.isHittable {
            studio.tap()
            settle(3)
            shot("18-developer-studio", app)
        }
    }

    func testDeveloperStudio() throws {
        let app = try launch(["-skipOnboarding", "-devSignIn", "studio\(Int.random(in: 1000...9999))"])
        try XCTSkipUnless(serverUp(), "Needs the local backend")
        openTab("Profile", app)
        let studio = app.buttons["Developer Studio"].firstMatch
        XCTAssertTrue(studio.waitForExistence(timeout: 10))
        for _ in 0..<8 where !studio.isHittable { app.swipeUp(velocity: .slow) }
        studio.tap()
        XCTAssertTrue(app.staticTexts["Ignav live fares"].waitForExistence(timeout: 15))
        settle(1)
        shot("18-developer-studio", app)
    }
}
