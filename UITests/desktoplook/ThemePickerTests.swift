import XCTest

/// Run against the built-in demo so switching between layouts never needs credentials.
final class ThemePickerTests: XCTestCase {
    @MainActor private func open(look: Bool = false, scale: Int = 100,
                                 reset: Bool = true, appearance: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-InkBotDemoLists", "-InkBotDemoStill", "YES",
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

    @MainActor func testDayAndNightFollowTheDeviceAcrossLayouts() {
        continueAfterFailure = false
        let hermes = open()
        choose("dark", in: hermes)
        hermes.terminate()

        let desktop = open(look: true, reset: false)
        XCTAssertTrue(desktop.buttons["settings.appearance.dark"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 12))
        choose("light", in: desktop)
        desktop.terminate()

        let again = open(reset: false)
        XCTAssertTrue(again.buttons["settings.appearance.light"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 12))
        again.switches["settings.appearance"].firstMatch.tapAppearanceSwitch()
        XCTAssertTrue(again.buttons["settings.appearance.light"].firstMatch.waitForNonExistence(timeout: 4))
    }

    @MainActor func testModePickerAtLargeScale() {
        continueAfterFailure = false
        let app = open(scale: 150, appearance: true)
        choose("dark", in: app)
        XCTAssertTrue(app.buttons["settings.appearance.light"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["settings.theme-row"].exists)
        choose("light", in: app)
    }
}
