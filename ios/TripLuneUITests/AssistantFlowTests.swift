import XCTest

/// End-to-end against a local TripLune server (`make api`): sign in, ask for a trip in natural language, wait for the
/// researched plan streamed back, and turn it into a trip. Skips when no server is reachable.
@MainActor
final class AssistantFlowTests: XCTestCase {
    private func serverUp() -> Bool {
        let url = URL(string: "http://127.0.0.1:8000/health")!
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var ok = false
        URLSession.shared.dataTask(with: url) { _, resp, _ in
            ok = (resp as? HTTPURLResponse)?.statusCode == 200
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3)
        return ok
    }

    func testAskForAWeekendAndCreateTheTrip() throws {
        continueAfterFailure = false
        try XCTSkipUnless(serverUp(), "Start the backend with `make api` to run this test")
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-skipOnboarding", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-devSignIn", "uitest\(Int.random(in: 1000...9999))"]
        app.launch()
        app.tabBars.firstMatch.buttons["Assistant"].tap()

        let input = app.textFields["assistant.input"].exists ? app.textFields["assistant.input"] : app.textViews["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        // Signing in happens at launch; the composer becomes enabled once the session exists.
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: input)
        waitForExpectations(timeout: 15)
        input.tap()
        input.typeText("Romantic 3 day getaway to Lisbon from London in March for two under 600 euros")
        app.buttons["assistant.send"].tap()

        // Research runs on real open-data providers; allow time for it.
        let create = app.buttons["Create this trip"]
        XCTAssertTrue(create.waitForExistence(timeout: 180), "The researched plan should arrive with a Create button")
        create.tap()
        XCTAssertTrue(app.buttons["Plan"].waitForExistence(timeout: 30) || app.staticTexts["Lisbon"].firstMatch.waitForExistence(timeout: 5),
                      "Accepting the plan should open the new trip")
    }

    /// "Check live prices" on a synthetic results page (DEBUG fixture, no real site is opened): the in-app browser reads
    /// the visible result cards, the server parses them, and they come back as "Seen on site" cards.
    func testLivePricesAreReadFromTheOpenPage() throws {
        continueAfterFailure = false
        try XCTSkipUnless(serverUp(), "Start the backend with `make api` to run this test")
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-skipOnboarding", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
                               "-devSignIn", "uitest\(Int.random(in: 1000...9999))", "-livePriceFixture", "stay"]
        app.launch()
        XCTAssertTrue(app.buttons["Read prices"].waitForExistence(timeout: 20), "The in-app browser should open")
        // Results are read automatically once the page settles (including a card that renders late).
        XCTAssertTrue(app.navigationBars["4 on Fixture Stays"].waitForExistence(timeout: 30), "Four hotels should be read")
        XCTAssertTrue(app.staticTexts["Hotel Colina Verde"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Seen on site"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Ana Example"].exists)  // the page header with the account name is never read
    }
}
