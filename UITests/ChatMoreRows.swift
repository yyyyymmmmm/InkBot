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

    /// Chat Info contains the workspace and billing actions. Call with the chat menu open.
    @MainActor func chatMoreRow(_ id: String, timeout: TimeInterval = 4) -> XCUIElement {
        let row = descendants(matching: .any).matching(identifier: "chat.more.\(id)").firstMatch
        if ["info", "files", "changes", "export", "unread", "usage", "prices", "prompts"].contains(id),
           !tables["info.list"].exists {
            if anyChatMoreRow.exists {
                coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.75)).tap()
                _ = anyChatMoreRow.waitForNonExistence(timeout: timeout)
            }
            let identity = buttons["inkbot.identity"].firstMatch
            let title = identity.exists ? identity : descendants(matching: .any)["chat.title"].firstMatch
            title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
            let info = descendants(matching: .any)["chat.title.info"].firstMatch
            if id == "info" { return info }
            if info.waitForExistence(timeout: timeout) { info.tap() }
        }
        _ = row.waitForExistence(timeout: timeout)
        return row
    }
}
