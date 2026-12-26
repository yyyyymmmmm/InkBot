// [main-e2e] Tabs are found by their item's id ("tab-more"): the system bar's button, or the Desktop Look's own bar's.
// A tab put in while the system bar is on screen (Kanban Tab › Off makes tab 3 Artifacts; a gateway switch makes the
// tabs again) shows there without its item's id (iOS 26; setting the id again doesn't reach the button), so there it is
// found by its label.

import UIKit
import XCTest

extension XCUIApplication {
    @MainActor func tabButton(id: String, label: String) -> XCUIElement {
        let byID = buttons[id].firstMatch
        if !byID.waitForExistence(timeout: 2), tabBars.buttons[label].exists { return tabBars.buttons[label].firstMatch }
        return byID
    }

    /// Resolve an entry from an open drawer, even when the user has unpinned a tool.
    @MainActor func drawerDestination(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let key = "inkbot.drawer." + id
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if id == "settings" || (phone && id == "usage") {
            let button = buttons[key].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), file: file, line: line)
            return button
        }
        let row = cells[key].firstMatch
        if phone {
            let tools = cells["inkbot.drawer.tools"].firstMatch
            XCTAssertTrue(tools.waitForExistence(timeout: 5), file: file, line: line)
            if row.exists && row.isHittable { return row }
            tools.tap()
            let action = buttons["inkbot.tools.search"].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 5), file: file, line: line)
            action.tap()
            let field = searchFields["inkbot.tools.search.field"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
            field.tap()
            field.typeText(id)
            let result = cells["inkbot.tools." + id].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 8), file: file, line: line)
            return result
        }
        let search = textFields["inkbot.drawer.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), file: file, line: line)
        search.tap()
        search.typeText(id)
        XCTAssertTrue(row.waitForExistence(timeout: 8), file: file, line: line)
        return row
    }
}
