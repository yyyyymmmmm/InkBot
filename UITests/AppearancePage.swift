import XCTest

extension XCUIApplication {
    /// Opens Appearance from the Settings list on show; does nothing when its page is already up.
    @MainActor @discardableResult func hqOpenAppearance(timeout: TimeInterval = 20) -> Bool {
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
    @MainActor func hqAppearance(_ element: XCUIElement) -> XCUIElement {
        hqOpenAppearance()
        let list = descendants(matching: .any).matching(identifier: "settings.appearance-list").firstMatch
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            if element.exists, element.frame.midY < frame.midY { list.swipeDown() }
            else { list.swipeUp() }
        }
        return element
    }
}
