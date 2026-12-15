import XCTest

final class ProjectLinksUITests: MorePagesCase {
    @MainActor func testProjectLinksInFooter() throws {
        launchSignedIn([])
        tab("More")
        XCTAssertFalse(app.cells["more-row-discord-invite"].exists)
        let link = app.buttons["more.link.website"]
        for _ in 0..<12 where !link.isHittable { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(link.exists && link.isHittable)
        XCTAssertFalse(app.buttons["more.link.feedback"].exists)
        XCTAssertTrue(app.buttons["more.link.github"].exists)
        XCTAssertFalse(app.buttons["more.link.discord"].exists)
    }
}
