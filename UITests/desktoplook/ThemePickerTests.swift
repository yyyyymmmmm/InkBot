import XCTest

/// Run against the built-in demo so switching between layouts never needs credentials.
final class ThemePickerTests: XCTestCase {
    @MainActor private func open(look: Bool = false, scale: Int = 100,
                                 reset: Bool = true, appearance: Bool = false, reduced: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-InkBotDemoLists", "-InkBotDemoStill", "YES",
            "-InkBotDebugDesktopLook", look ? "YES" : "NO", "-InkBotDebugUIScale", String(scale)
        ]
        if reduced { app.launchArguments += ["-InkBotA11yReduceMotion", "YES"] }
        if reset { app.launchArguments += ["-InkBotDebugResetTheme", "YES"] }
        app.launchArguments += appearance
            ? ["-InkBotDebugOpenSettings", "YES", "-InkBotDebugOpenAppearance", "YES"]
            : ["-InkBotDebugOpenTheme", "YES"]
        app.launch()
        return app
    }

    @MainActor private func choose(_ mode: String, in app: XCUIApplication) {
        let automatic = app.switches["settings.appearance"].firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 12))
        let option = app.buttons["settings.appearance." + mode].firstMatch
        if !option.exists { automatic.tapAppearanceSwitch() }
        XCTAssertTrue(option.waitForExistence(timeout: 4))
        option.tap()
        XCTAssertTrue(option.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    @MainActor func testDayAndNightFollowTheDeviceAcrossLayouts() {
        continueAfterFailure = false
        let hermes = open()
        choose("dark", in: hermes)
        hermes.terminate()

        let desktop = open(look: true, reset: false)
        XCTAssertTrue(desktop.buttons["settings.appearance.dark"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 12))
        choose("light", in: desktop)
        desktop.terminate()

        let again = open(reset: false)
        XCTAssertTrue(again.buttons["settings.appearance.light"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 12))
        again.switches["settings.appearance"].firstMatch.tapAppearanceSwitch()
        XCTAssertTrue(again.buttons["settings.appearance.light"].firstMatch.waitForNonExistence(timeout: 4))
    }

    @MainActor func testModePickerAtLargeScale() {
        continueAfterFailure = false
        let app = open(scale: 150, appearance: true)
        choose("dark", in: app)
        XCTAssertTrue(app.buttons["settings.appearance.light"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["settings.theme-row"].exists)
        choose("light", in: app)
    }

    @MainActor func testGalleryBrowsingAtLargeScale() {
        continueAfterFailure = false
        let app = open(scale: 150, appearance: true, reduced: true)
        let row = app.buttons["settings.palette-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        app.inkBotAppearance(row).tap()
        let grid = app.scrollViews["themes.grid"].firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        grid.swipeLeft()
        XCTAssertTrue(app.buttons["themes.butter-hatch"].firstMatch.waitForExistence(timeout: 5))
        // Browsing another category does not change the current theme. Previous still wraps from the default.
        app.buttons["themes.previous"].firstMatch.tap()
        let last = app.buttons["themes.bisque-drip"].firstMatch
        XCTAssertTrue(last.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "gallery-large-scale"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["themes.next"].firstMatch.tap()
        XCTAssertTrue(app.buttons["themes.default"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    @MainActor func testThemeGallery() {
        continueAfterFailure = false
        func gallery(_ app: XCUIApplication) {
            let row = app.buttons["settings.palette-row"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 12))
            app.inkBotAppearance(row).tap()
            XCTAssertTrue(app.buttons["themes.mode"].firstMatch.waitForExistence(timeout: 5))
        }
        func selected(_ id: String, in app: XCUIApplication) {
            let button = app.buttons["themes." + id].firstMatch
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 5), id)
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), id)
        }
        func select(_ id: String, in app: XCUIApplication) {
            let button = app.buttons["themes." + id].firstMatch
            let grid = app.scrollViews["themes.grid"].firstMatch
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            for _ in 0..<3 {
                if button.exists && button.isHittable { break }
                if id == "default" || (button.exists && button.frame.midY < grid.frame.midY) {
                    grid.swipeDown(velocity: .slow)
                } else {
                    grid.swipeUp(velocity: .slow)
                }
            }
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), id)
            button.tap()
            selected(id, in: app)
        }
        let app = open(appearance: true)
        choose("light", in: app)
        gallery(app)
        selected("default", in: app)
        app.buttons["themes.next"].firstMatch.tap()
        selected("native", in: app)
        app.buttons["themes.previous"].firstMatch.tap()
        selected("default", in: app)

        let tabs = app.segmentedControls["themes.categories"].firstMatch.buttons
        for (index, id) in ["iris-keepsake", "butter-hatch", "stompbox-gig"].enumerated() {
            if index > 0 { tabs.element(boundBy: index).tap() }
            select(id, in: app)
            if index > 0 { XCTAssertFalse(app.buttons["themes.default"].firstMatch.exists) }
            if id == "butter-hatch" {
                // The preview traverses the whole collection, including category boundaries.
                let preview = app.descendants(matching: .any).matching(identifier: "themes.preview").firstMatch
                XCTAssertTrue(preview.waitForExistence(timeout: 5))
                preview.swipeRight()
                selected("bilge-cutaway", in: app)
                preview.swipeLeft()
                selected(id, in: app)
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = id
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.buttons["themes.mode"].firstMatch.tap()
        selected("stompbox-gig", in: app)
        app.terminate()
        let again = open(reset: false, appearance: true)
        XCTAssertTrue(again.buttons["settings.appearance.dark"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 12))
        gallery(again)
        selected("stompbox-gig", in: again)
        again.segmentedControls["themes.categories"].firstMatch.buttons.element(boundBy: 0).tap()
        select("default", in: again)
        again.buttons["themes.mode"].firstMatch.tap()
    }
}
