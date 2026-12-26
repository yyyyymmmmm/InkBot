import XCTest

/// Run against the built-in demo so switching between catalogs never needs credentials.
final class ThemePickerTests: XCTestCase {
    @MainActor private func open(_ side: String, look: Bool = false, scale: Int = 100,
                                 reset: Bool = true, appearance: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-InkBotDemoLists", "-InkBotDemoStill", "YES", "-InkBotDebugThemeSide", side,
            "-InkBotDebugDesktopLook", look ? "YES" : "NO", "-InkBotDebugUIScale", String(scale)
        ]
        if reset { app.launchArguments += ["-InkBotDebugResetTheme", "YES"] }
        app.launchArguments += appearance
            ? ["-InkBotDebugOpenSettings", "YES", "-InkBotDebugOpenAppearance", "YES"]
            : ["-InkBotDebugOpenTheme", "YES"]
        app.launch()
        return app
    }

    @MainActor private func choose(_ mode: String, in app: XCUIApplication) {
        let automatic = app.switches["settings.appearance"].firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 12))
        let option = app.buttons["settings.appearance." + mode].firstMatch
        if !option.exists { automatic.tapAppearanceSwitch() }
        XCTAssertTrue(option.waitForExistence(timeout: 4))
        option.tap()
        XCTAssertTrue(option.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    @MainActor func testDayAndNightFollowTheDeviceAcrossGateways() {
        continueAfterFailure = false
        let hermes = open("hermes")
        choose("dark", in: hermes)
        hermes.terminate()

        let claw = open("openclaw", look: true, reset: false)
        XCTAssertTrue(claw.buttons["settings.appearance.dark"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 12))
        XCTAssertFalse(claw.buttons["theme.skin.oc-dash"].exists)
        choose("light", in: claw)
        claw.terminate()

        let again = open("hermes", reset: false)
        XCTAssertTrue(again.buttons["settings.appearance.light"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 12))
        again.switches["settings.appearance"].firstMatch.tapAppearanceSwitch()
        XCTAssertTrue(again.buttons["settings.appearance.light"].firstMatch.waitForNonExistence(timeout: 4))
    }

    @MainActor func testModePickerAtLargeScale() {
        continueAfterFailure = false
        let app = open("openclaw", scale: 150, appearance: true)
        choose("dark", in: app)
        XCTAssertTrue(app.buttons["settings.appearance.light"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["settings.theme-row"].exists)
        choose("light", in: app)
    }

    /// Set TEST_RUNNER_HQN_OC_URL to the loopback OpenClaw fixture with --pages.
    @MainActor func testGatewayDoesNotAddLocalThemesInEitherLayout() throws {
        guard let url = ProcessInfo.processInfo.environment["HQN_OC_URL"],
              URL(string: url)?.host == "127.0.0.1" else { throw XCTSkip("Requires the local OpenClaw fixture") }
        // The app restores a saved account (and its theme side) even after the fixture has stopped.
        // Leave this test simulator signed out for the next launch, including hosted palette tests.
        defer {
            let clean = XCUIApplication()
            clean.launchEnvironment["HQN_SIGNIN_URL"] = ""
            clean.launchEnvironment["HQN_SIGNIN_OPENCLAW_TOKEN"] = ""
            clean.launchArguments = ["-InkBotDebugResetAccounts", "YES"]
            clean.launch()
            clean.terminate()
        }
        continueAfterFailure = false
        for look in ["NO", "YES"] {
            let app = XCUIApplication()
            app.launchEnvironment["HQN_SIGNIN_URL"] = url
            app.launchEnvironment["HQN_SIGNIN_OPENCLAW_TOKEN"] = "demo-token-123"
            app.launchArguments = [
                "-InkBotDebugResetAccounts", "YES", "-InkBotDebugResetTheme", "YES", "-InkBotDebugThemeSide", "openclaw",
                "-InkBotDebugDesktopLook", look, "-InkBotDebugOpenTheme", "YES", "-InkBotOpenClawThemeSyncEnabled", "NO",
                "-dispatch.notifications.asked", "YES"
            ]
            app.launch()
            XCTAssertTrue(app.switches["settings.appearance"].firstMatch.waitForExistence(timeout: 12))
            XCTAssertFalse(app.buttons["theme.skin.oc-claw"].exists)
            XCTAssertFalse(app.buttons["theme.skin.oc-tide"].exists)
            choose("dark", in: app)
            choose("light", in: app)
            app.terminate()
        }
    }
}
