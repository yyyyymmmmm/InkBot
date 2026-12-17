import UIKit
import XCTest

/// Drives the same global Cards control as the phone, without credentials or a live gateway.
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
                               "-InkBotDebugAppBackground", "doodleTravel", "-InkBotDebugAppBackgroundCards", "YES",
                               "-InkBotDebugAppBackgroundCardStyle", "tinted"]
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

        let picker = app.segmentedControls.containing(.button, identifier: "Glass").firstMatch
        for _ in 0..<8 where !(picker.exists && picker.isHittable) { app.swipeUp() }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "Global Cards control")
        XCTAssertEqual(picker.buttons.allElementsBoundByIndex.map(\.label), ["Off", "Tinted", "Glass", "Solid"])
        for style in ["Solid", "Off", "Tinted", "Glass"] {
            let segment = picker.buttons[style]
            segment.tap()
            XCTAssertTrue(segment.wait(for: \.isSelected, toEqual: true, timeout: 3), style)
        }
        XCTAssertTrue(app.staticTexts["theme.backgroundCardStyleLine"].firstMatch.label == "Liquid Glass cards")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let close = app.buttons["settings.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        keep("settings-global-glass-" + mode, from: app)
        close.tap()
        let drawer = app.buttons["inkbot.drawer.front"].firstMatch
        if drawer.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        keep("list-global-glass-" + mode, from: app)
        #else
        throw XCTSkip("Uses an isolated phone simulator demo.")
        #endif
    }

    @MainActor func testGlobalGlassInLight() throws { try exercise(mode: "light") }
    @MainActor func testGlobalGlassInDark() throws { try exercise(mode: "dark") }
}
