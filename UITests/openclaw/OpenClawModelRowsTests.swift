import XCTest

/// Run against scripts/fixtures/openclaw-gateway.py --pages with TEST_RUNNER_HQN_OC_URL.
/// The row and its help have independent actions. Opening and closing each one must leave defaults alone.
final class OpenClawModelRowsTests: XCTestCase {
    @MainActor func testModelRowActions() throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["HQN_OC_URL"] else { throw XCTSkip("Requires the OpenClaw fixture") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HQN_SIGNIN_URL"] = url
        app.launchEnvironment["HQN_SIGNIN_OPENCLAW_TOKEN"] = env["HQN_OC_TOKEN"] ?? "demo-token-123"
        app.launchArguments = [
            "-InkBotDebugResetAccounts", "YES", "-InkBotDebugResetTheme", "YES", "-InkBotDebugThemeSide", "openclaw",
            "-InkBotDebugDesktopLook", "YES", "-InkBotDebugOpenClawPage", "models", "-InkBotDebugNoSwipePeek", "YES",
            "-dispatch.notifications.asked", "YES"
        ]
        app.launch()
        let primary = app.buttons["openclaw.models.defaults.model"].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 25))
        XCTAssertTrue(primary.isHittable, "The default model is on the first screen")
        let help = app.buttons["About Utility Model"].firstMatch
        for _ in 0..<8 where !help.exists || !help.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(help.isHittable)
        help.tap()
        let detail = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Handles generated titles")).firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        help.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 3))

        let utility = app.buttons["openclaw.models.defaults.utility"].firstMatch
        XCTAssertTrue(utility.isHittable)
        let original = utility.value as? String
        utility.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.74)).tap()
        let disabled = app.buttons["Disabled"].firstMatch
        XCTAssertTrue(disabled.waitForExistence(timeout: 3))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(disabled.waitForNonExistence(timeout: 3))
        XCTAssertEqual(utility.value as? String, original)

        let fallback = app.buttons["openclaw.models.defaults.fallback"].firstMatch
        for _ in 0..<3 where !fallback.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(fallback.isHittable)
        fallback.tap()
        XCTAssertTrue(app.navigationBars["Fallback models"].waitForExistence(timeout: 4))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(fallback.waitForExistence(timeout: 3))
    }
}
