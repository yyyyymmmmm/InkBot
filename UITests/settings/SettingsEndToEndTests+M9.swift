// [settings] m9 "settings" stream end to end against the settings fixture (docs/spec/3x-settings.md):
// M9A the Haptics switch mutes the app's cues and is kept across a relaunch (§1), M9B Intro Splash (§7),
// M9C saving power while the app runs (§3). Run with
//   HQN_SETTINGS_PORTS="10060 10061 10062" HQN_E2E_ONLY="testM9A_…" scripts/e2e-settings.sh <SIM>

import XCTest

extension SettingsEndToEndTests {
    /// The DEBUG probe's count of cues that would have played (`-InkBotDebugHapticsProbe YES`).
    @MainActor func hapticCount(_ app: XCUIApplication) -> Int {
        let probe = app.descendants(matching: .any)["debug.haptics"]
        guard probe.waitForExistence(timeout: 5), let value = probe.value as? String,
              let count = value.split(separator: " ").first?.split(separator: "=").last.flatMap({ Int($0) }) else { return -1 }
        return count
    }

    @MainActor func m9ScrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
    }

    @MainActor func m9IsOn(_ toggle: XCUIElement) -> Bool { (toggle.value as? String) == "1" }

    /// Flips a switch and waits for it to say so.
    @MainActor func m9Flip(_ toggle: XCUIElement) {
        let before = m9IsOn(toggle)
        flip(toggle)
        _ = waitUntil(timeout: 3) { self.m9IsOn(toggle) != before }
    }

    // MARK: - M9A Haptics switch

    @MainActor func testM9A_HapticsSwitchMutesEveryCueAndIsKept() throws {
        let app = launchSignedIn(["-InkBotDebugHapticsProbe", "YES"])
        XCTAssertGreaterThanOrEqual(hapticCount(app), 0, "the probe is up")

        // On (default): opening a bot's chat gives its soft tap; a Settings switch of ours gives a selection tick.
        let ivy = app.cells["bot-row-ivy"]
        let start = hapticCount(app)
        ivy.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8), "the chat opens")
        XCTAssertTrue(waitUntil(timeout: 3) { self.hapticCount(app) > start }, "opening a chat plays a cue while Haptics is on")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(ivy.waitForExistence(timeout: 5))

        openNotifications(app)
        let haptics = app.switches["settings.haptics"]
        m9ScrollTo(haptics, in: app)
        XCTAssertTrue(appears(haptics, app, "m9a-haptics-row"), "Settings shows Haptics")
        XCTAssertTrue(m9IsOn(haptics), "on by default")
        XCTAssertTrue(app.navigationBars["Notifications & Sounds"].exists)
        shot(app, "m9-settings-haptics-on")

        m9Flip(haptics)
        XCTAssertFalse(m9IsOn(haptics), "turned off")
        shot(app, "m9-settings-haptics-off")
        let muted = hapticCount(app)
        // Toggle completion feedback twice so this check leaves the original setting intact.
        let cue = app.switches["settings.completion-sound"]
        for _ in 0..<4 where !(cue.exists && cue.isHittable) { app.swipeDown(velocity: .slow) }
        m9Flip(cue)
        m9Flip(cue)
        closeSettings(app)
        XCTAssertTrue(ivy.waitForExistence(timeout: 5))
        ivy.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(hapticCount(app), muted, "no cue anywhere while Haptics is off")

        // Kept across a relaunch (saved sign-in), and still silent.
        app.terminate()
        app.launchArguments = ["-InkBotDebugNoDrag", "YES", "-InkBotDebugHapticsProbe", "YES"] + appearanceArguments
        app.launch()
        if !ivy.waitForExistence(timeout: 20), app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(ivy.waitForExistence(timeout: 10), "signed in still")
        let relaunched = hapticCount(app)
        ivy.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(hapticCount(app), relaunched, "still silent after a relaunch")
        app.navigationBars.buttons.firstMatch.tap()
        openNotifications(app)
        m9ScrollTo(haptics, in: app)
        XCTAssertFalse(m9IsOn(haptics), "the switch is still off after a relaunch")

        // Back on: cues return.
        m9Flip(haptics)
        XCTAssertTrue(m9IsOn(haptics))
        closeSettings(app)
        let before = hapticCount(app)
        ivy.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitUntil(timeout: 3) { self.hapticCount(app) > before }, "cues play again")
    }

    // MARK: - M9B Intro Splash

    @MainActor func testM9B_EmptyChatShowsGreetingAfterUpgrade() throws {
        let app = launchSignedIn(["-hqn.introSplash", "NO"])
        let notes = app.cells["bot-row-notes"]
        m9ScrollTo(notes, in: app)
        XCTAssertTrue(appears(notes, app, "m9b-notes-row"), "Notes has never been talked to")
        let greeting = app.staticTexts["chat.intro.title"]
        let blank = app.descendants(matching: .any)["chat.intro.off"]

        notes.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8), "the chat opens")
        XCTAssertTrue(appears(greeting, app, "m9b-intro-on", timeout: 8), "on by default: the bot's face and greeting")
        XCTAssertTrue(greeting.label == "Where should we start?" || app.staticTexts["No messages yet. Say hello."].exists)
        XCTAssertFalse(blank.exists)
    }

    // MARK: - M9C Saving power while the app runs

    /// Low Power Mode cannot be switched in the Simulator: the DEBUG build flips its own reading on the Darwin
    /// notification `hqn.power.toggle` (the same one `xcrun simctl spawn <UDID> notifyutil -p hqn.power.toggle` posts).
    @MainActor func testM9C_SavingPowerStillsDecorationAndLetsItMoveAgain() throws {
        let app = launchSignedIn(["-InkBotDebugExposeStatus", "YES", "-InkBotDebugPowerSaving", "NO"])
        let power = app.descendants(matching: .any)["debug.power"]
        XCTAssertTrue(appears(power, app, "m9c-power", timeout: 8), "the probe is up")
        XCTAssertEqual(power.value as? String, "normal moving", "heads and skeletons may move")
        func toggle() {
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFNotificationName("hqn.power.toggle" as CFString), nil, nil, true)
        }
        toggle()
        XCTAssertTrue(waitUntil(timeout: 5) { (power.value as? String) == "saving still" }, "saving power holds them still: \(String(describing: power.value))")
        shot(app, "m9-power-saving-bots")
        // The app still works as before: a chat opens and Settings shows no switch for it (the web has none).
        app.cells["bot-row-ivy"].tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8))
        app.navigationBars.buttons.firstMatch.tap()
        toggle()
        XCTAssertTrue(waitUntil(timeout: 5) { (power.value as? String) == "normal moving" }, "and they move again when saving ends, without a relaunch")
        // Twenty flips in a burst settle in the state of the last one (stress I5).
        for _ in 0..<21 { toggle() }
        XCTAssertTrue(waitUntil(timeout: 5) { (power.value as? String) == "saving still" })
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(power.value as? String, "saving still")
        XCTAssertTrue(app.cells["bot-row-ivy"].isHittable, "the list is still live")
    }

    // MARK: - M9D Largest Attachment

    @MainActor func testM9D_LargestAttachmentStepsIsKeptAndReturnsToDefault() throws {
        let app = launchSignedIn()
        openPage(app, "chat", "attachments")
        let row = app.buttons["settings.attachment-limit"]
        m9ScrollTo(row, in: app)
        XCTAssertTrue(appears(row, app, "m9d-row"), "Settings › Chat shows Largest Attachment")
        XCTAssertTrue(row.label.contains("100 MB"), "100 MB by default: \(row.label)")
        shot(app, "m9-settings-largest-attachment-row")
        row.tap()
        let value = app.staticTexts["attachment-limit.value"]
        XCTAssertTrue(appears(value, app, "m9d-page"), "the page opens")
        XCTAssertEqual(value.label, "100 MB")
        XCTAssertFalse(app.buttons["attachment-limit.default"].exists, "no Use Default at the default")
        let down = app.buttons["attachment-limit.stepper-Decrement"], up = app.buttons["attachment-limit.stepper-Increment"]
        XCTAssertTrue(appears(down, app, "m9d-stepper", timeout: 3))
        XCTAssertFalse(up.isEnabled, "100 is the most")
        for _ in 0..<3 { down.tap() }
        XCTAssertTrue(waitUntil(timeout: 3) { value.label == "97 MB" }, "three steps down: \(value.label)")
        XCTAssertTrue(app.buttons["attachment-limit.default"].waitForExistence(timeout: 3), "Use Default shows once it is not 100")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'attaches or previews, in MB. Up to 100, which is the default.'")).firstMatch.exists, "the web's sentence")
        shot(app, "m9-largest-attachment-page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 3) { row.label.contains("97 MB") }, "the row follows: \(row.label)")

        app.terminate()
        app.launchArguments = ["-InkBotDebugNoDrag", "YES"] + appearanceArguments
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["More"].waitForExistence(timeout: 20))
        if !app.tabBars.buttons["More"].isHittable, app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        openPage(app, "chat", "attachments")
        m9ScrollTo(row, in: app)
        XCTAssertTrue(row.label.contains("97 MB"), "kept across a relaunch: \(row.label)")
        row.tap()
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        // Down to the floor: the stepper cannot go under 1.
        for _ in 0..<100 where down.isEnabled { down.tap() }
        XCTAssertTrue(waitUntil(timeout: 3) { value.label == "1 MB" }, "1 is the least: \(value.label)")
        XCTAssertFalse(down.isEnabled)
        app.buttons["attachment-limit.default"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { value.label == "100 MB" }, "Use Default returns to 100")
        XCTAssertTrue(waitUntil(timeout: 3) { !app.buttons["attachment-limit.default"].exists }, "and hides itself")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { row.exists && row.label.contains("100 MB") })
    }

    // MARK: - M9E File Browser

    @MainActor func testM9E_FileBrowserDoesNotDuplicateChatActionsAfterUpgrade() throws {
        let app = launchSignedIn(["-hqn.fileBrowser", "YES"])
        app.cells["bot-row-ivy"].tap()
        XCTAssertTrue(appears(app.buttons["chat.more"], app, "m9e-chat", timeout: 10))
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["chat.files"].exists)
    }

    // MARK: - M9F Default Project Folder

    /// New chats the fixture was asked to make, oldest first: [profile, cwd or "", cwd_explicit].
    @MainActor func m9Created() -> [[String]] {
        a.writes("session.create").map { [($0["profile"] as? String) ?? "", ($0["cwd"] as? String) ?? "", ($0["cwd_explicit"] as? Bool).map { $0 ? "true" : "false" } ?? ""] }
    }

    /// Sessions › compose; picks the bot when the chooser shows; waits for the chat's composer.
    @MainActor func m9NewSessionChat(_ app: XCUIApplication, bot: String = "ivy") {
        app.tabBars.buttons["Sessions"].tap()
        let compose = app.buttons["sessions.compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 10), "Sessions compose")
        compose.tap()
        // The New Chat sheet: the bot's pill, then No Project.
        let choice = app.buttons["new-chat-bot-\(bot)"]
        if choice.waitForExistence(timeout: 4) {
            choice.tap()
            app.buttons["new-chat-start"].tap()
        }
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 12), "the new chat opens")
        app.navigationBars.buttons.firstMatch.tap()
    }

    @MainActor func testM9F_DefaultProjectFolderIsCheckedKeptAndSentWithNewChats() throws {
        try a.control("/__settings/fs", ["missing": []])
        let app = launchSignedIn()
        // Nothing set: a new chat carries no folder, and no null keys.
        m9NewSessionChat(app)
        XCTAssertEqual(m9Created().last?[1], "", "no folder set: no cwd on session.create: \(m9Created())")
        XCTAssertEqual(m9Created().last?[2], "")

        openSection(app, "workspace")
        let sessions = app.buttons["settings.sessions"]
        scrollTo(sessions, app)
        sessions.tap()
        let value = app.staticTexts["sessions.default-folder"]
        XCTAssertTrue(appears(value, app, "m9f-row", timeout: 8), "Sessions shows Default Project Folder")
        XCTAssertEqual(value.label, "Not Set")
        value.tap()
        let field = app.textFields["sessions.default-folder.field"]
        XCTAssertTrue(appears(field, app, "m9f-page"), "the page opens")
        let save = app.buttons["sessions.default-folder.save"]
        XCTAssertFalse(save.isEnabled, "Save waits for a path")

        // A folder the gateway does not have: said so, nothing kept.
        field.tap(); field.typeText("/nope")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let problem = app.staticTexts["sessions.default-folder.problem"]
        XCTAssertTrue(appears(problem, app, "m9f-problem", timeout: 8))
        XCTAssertEqual(problem.label, "Couldn’t open the folder.")
        shot(app, "m9-default-folder-problem")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(value.label, "Not Set", "nothing stored")
        value.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.clearAndType("/Users/fixture/Projects/app")
        save.tap()
        XCTAssertTrue(waitUntil(timeout: 8) { value.exists && value.label == "/Users/fixture/Projects/app" }, "the row shows the folder: \(value.label)")
        shot(app, "m9-default-folder-set")
        closeSettings(app)

        // New chats carry it.
        m9NewSessionChat(app)
        XCTAssertEqual(m9Created().last?[1], "/Users/fixture/Projects/app", "\(m9Created())")
        XCTAssertEqual(m9Created().last?[2], "true")

        // The folder vanishes: the chat still starts, without it.
        try a.control("/__settings/fs", ["missing": ["/Users/fixture/Projects/app"]])
        let before = m9Created().count
        m9NewSessionChat(app)
        XCTAssertEqual(m9Created().count, before + 2, "the refused try with the folder, then the retry: \(m9Created())")
        XCTAssertEqual(m9Created().dropLast().last?[1], "/Users/fixture/Projects/app")
        XCTAssertEqual(m9Created().last?[1], "", "retried without the folder")
        try a.control("/__settings/fs", ["missing": []])

        // Kept across a relaunch; Clear removes it.
        app.terminate()
        app.launchArguments = ["-InkBotDebugNoDrag", "YES"] + appearanceArguments
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["More"].waitForExistence(timeout: 20))
        openSection(app, "workspace")
        scrollTo(sessions, app)
        sessions.tap()
        XCTAssertTrue(value.waitForExistence(timeout: 8))
        XCTAssertEqual(value.label, "/Users/fixture/Projects/app", "kept across a relaunch")
        value.tap()
        let clear = app.buttons["sessions.default-folder.clear"]
        XCTAssertTrue(appears(clear, app, "m9f-clear"))
        clear.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { value.label == "Not Set" })
    }
}
