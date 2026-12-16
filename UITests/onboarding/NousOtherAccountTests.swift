// [nous-different-account] Use Another Nous Account in the account menu (tester 2026-11-02: "I signed
// into the wrong nous account in app and I can't seem to clear cookies to sign into the right one"). The demo sign-in
// screen (fake driver, no gateway): an address with "nous" offers Nous only, and "notowner" is turned away.
// TEST_RUNNER_HQN_SHOTS=<dir> keeps the screenshots.

import XCTest

final class NousOtherAccountTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    @MainActor override func tearDown() async throws { a11yQuit() }

    @MainActor func testN1_accountMenuKeepsSwitchingAvailableAfterRefusal() {
        for dark in [false, true] {
            let app = a11yLaunch(["-InkBotDemoSignIn", "-InkBotDemoAddress", "notowner-nous.example"], dark: dark)
            let check = app.buttons["sign-in-continue"]
            if check.waitForExistence(timeout: 3) { check.tap() }
            let nous = app.buttons["sign-in-nous"]
            XCTAssertTrue(nous.waitForExistence(timeout: 10))
            let menu = app.buttons["sign-in-account-menu"]
            XCTAssertTrue(menu.exists)
            XCTAssertFalse(app.buttons["sign-in-nous-other"].exists)
            a11yShot(app, "nous-other-account-\(dark ? "dark" : "light")")

            nous.tap()
            let refusal = app.descendants(matching: .any)["sign-in-error"]
            XCTAssertTrue(refusal.waitForExistence(timeout: 10), "the fake gateway turns the account away")
            XCTAssertTrue(refusal.label.contains("Use Another Nous Account") || refusal.label.contains("使用其他 Nous 账户"), "the words name the link: \(refusal.label)")
            XCTAssertTrue(menu.isHittable)
            menu.tap()
            let other = app.buttons.matching(NSPredicate(format: "label IN %@", ["Use Another Nous Account", "使用其他 Nous 账户"])).firstMatch
            XCTAssertTrue(other.waitForExistence(timeout: 4))
            a11yShot(app, "nous-other-account-refused-\(dark ? "dark" : "light")")
            a11yQuit(app)
        }
    }
}
