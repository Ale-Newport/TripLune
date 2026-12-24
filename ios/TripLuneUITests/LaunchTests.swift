import XCTest

/// End-to-end UI flows on the simulator. Each test launches with an in-memory store (`-uiTesting`).
@MainActor
final class LaunchTests: XCTestCase {
    private func launch(_ args: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] + args
        app.launch()
        return app
    }

    func testOnboardingCanBeCompletedAndShowsHome() throws {
        let app = launch([])
        let start = app.buttons["onboarding.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        // Every step can be skipped.
        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Plan with AI"].firstMatch.waitForExistence(timeout: 5))
    }

    func testTabsAreReachable() throws {
        let app = launch(["-skipOnboarding"])
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        for name in ["Explore", "Trips", "Assistant", "Profile", "Home"] {
            tabs.buttons[name].tap()
            XCTAssertTrue(tabs.buttons[name].isSelected, "\(name) tab should be selected")
        }
    }

    func testDemoTripAppearsOnHomeWithCountdown() throws {
        let app = launch(["-seedDemo"])
        XCTAssertTrue(app.staticTexts["Demo · Lisbon long weekend"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["days to go"].firstMatch.exists)
    }

    func testExploreShowsEditorialPicksAndGenerator() throws {
        let app = launch(["-skipOnboarding"])
        app.tabBars.firstMatch.buttons["Explore"].tap()
        XCTAssertTrue(app.staticTexts["Generate a trip"].waitForExistence(timeout: 10))
        app.staticTexts["Generate a trip"].tap()
        XCTAssertTrue(app.navigationBars["Generate a trip"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Browse by mood"].waitForExistence(timeout: 5))
    }

    func testSpanishInterface() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-skipOnboarding", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        for name in ["Inicio", "Explorar", "Viajes", "Asistente", "Perfil"] {
            XCTAssertTrue(tabs.buttons[name].exists, "Missing Spanish tab \(name)")
        }
        XCTAssertTrue(app.staticTexts["Planificar con IA"].firstMatch.waitForExistence(timeout: 5)
                      || app.buttons["Planificar con IA"].firstMatch.exists)
    }
}
