import XCTest
import UIKit

final class AppearanceInteractionTests: XCTestCase {
    @MainActor private func openAppearance(from tab: String, label: String) throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotDebugUIScale", "100",
                               "-InkBotDebugSkin", "ios", "-InkBotDebugAppearance", "dark"]
        app.launch()
        let menu = app.buttons["inkbot.navigation"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        let row = app.tabButton(id: tab, label: label)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let settings = app.buttons["inkbot.drawer.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        settings.tap()
        XCTAssertTrue(app.inkBotOpenAppearance())
        let automatic = app.switches["settings.appearance"].firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 4))
        if !app.buttons["settings.appearance.light"].firstMatch.exists { automatic.tapAppearanceSwitch() }
        return app
        #else
        throw XCTSkip("Requires the simulator demo fixture.")
        #endif
    }

    @MainActor func testReturnToSessionsAfterPaletteOnly() throws {
        let app = try openAppearance(from: "tab-sessions", label: "Sessions")
        app.inkBotAppearance(app.buttons["settings.appearance.dark"].firstMatch).tap()
        app.inkBotAppearance(app.buttons["settings.appearance.light"].firstMatch).tap()
        try checkReturn(app, page: "sessions")
    }

    @MainActor func testChangePaletteAndDragTextSizeInPlace() throws {
        let app = try openAppearance(from: "tab-bots", label: "Agents")
        for id in ["light", "dark", "light"] {
            let choice = app.inkBotAppearance(app.buttons["settings.appearance." + id].firstMatch)
            XCTAssertTrue(choice.isHittable)
            choice.tap()
            XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 2))
        }

        let slider = app.inkBotAppearance(app.sliders["theme.uiScale"].firstMatch)
        let percent = app.staticTexts["appearance.scalePercent"].firstMatch
        for (position, expected) in [(1.0, "150%"), (0.0, "90%"), (0.25, "100%")] {
            XCTAssertTrue(slider.isHittable)
            slider.adjust(toNormalizedSliderPosition: CGFloat(position))
            XCTAssertTrue(percent.wait(for: \.label, toEqual: expected, timeout: 2))
        }
        XCTAssertTrue(app.inkBotAppearance(app.buttons["settings.appearance.light"].firstMatch).isSelected)
        try checkReturn(app, page: "agents")
    }

    @MainActor private func checkReturn(_ app: XCUIApplication, page: String) throws {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let close = app.buttons["settings.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        let front = app.buttons["inkbot.drawer.front"].firstMatch
        let menu = app.buttons["inkbot.navigation"].firstMatch
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(front.exists)
        menu.tap()
        XCTAssertTrue(front.waitForExistence(timeout: 5))
        try checkLightPage(app, "drawer-after-appearance")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["inkbot.navigation"].firstMatch.waitForExistence(timeout: 5))
        try checkLightPage(app, page + "-after-appearance")
    }

    @MainActor private func checkLightPage(_ app: XCUIApplication, _ name: String) throws {
        let shot = app.screenshot()
        let image = XCTAttachment(screenshot: shot)
        image.name = name
        image.lifetime = .keepAlways
        add(image)
        // The demo starts with a dark override. Switching back to daytime must restore the
        // light mode. The trailing strip reveals the stale screenshot even when controls agree.
        let source = try XCTUnwrap(shot.image.cgImage)
        let w = CGFloat(source.width), h = CGFloat(source.height)
        let strip = try XCTUnwrap(source.cropping(to: CGRect(x: w * 0.84, y: h * 0.2, width: w * 0.14, height: h * 0.6)))
        let sample = try XCTUnwrap(CGContext(data: nil, width: 16, height: 32, bitsPerComponent: 8, bytesPerRow: 16,
                                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        sample.draw(strip, in: CGRect(x: 0, y: 0, width: 16, height: 32))
        let pixels = try XCTUnwrap(sample.data).assumingMemoryBound(to: UInt8.self)
        let light = (0..<512).filter { pixels[$0] > 180 }
        XCTAssertGreaterThan(light.count, 256, "Old dark screen visible in " + name)
    }
}

extension XCUIElement {
    /// SwiftUI exposes both the full row and the thumb as switches. The label is not a tap target.
    @MainActor func tapAppearanceSwitch() {
        let thumb = switches.firstMatch
        if thumb.exists {
            thumb.tap()
        } else {
            coordinate(withNormalizedOffset: CGVector(dx: frame.width > 120 ? 0.9 : 0.5, dy: 0.5)).tap()
        }
    }
}

extension XCUIApplication {
    /// Opens Appearance from the Settings list on show; does nothing when its page is already up.
    @MainActor @discardableResult func inkBotOpenAppearance(timeout: TimeInterval = 20) -> Bool {
        let list = descendants(matching: .any).matching(identifier: "settings.appearance-list").firstMatch
        let row = buttons["settings.appearance-row"]
        let deadline = Date().addingTimeInterval(timeout)
        while !(list.exists || row.exists), Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if list.exists { return true }
        for _ in 0..<6 where !(row.exists && row.isHittable) { swipeDown() }
        guard row.exists else { return false }
        row.tap()
        return list.waitForExistence(timeout: 8)
    }

    /// A row or control of Appearance, scrolled into view on its page.
    @MainActor func inkBotAppearance(_ element: XCUIElement) -> XCUIElement {
        inkBotOpenAppearance()
        let list = descendants(matching: .any).matching(identifier: "settings.appearance-list").firstMatch
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            if element.exists, element.frame.midY < frame.midY { list.swipeDown() }
            else { list.swipeUp() }
        }
        return element
    }
}
