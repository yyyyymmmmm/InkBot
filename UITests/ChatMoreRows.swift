import XCTest

extension XCUIApplication {
    /// Any ⋯ row (`chat.more.<id>`): shows once the ⋯ menu is open.
    var anyChatMoreRow: XCUIElement {
        buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.more.'")).firstMatch
    }

    /// A ⋯ row on screen now, to scroll the menu by (at the largest text sizes some rows sit outside its frame).
    var visibleChatMoreRow: XCUIElement {
        let rows = buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.more.'")).allElementsBoundByIndex
        return rows.first { $0.isHittable } ?? anyChatMoreRow
    }

    /// Phone chat actions live directly in ⋯. Larger layouts retain their information sheet.
    @MainActor func chatMoreRow(_ id: String, timeout: TimeInterval = 4) -> XCUIElement {
        let row = descendants(matching: .any).matching(identifier: "chat.more.\(id)").firstMatch
        if UIDevice.current.userInterfaceIdiom == .phone, buttons["inkbot.chat.title"].firstMatch.exists {
            _ = row.waitForExistence(timeout: timeout)
            return row
        }
        if ["info", "files", "changes", "export", "unread", "usage", "prices", "prompts"].contains(id),
           !tables["info.list"].exists {
            if anyChatMoreRow.exists {
                coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.75)).tap()
                _ = anyChatMoreRow.waitForNonExistence(timeout: timeout)
            }
            let compact = buttons[UIDevice.current.userInterfaceIdiom == .phone ? "inkbot.chat.title" : "inkbot.identity"].firstMatch
            let title = compact.exists ? compact : descendants(matching: .any)["chat.title"].firstMatch
            title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
            let info = descendants(matching: .any)["chat.title.info"].firstMatch
            if id == "info" { return info }
            if info.waitForExistence(timeout: timeout) { info.tap() }
        }
        _ = row.waitForExistence(timeout: timeout)
        return row
    }
}
