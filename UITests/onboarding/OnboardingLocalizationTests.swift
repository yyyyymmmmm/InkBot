import XCTest

final class OnboardingLocalizationTests: XCTestCase {
    @MainActor private func launch(chinese: Bool = true) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDebugResetAccounts", "YES", "-InkBotDebugWelcome", "YES",
                               "-AppleLanguages", chinese ? "(zh-Hans)" : "(en)",
                               "-AppleLocale", chinese ? "zh_CN" : "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["onboarding.welcome.start"].waitForExistence(timeout: 25))
        return app
    }

    @MainActor private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testSimplifiedChineseFirstRun() {
        let app = launch()
        let start = app.buttons["onboarding.welcome.start"]
        XCTAssertEqual(start.label, "开始使用")
        capture("Welcome")
        XCTAssertFalse(app.buttons["onboarding.welcome.demo"].exists)
        start.tap()
        let address = app.textFields["sign-in-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 6))
        XCTAssertEqual(address.label, "服务器地址")
        XCTAssertFalse(app.buttons["sign-in-continue"].isEnabled)
        XCTAssertFalse(app.buttons["sign-in-nous"].exists)
        capture("Connect")
        app.buttons["sign-in-help"].tap()
        XCTAssertTrue(app.staticTexts["onboarding.start"].waitForExistence(timeout: 6))
        capture("Guide")
        app.buttons["onboarding.start.connect"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 6))
    }

    @MainActor func testAccessAndWelcomeSwipeBack() {
        let app = launch()
        let start = app.buttons["onboarding.welcome.start"]
        start.tap()
        let address = app.textFields["sign-in-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 6))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.43))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.43))
        edge.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 6))
        let advanced = app.descendants(matching: .any)["sign-in-advanced"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 4))
        advanced.tap()
        address.tap()
        address.typeText("localhost")
        let access = app.buttons["sign-in-access-open"]
        if !access.isHittable { app.swipeUp() }
        access.tap()
        let token = app.textFields["sign-in-access-id"].firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 6))
        capture("Cloudflare")
        token.tap()
        token.typeText("sample")
        edge.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertTrue(token.waitForNonExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "localhost")
        access.tap()
        XCTAssertTrue(token.waitForExistence(timeout: 6))
        XCTAssertNotEqual(token.value as? String, "sample")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(token.waitForNonExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "localhost")
    }

    @MainActor func testPairingGuide() {
        let app = launch()
        app.buttons["onboarding.welcome.guide"].tap()
        let topic = app.descendants(matching: .any)["guide.openclaw"].firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 6))
        topic.tap()
        app.swipeUp()
        capture("Pairing")
        let enter = app.buttons["输入设备配对码"]
        XCTAssertTrue(enter.waitForExistence(timeout: 5))
        enter.tap()
        XCTAssertTrue(app.staticTexts["sign-in-heading"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["sign-in-heading"].label, "连接智能体")
        capture("Code")
    }

    @MainActor func testBackAndSwitchEngine() {
        let app = launch()
        let start = app.buttons["onboarding.welcome.start"]
        start.tap()
        let openClaw = app.buttons["OpenClaw"].firstMatch
        XCTAssertTrue(openClaw.waitForExistence(timeout: 6))
        openClaw.tap()
        XCTAssertTrue(app.buttons["sign-in-openclaw-scan-qr"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["sign-in-openclaw-paste-toggle"].exists)
        XCTAssertTrue(app.buttons["sign-in-nearby"].exists)
        app.buttons["Hermes"].firstMatch.tap()
        XCTAssertTrue(app.textFields["sign-in-address"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(start.waitForExistence(timeout: 6))
    }

    @MainActor func testEnglishWelcome() {
        let app = launch(chinese: false)
        XCTAssertEqual(app.buttons["onboarding.welcome.start"].label, "Get Started")
        app.buttons["onboarding.welcome.start"].tap()
        let field = app.textFields["sign-in-address"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("invalid")
        app.buttons["sign-in-continue"].tap()
        XCTAssertTrue(app.staticTexts["Enter a server address or paste the complete device setup code."].waitForExistence(timeout: 6))
        capture("Validation")
    }
}
