import UIKit
import XCTest

/// Old card preferences must not bring back the picker or hide wallpaper controls.
final class SoftCardStyleTests: XCTestCase {
    @MainActor private func keep(_ name: String, from app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func exercise(mode: String) throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDebugDesktopLook", "NO", "-InkBotDebugSkin", "ios",
                               "-InkBotDebugAppearance", mode, "-hqn.appearance", mode,
                               "-InkBotDebugAppBackground", "doodleTravel",
                               "-hqn.appBackground.cards", "YES", "-hqn.appBackground.cardStyle", "glass"]
        app.launch()

        let menu = app.buttons["inkbot.navigation"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let settings = app.buttons["inkbot.drawer.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.inkBotOpenAppearance())
        let backgrounds = app.inkBotAppearance(app.buttons["settings.backgrounds-row"].firstMatch)
        XCTAssertTrue(backgrounds.isHittable)
        backgrounds.tap()

        XCTAssertTrue(app.sliders["theme.backgroundDim"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["theme.backgroundBlur"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["theme.backgroundCards"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["theme.backgroundCardStyleLine"].firstMatch.exists)
        XCTAssertFalse(app.segmentedControls.containing(.button, identifier: "Glass").firstMatch.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let close = app.buttons["settings.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        keep("settings-wallpaper-" + mode, from: app)
        close.tap()
        let drawer = app.buttons["inkbot.drawer.front"].firstMatch
        if drawer.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        keep("list-wallpaper-" + mode, from: app)
        #else
        throw XCTSkip("Uses an isolated phone simulator demo.")
        #endif
    }

    @MainActor func testLegacyCardsStayOffInLight() throws { try exercise(mode: "light") }
    @MainActor func testLegacyCardsStayOffInDark() throws { try exercise(mode: "dark") }
}
