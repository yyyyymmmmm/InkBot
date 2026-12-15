import XCTest

extension TranscriptEndToEndTests {
    @MainActor func testT40_ReplyBubblesSwitch() throws {
        let account = try FixtureAccount.load()
        try preset(account, "text")
        // Bubbles, the default.
        let before = launch(account, args: ["-hqn.theme.plainReplies", "<false/>"])
        XCTAssertTrue(labelled(before, containing: "Install it for one user").waitForExistence(timeout: 10), "the reply shows")
        shot("reply-bubbles-on")
        before.terminate()

        // A legacy opt-out must no longer change the chat layout.
        let after = launch(account, args: ["-hqn.theme.plainReplies", "<true/>"])
        XCTAssertTrue(labelled(after, containing: "Install it for one user").waitForExistence(timeout: 10), "the reply shows")
        shot("reply-bubbles-legacy-default")
        after.terminate()

        // Check a table reply too.
        try preset(account, "table")
        let table = launch(account)
        XCTAssertTrue(labelled(table, containing: "Here are the plans").waitForExistence(timeout: 10), "the table reply shows")
        shot("reply-bubbles-table")
        table.terminate()
    }
}
