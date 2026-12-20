// Notifications end to end against the push fixture (scripts/e2e-push.sh starts scripts/fixtures/push-gateway.py and
// passes TEST_RUNNER_HQN_UI_CREDENTIALS + TEST_RUNNER_HQN_UI_PUSH=1; without them every test here skips). Deliveries go
// through `xcrun simctl push` (the fixture runs it), which never runs the notification extension: alerts here are
// unsealed, as a plugin sends them to a device without a seal key. All values are invented.

import XCTest

final class PushEndToEndTests: XCTestCase {
    var account: FixtureAccount!
    var app: XCUIApplication!
    @MainActor var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["HQN_UI_PUSH"] == "1" else {
            throw XCTSkip("Run with scripts/e2e-push.sh (the push fixture).")
        }
        account = try FixtureAccount.load()
        try account.control("/__fixture/push/reset", [:])
    }

    // MARK: 1. Setup offer → Settings › Notifications → permission → registration → previews / off / on

    @MainActor func test1_SetupOfferSettingsAndRegistration() throws {
        try account.control("/__fixture/push", ["plugin": "missing"])
        launch()
        // At launch a gateway without the plugin is offered setup by its main bot, in the update sheet.
        let offer = updateSheetAsks()
        XCTAssertTrue(offer.exists, "the setup offer shows once the roster is in")
        XCTAssertTrue(headline().hasPrefix("Set Up the Add-on"), headline())
        XCTAssertEqual(offer.label, "Set Up")
        attach("setup-offer")
        offer.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 10), "the main bot's chat opens")
        XCTAssertTrue(chatShows("notification add-on on this Hermes").waitForExistence(timeout: 10),
                      "the manager wasn't there to use: the whole install goes to the bot")
        XCTAssertTrue(app.staticTexts["addon-update.detail.install"].waitForExistence(timeout: 5), "the sheet says the bot installs it")
        attach("setup-request-typed")
        closeUpdateSheet()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openNotificationSettings()
        XCTAssertTrue(app.switches["notifications.enabled"].exists)
        for kind in ["approval", "input", "turnDone", "turnError", "backgroundDone", "credits"] {
            XCTAssertTrue(app.switches["notifications.kind.\(kind)"].exists, "the \(kind) switch")
        }
        XCTAssertFalse(app.switches["notifications.kind.plugin"].exists, "Plugin Notifications stays hidden until it's wired (d30bdce)")
        XCTAssertTrue(waitUntil(timeout: 10) { self.pushRowLabel().contains("Add-on Needed") }, "the gateway lacks the add-on: \(pushRowLabel())")
        XCTAssertTrue(app.buttons["notifications.ask-bot"].exists, "with Ask Hermes to Install It")
        attach("settings-addon-needed")

        // The bot installed it: Send Test Notification asks iOS, then the device registers with the plugin.
        try account.control("/__fixture/push", ["plugin": "ready"])
        let list = app.collectionViews["notifications.list"]
        for _ in 0..<4 where !app.buttons["notifications.test"].isHittable { list.swipeUp() }
        app.buttons["notifications.test"].tap()
        allowNotifications()
        XCTAssertTrue(waitUntil(timeout: 20) { (self.devices().first?["sealKeyBytes"] as? Int) == 32 }, "registered with a seal key: \(devices())")
        let device = try XCTUnwrap(devices().first)
        XCTAssertEqual(device["environment"] as? String, "sandbox")
        XCTAssertEqual(device["profile"] as? String, "*")
        XCTAssertEqual(device["previews"] as? Bool, true)
        // "outside": Outside Chats alerts, asked for only while Sessions › Show › Outside Chats is on (off here).
        XCTAssertEqual(device["kinds"] as? [String: Bool], ["turnDone": true, "approval": true, "outside": false])
        XCTAssertEqual((device["account"] as? String)?.count, 64, "the opaque account tag")
        list.swipeDown(); list.swipeDown()
        XCTAssertTrue(waitUntil(timeout: 10) { self.pushRowLabel().contains("On") }, "the page says alerts come while closed: \(pushRowLabel())")
        attach("settings-registered")

        // Show Previews off: the plugin is told (it then sends only who).
        tapSwitch("notifications.previews")
        XCTAssertTrue(waitUntil(timeout: 10) { (self.devices().first?["previews"] as? Bool) == false }, "previews off reaches the plugin")
        // Response Ready off: that kind is off at the plugin.
        tapSwitch("notifications.kind.turnDone")
        XCTAssertTrue(waitUntil(timeout: 10) { ((self.devices().first?["kinds"] as? [String: Bool]) ?? [:])["turnDone"] == false })
        // Enable Notifications off: the device leaves the plugin; on again: back.
        tapSwitch("notifications.enabled")
        XCTAssertTrue(waitUntil(timeout: 10) { self.devices().isEmpty && !self.removed().isEmpty }, "off removes the device")
        tapSwitch("notifications.enabled")
        XCTAssertTrue(waitUntil(timeout: 10) { !self.devices().isEmpty }, "on registers again")
        attach("settings-final")   // (the next launch resets the switches: -InkBotDebugResetNotificationPrefs)
    }

    // MARK: 2. Another chat's reply while the app is open: the peek, Back's count, tap opens it

    @MainActor func test2_ReplyPeekBackCountAndTapOpens() throws {
        try account.control("/__fixture/push", ["plugin": "missing"])   // local alerts (no push delivers replies)
        try account.control("/__fixture/plan", ["plans": [["replyDelay": 60]]])
        launch()
        dismissSetupOffer()
        openBot("ivy")
        send("Fixture question for Ivy")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openBot("default")
        try account.control("/__fixture/finish", ["profile": "ivy", "text": "Ivy's fixture reply is ready."])
        let peek = app.descendants(matching: .any)["reply-peek"]
        XCTAssertTrue(peek.waitForExistence(timeout: 15), "another chat's reply drops in as the peek")
        XCTAssertTrue(peek.label.contains("Ivy replied"), "it names Ivy: \(peek.label)")
        XCTAssertTrue(peek.label.contains("fixture reply"), "and the reply's first words: \(peek.label)")
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(waitUntil(timeout: 10) { back.label == "Back, Unread 1" }, "Back identifies the unread count: \(back.label)")
        attach("reply-peek")
        peek.tap()
        XCTAssertTrue(waitUntil(timeout: 10) { self.chatTitle().contains("Ivy") }, "a tap opens Ivy's chat: \(chatTitle())")
        attach("peek-opened-chat")
    }

    // MARK: 3. A pushed reply's tap opens its chat, warm and cold

    @MainActor func test3_PushTapOpensChatWarmAndCold() throws {
        try account.control("/__fixture/push", ["plugin": "ready"])
        launch()
        dismissSetupOffer()
        ensurePermission()
        // Warm: the app is in the background.
        goHome()
        try account.control("/__fixture/push/deliver", ["kind": "turnDone", "profile": "ivy", "text": "Warm fixture reply."])
        tapBanner(containing: "Warm fixture reply")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 15) { self.chatTitle().contains("Ivy") }, "the tap opens Ivy's chat (warm): \(chatTitle())")
        attach("push-tap-warm")
        // Cold: the app isn't running.
        app.terminate()
        try account.control("/__fixture/push/deliver", ["kind": "turnDone", "profile": "ivy", "text": "Cold fixture reply."])
        tapBanner(containing: "Cold fixture reply")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        XCTAssertTrue(waitUntil(timeout: 25) { self.chatTitle().contains("Ivy") }, "the tap opens Ivy's chat (cold launch): \(chatTitle())")
        attach("push-tap-cold")
    }

    // MARK: 3b. A reply read in the app, here or on another device, leaves Notification Center (issue 784)

    @MainActor func test3b_ReadInTheAppClearsItsAlert() throws {
        // Sam, not Ivy: the public stand-in (windows/ci/fixtures, HQN_REF) has only the default bot and Sam. The default
        // bot's alert is never read: it shows Notification Center really opened every time Sam's alert is looked for.
        try account.control("/__fixture/push", ["plugin": "ready"])
        launch()
        dismissSetupOffer()
        ensurePermission()
        goHome()
        try deliverReply("default", "Control fixture reply.")
        // Opened from the list: the chat comes on screen and its alert goes.
        try deliverReply("sam", "Listed fixture reply.")
        XCTAssertTrue(notificationCenterShows("Listed fixture reply"), "it waits in Notification Center")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        openBot("sam")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        goHome()
        XCTAssertFalse(notificationCenterShows("Listed fixture reply"), "opening the chat from the list cleared its alert")
        // Already on screen: the app comes back to the same chat, which is read, so its alert goes too.
        try deliverReply("sam", "Waiting fixture reply.")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { self.chatTitle().contains("Sam") }, "back in Sam's chat: \(chatTitle())")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        goHome()
        XCTAssertFalse(notificationCenterShows("Waiting fixture reply"), "coming back to the chat on screen cleared its alert")
        // Read on another device: the add-on's silent "read" push clears it here. A simulator delivers a silent push only
        // with words on it, and to the app in front (as Device Access's wake-up), so it arrives on the Bots list: no chat
        // on screen there, so nothing else clears Sam's alerts (checked first).
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { self.chatTitle().contains("Sam") }, "back in Sam's chat: \(chatTitle())")
        let listed = { self.app.cells["bot-row-sam"].exists || self.app.cells["bot-tile-sam"].exists }
        for _ in 0..<3 where !listed() {
            let back = app.navigationBars.buttons["BackButton"]
            if back.waitForExistence(timeout: 5) { back.tap() }
            _ = waitUntil(timeout: 4, listed)
        }
        XCTAssertTrue(listed(), "back on the Bots list")
        goHome()
        try deliverReply("sam", "Elsewhere fixture reply.")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        goHome()
        XCTAssertTrue(notificationCenterShows("Elsewhere fixture reply"), "coming back to the list leaves it")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        try account.control("/__fixture/push/deliver", ["kind": "read", "profile": "sam"])
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        goHome()
        XCTAssertFalse(notificationCenterShows("Elsewhere fixture reply"), "read on another device, its alert left this one")
        attach("notification-center-after-read")
    }

    /// A reply alert for `profile`'s chat, delivered while the app is in the background (its banner shows, then goes).
    @MainActor private func deliverReply(_ profile: String, _ text: String) throws {
        try account.control("/__fixture/push/deliver", ["kind": "turnDone", "profile": profile, "text": text])
        let shown = banner(containing: String(text.dropLast()))
        XCTAssertTrue(shown.waitForExistence(timeout: 15), "the alert arrives: \(text)")
        XCTAssertTrue(waitUntil(timeout: 10) { !shown.exists }, "its banner goes")
    }

    // MARK: 4. Approve once from a pushed approval, without opening the app

    @MainActor func test4_ApproveOnceFromTheAlert() throws {
        try account.control("/__fixture/push", ["plugin": "ready"])
        launch()
        dismissSetupOffer()
        ensurePermission()
        XCTAssertTrue(waitUntil(timeout: 20) { !self.devices().isEmpty }, "registered (the alert's account tag is this device's)")
        goHome()
        // A new request id each run: the app remembers answered ids (the first tap wins, across launches too).
        let request = "req_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        try account.control("/__fixture/push/deliver", ["kind": "approval", "profile": "ivy", "request": request, "text": "npm run deploy"])
        let banner = banner(containing: "npm run deploy")
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "the approval alert shows")
        banner.press(forDuration: 1.2)
        let approve = springboard.buttons["Approve Once"]
        XCTAssertTrue(approve.waitForExistence(timeout: 5), "with Approve Once and Deny")
        XCTAssertTrue(springboard.buttons["Deny"].exists)
        attach("approval-actions")
        approve.tap()
        XCTAssertTrue(waitUntil(timeout: 25) { self.approvals().contains { $0["request"] as? String == request && $0["choice"] as? String == "once" } },
                      "Approve once reached the plugin with its token: \(approvals())")
        XCTAssertEqual(approvals().count, 1, "sent once")
    }

    // MARK: Helpers

    // MARK: 5. The app installs the plugin itself (plugins.manage); the bot only restarts, and a Hermes too old says so

    @MainActor func test5_SetupInstallsThroughThePluginManager() throws {
        // A Hermes without a plugin manager: an honest "Update Hermes First", and nothing is sent to the bot.
        try account.control("/__fixture/push", ["plugin": "missing", "manager": "none"])
        launch()
        let offer = updateSheetAsks()
        XCTAssertTrue(offer.exists, "the setup offer shows")
        offer.tap()
        XCTAssertTrue(waitUntil(timeout: 15) { self.headline() == "Update Hermes First" }, "a Hermes too old for plugins is told plainly: \(headline())")
        attach("setup-too-old")
        closeUpdateSheet()
        XCTAssertFalse(app.textViews["composer.text"].exists, "no chat opened: nothing goes to the bot")
        app.terminate()

        // The manager installs it and needs the web server restarted: the bot is asked for the restart alone.
        try account.control("/__fixture/push/reset", [:])
        try account.control("/__fixture/push", ["plugin": "missing", "manager": "restart"])
        launch()
        updateSheetAsks().tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 30), "the main bot's chat opens for the restart")
        // [setup-browser] A first setup puts Watch Browser's add-on in too, so the one restart loads both.
        XCTAssertTrue(chatShows("Restart Hermes so the").waitForExistence(timeout: 10), "only the restart is asked")
        // (The full install request may still be in this chat from test1: the stand-in gateway keeps its messages, so
        // "only the restart" is the restart title above plus the manager's install below.)
        let install = ((state()["manage"] as? [[String: Any]]) ?? []).first { ($0["action"] as? String) == "install" }
        XCTAssertEqual(install?["identifier"] as? String, "mrcharlesiv/hermes-hq-plugins/inkbot-bridge")
        XCTAssertEqual(install?["enable"] as? Bool, true)
        XCTAssertTrue(waitUntil(timeout: 10) { self.headline() == "Restarting Hermes…" }, "the sheet stays over the chat: \(headline())")
        attach("setup-restart-asked")

        // [addon-progress] Hidden while it waits, a tap on Settings' row brings the same sheet back (it used to buzz
        // and do nothing), and the restart is seen within seconds.
        closeUpdateSheet()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // out of the chat, where the tabs show
        let more = app.tabBars.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let settingsRow = app.cells["more-row-settings"]
        XCTAssertTrue(settingsRow.waitForExistence(timeout: 5))
        settingsRow.tap()
        let row = app.buttons["settings.addon-update"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the row shows the update under way")
        XCTAssertTrue(row.label.contains("Updating Add-on"), row.label)
        attach("setup-restart-row")
        row.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { self.headline() == "Restarting Hermes…" }, "the second tap shows the sheet again: \(headline())")
        attach("setup-restart-second-tap")
        try account.control("/__fixture/push", ["plugin": "ready"])   // Hermes is back with the add-on
        XCTAssertTrue(waitUntil(timeout: 15) { self.headline().hasSuffix("Is On") || self.headline().hasSuffix("Are On") || self.headline() == "Add-on Set Up" },
                      "the restart is seen: \(headline())")
        attach("setup-restart-done")
        app.terminate()

        // The routes come up at once: no bot at all, straight to iOS's permission. An update, as a first setup brings
        // Watch Browser's add-on too, whose hooks always need the restart ([setup-browser]).
        try account.control("/__fixture/push/reset", [:])
        try account.control("/__fixture/push", ["plugin": "outdated", "manager": "reload"])
        launch()
        updateSheetAsks().tap()
        allowNotifications()
        XCTAssertTrue(waitUntil(timeout: 20) { !self.devices().isEmpty }, "registered without the bot: \(state())")
        XCTAssertFalse(app.textViews["composer.text"].exists, "no chat opened: nothing asked of the bot")
    }

    // MARK: 6. [addon-reminder] Not Now once: no alert at the next launch, a quiet reminder until it's updated

    // MARK: 5c. [manual-restart] "I'll Restart Hermes Myself": the app installs, no chat opens, and the owner's restart finishes it

    @MainActor func test5c_OwnerRestartsHermesThemselves() throws {
        try account.control("/__fixture/push/reset", [:])
        try account.control("/__fixture/push", ["plugin": "missing", "manager": "restart"])
        launch()
        let go = updateSheetAsks()
        XCTAssertTrue(go.exists, "the setup offer shows")
        let choice = app.switches["addon-update.restart-choice"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "under Update: a switch for restarting Hermes yourself")
        XCTAssertEqual(choice.value as? String, "0", "off until asked for")
        attach("manual-restart-asking")
        tapSwitch("addon-update.restart-choice")
        XCTAssertTrue(waitUntil(timeout: 5) { (self.app.switches["addon-update.restart-choice"].value as? String) == "1" }, "the switch is on")
        attach("manual-restart-chosen")
        updateSheetAsks().tap()
        XCTAssertTrue(waitUntil(timeout: 40) { self.headline() == "Restart Hermes to Finish" }, "installed, the restart is the owner's: \(headline())")
        XCTAssertFalse(app.textViews["composer.text"].exists, "no chat opened: nothing goes to the bot")
        XCTAssertTrue(app.buttons["addon-update.ask-bot"].exists, "the bot can still be asked")
        let install = ((state()["manage"] as? [[String: Any]]) ?? []).first { ($0["action"] as? String) == "install" }
        XCTAssertEqual(install?["identifier"] as? String, "mrcharlesiv/hermes-hq-plugins/inkbot-bridge", "the app installed it itself")
        settleUpdateSheet()
        attach("manual-restart-waiting")
        try account.control("/__fixture/push", ["plugin": "ready"])   // the owner restarted Hermes
        XCTAssertTrue(waitUntil(timeout: 20) { self.headline().hasSuffix("Is On") || self.headline().hasSuffix("Are On") || self.headline() == "Add-on Set Up" },
                      "the restart is seen: \(headline())")
        XCTAssertFalse(app.textViews["composer.text"].exists, "still no chat")
        attach("manual-restart-done")
        app.terminate()

        // The choice is kept for this gateway: Settings › Notifications shows it, and its button no longer says "Ask".
        try account.control("/__fixture/push", ["plugin": "outdated", "manager": "restart"])
        launch(reset: false)
        openNotificationSettings()
        let picker = app.descendants(matching: .any)["notifications.restart-choice"]
        let list = app.collectionViews["notifications.list"]
        for _ in 0..<4 where !picker.exists { list.swipeUp() }
        XCTAssertTrue(picker.exists, "Settings has the choice")
        XCTAssertTrue(waitUntil(timeout: 10) { (self.app.switches["notifications.restart-choice"].value as? String) == "1" }, "kept from the sheet")
        XCTAssertTrue(waitUntil(timeout: 15) { self.app.buttons["notifications.ask-bot"].label == "Update the Add-on" },
                      "the button is the app's own: \(app.buttons["notifications.ask-bot"].label)")
        attach("manual-restart-settings")
        app.terminate()
    }

    @MainActor func test6_NotNowLeavesAQuietReminder() throws {
        try account.control("/__fixture/push", ["plugin": "outdated"])
        launch()
        let offer = updateSheetAsks()
        XCTAssertTrue(offer.exists, "an old add-on is offered an update")
        XCTAssertEqual(headline(), "Update the Add-on?")
        attach("reminder-1-launch-offer")
        closeUpdateSheet()   // Not Now

        // More counts it, and More's Settings row carries the red 1.
        let more = app.tabBars.buttons["More"]
        XCTAssertTrue(waitUntil(timeout: 10) { ((more.value as? String) ?? "").contains("Add-on update available") },
                      "More counts the reminder: \(String(describing: more.value))")
        attach("reminder-2-bots-with-more-count")
        more.tap()
        let settingsRow = app.cells["more-row-settings"]
        XCTAssertTrue(settingsRow.waitForExistence(timeout: 5))
        XCTAssertTrue(settingsRow.label.contains("Add-on update available"), settingsRow.label)
        attach("reminder-3-more-settings-badge")
        settingsRow.tap()
        let row = app.buttons["settings.addon-update"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the row at the top of Settings")
        XCTAssertTrue(row.label.contains("Add-on Update Available"), row.label)
        attach("reminder-4-settings-row")
        app.terminate()

        // The next launch: no alert for the same add-on level, and the reminder is there from the start.
        launch(reset: false)
        XCTAssertFalse(app.buttons["addon-update.go"].waitForExistence(timeout: 15), "Not Now holds until a build asks for more")
        XCTAssertTrue(waitUntil(timeout: 5) { ((more.value as? String) ?? "").contains("Add-on update available") }, "still counted")
        attach("reminder-5-next-launch-no-alert")

        // Its row offers the same update; the plugin manager installs it and the reminder goes.
        try account.control("/__fixture/push", ["manager": "reload"])
        more.tap()
        XCTAssertTrue(settingsRow.waitForExistence(timeout: 5))
        settingsRow.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let again = updateSheetAsks(timeout: 15)
        XCTAssertTrue(again.exists, "the row offers the update")
        attach("reminder-6-row-offers-update")
        again.tap()
        allowNotifications()
        XCTAssertFalse(app.textViews["composer.text"].exists, "no chat opened: every bot's copy is current, nothing to restart")
        XCTAssertTrue(waitUntil(timeout: 20) { !row.exists }, "updated: the row goes")
        XCTAssertTrue(waitUntil(timeout: 5) { !((more.value as? String) ?? "").contains("Add-on") }, "and More's count")
        XCTAssertTrue(headline().hasSuffix("Is On"), "the sheet says it's done: \(headline())")
        attach("reminder-7-updated")
    }

    // MARK: 6b. [addon-progress] The newest add-on out is older than the app asks for: said in the sheet, no restart,
    // and Settings' row says "not out yet" without the red count; once it's out, the row's update goes through

    @MainActor func test6b_UpdateNotOutYet() throws {
        try account.control("/__fixture/push", ["plugin": "outdated", "manager": "reload", "version": "0.1.31"])
        launch()
        updateSheetAsks().tap()
        XCTAssertTrue(waitUntil(timeout: 20) { self.headline().contains("Isn’t Out Yet") }, "said plainly: \(headline())")
        XCTAssertFalse(app.textViews["composer.text"].exists, "no restart asked: a restart can't bring a newer add-on")
        XCTAssertTrue(((state()["manage"] as? [[String: Any]]) ?? []).contains { ($0["action"] as? String) == "install" })
        attach("notout-1-sheet")
        closeUpdateSheet()

        let more = app.tabBars.buttons["More"]
        XCTAssertTrue(waitUntil(timeout: 5) { !((more.value as? String) ?? "").contains("Add-on update available") },
                      "nothing to update to: no red count on More: \(String(describing: more.value))")
        more.tap()
        let settingsRow = app.cells["more-row-settings"]
        XCTAssertTrue(settingsRow.waitForExistence(timeout: 5))
        settingsRow.tap()
        let row = app.buttons["settings.addon-update"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Not Out Yet"), row.label)
        attach("notout-2-settings-row")

        // It comes out: the row checks again, and this time it goes in.
        try account.control("/__fixture/push", ["version": "0.1.52"])
        row.tap()
        let go = updateSheetAsks(timeout: 15)
        XCTAssertTrue(go.exists, "the row offers the update again")
        go.tap()
        allowNotifications()
        XCTAssertTrue(waitUntil(timeout: 20) { self.headline().hasSuffix("Is On") }, "updated: \(headline())")
        XCTAssertTrue(waitUntil(timeout: 10) { !row.exists }, "and the row goes")
        attach("notout-3-out-and-updated")
    }

    // MARK: 7. [addon-reminder] The same reminder in dark mode and in the Desktop Look (screenshots)

    @MainActor func test7_ReminderInEveryLook() throws {
        for (desktop, dark) in [(false, true), (true, false), (true, true)] {
            try account.control("/__fixture/push/reset", [:])
            try account.control("/__fixture/push", ["plugin": "outdated"])
            launch(extra: ["-InkBotDebugDesktopLook", desktop ? "YES" : "NO", "-hqn.appearance", dark ? "dark" : "light"])
            let name = (desktop ? "desktop" : "ios") + (dark ? "-dark" : "-light")
            XCTAssertTrue(updateSheetAsks().exists, "\(name): the offer")
            attach("look-\(name)-0-offer")
            closeUpdateSheet()
            let more = app.buttons["tab-more"].firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 10), "\(name): More")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            attach("look-\(name)-1-tabs")
            more.tap()
            let settingsRow = app.cells["more-row-settings"]
            XCTAssertTrue(settingsRow.waitForExistence(timeout: 5), "\(name): More's Settings row")
            attach("look-\(name)-2-more")
            settingsRow.tap()
            XCTAssertTrue(app.buttons["settings.addon-update"].waitForExistence(timeout: 5), "\(name): the Settings row")
            attach("look-\(name)-3-settings")
            app.terminate()
        }
    }

    // MARK: 8. Reviewing access must not grant access or trigger a permission prompt.

    @MainActor func test8_DeviceAccessContacts() throws {
        try account.control("/__fixture/push", ["plugin": "ready"])
        launch(extra: ["-InkBotDebugResetDeviceAccess", "YES"])
        dismissSetupOffer()
        openDeviceAccess()
        XCTAssertTrue(app.staticTexts["device-access.allowed.empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches.firstMatch.exists)
        XCTAssertFalse(app.buttons["device-access.connection"].exists)
        openDeviceKind("contacts")
        XCTAssertTrue(app.staticTexts["device-access.contacts.details"].label.contains("You choose"))
        XCTAssertFalse(app.switches.firstMatch.exists)
        backToDeviceAccess()
        openDevicePage("manage")
        XCTAssertFalse(app.buttons["device-access.revoke-all"].exists)
        let requests = app.switches["device-access.requests"].firstMatch
        XCTAssertTrue(requests.waitForExistence(timeout: 5))
        XCTAssertEqual(requests.value as? String, "1")
        for expected in ["0", "1"] {
            requests.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCTAssertTrue(waitUntil(timeout: 5) { requests.value as? String == expected })
            backToDeviceAccess()
            openDevicePage("manage")
            XCTAssertEqual(requests.value as? String, expected)
        }
        openDevicePage("connection")
    }

    // MARK: 9. [device-access] The pages in every look (screenshots): the kinds, Contacts, Location and Access History

    @MainActor func test9_DeviceAccessInEveryLook() throws {
        try account.control("/__fixture/push", ["plugin": "ready"])
        for (desktop, dark) in [(false, false), (false, true), (true, false), (true, true)] {
            let look = (desktop ? "desktop" : "ios") + (dark ? "-dark" : "-light")
            launch(extra: ["-InkBotDebugResetDeviceAccess", "YES", "-InkBotDebugDesktopLook", desktop ? "YES" : "NO",
                           "-hqn.appearance", dark ? "dark" : "light"])
            dismissSetupOffer()
            openDeviceAccess()
            attach("device-look-kinds-" + look)
            for kind in ["contacts", "location"] {
                openDeviceKind(kind)
                attach("device-look-" + kind + "-" + look)
                backToDeviceAccess()
            }
            openDevicePage("manage")
            attach("device-look-manage-" + look)
            backToDeviceAccess()
            openDevicePage("recent")
            XCTAssertTrue(app.staticTexts["device-access.recent.empty"].waitForExistence(timeout: 5))
            attach("device-look-recent-" + look)
            app.terminate()
        }
    }

    // MARK: 10. Only requestable kinds have detail pages. Protected data has no controls.

    @MainActor func test10_DeviceAccessKinds() throws {
        try account.control("/__fixture/push", ["plugin": "ready"])
        launch(extra: ["-InkBotDebugResetDeviceAccess", "YES"])
        dismissSetupOffer()
        openDeviceAccess()
        for kind in ["calendar", "reminders", "alarms", "drafts", "photos", "contacts", "location"] {
            openDeviceKind(kind)
            let detail = app.staticTexts["device-access.\(kind).details"]
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            XCTAssertFalse(app.switches.firstMatch.exists)
            switch kind {
            case "photos", "contacts": XCTAssertTrue(detail.label.contains("You choose"))
            case "location": XCTAssertTrue(detail.label.contains("city once"))
            case "drafts": XCTAssertTrue(detail.label.contains("tap Send"))
            default: break
            }
            backToDeviceAccess()
        }
        revealDeviceRow("device-access.system")
        let protected = app.descendants(matching: .any)["device-access.protected"].firstMatch
        XCTAssertTrue(protected.exists)
        XCTAssertFalse(app.buttons["device-access.protected"].exists)
        for kind in ["health", "motion", "music"] {
            XCTAssertFalse(app.buttons["device-access.kind.\(kind)"].exists)
        }
    }

    @MainActor private func revealDeviceRow(_ id: String) {
        let row = app.buttons[id].firstMatch
        for _ in 0..<5 where !row.exists || !row.isHittable { app.swipeUp(velocity: .slow) }
        for _ in 0..<5 where !row.exists || !row.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(row.exists && row.isHittable, id)
    }

    @MainActor private func openDevicePage(_ page: String) {
        let id = "device-access.\(page)"
        revealDeviceRow(id)
        app.buttons[id].firstMatch.tap()
        XCTAssertTrue(app.collectionViews["\(id).list"].waitForExistence(timeout: 5))
    }

    @MainActor private func openDeviceKind(_ kind: String) {
        let id = "device-access.kind.\(kind)"
        revealDeviceRow(id)
        app.buttons[id].firstMatch.tap()
        XCTAssertTrue(app.collectionViews["device-access.\(kind).list"].waitForExistence(timeout: 5))
    }

    @MainActor private func backToDeviceAccess() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.collectionViews["device-access.list"].waitForExistence(timeout: 5), "back on Device Access")
    }

    @MainActor private func openDeviceAccess() {
        let more = app.tabBars.buttons["More"].exists ? app.tabBars.buttons["More"] : app.buttons["tab-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        let settingsRow = app.cells["more-row-settings"]
        for _ in 0..<4 {
            more.tap()
            if settingsRow.waitForExistence(timeout: 2), settingsRow.isHittable { break }
        }
        for _ in 0..<3 {
            settingsRow.tap()
            if app.buttons["settings.gateway-card"].waitForExistence(timeout: 3) { break }
        }
        revealDeviceRow("settings.config.safety")
        app.buttons["settings.config.safety"].firstMatch.tap()
        revealDeviceRow("settings.device-access")
        let row = app.buttons["settings.device-access"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings has Device Access")
        row.tap()
        XCTAssertTrue(app.collectionViews["device-access.list"].waitForExistence(timeout: 5), "Settings › Device Access opens")
    }

    /// `reset`: false keeps the sign-in and what the app remembers (a second launch of the same install).
    @MainActor private func launch(reset: Bool = true, extra: [String] = []) {
        let app = XCUIApplication()
        app.launchArguments = (reset ? ["-InkBotDebugResetAccounts", "YES", "-InkBotDebugResetNotificationPrefs", "YES"] : [])
            + ["-InkBotDebugPushAnyTopic", "YES", "-InkBotDebugPeekHold", "YES"] + extra
        app.launchEnvironment = ["HQN_SIGNIN_URL": account.url, "HQN_SIGNIN_USERNAME": account.username,
                                 "HQN_SIGNIN_PASSWORD": account.password, "HQN_APNS_TOKEN": String(repeating: "ab", count: 32)]
        app.launch()
        self.app = app
        // A second launch reopens on the tab it was left on; a clean one starts on Bots.
        if reset { XCTAssertTrue(app.collectionViews["bots.list"].waitForExistence(timeout: 20), "signed in: the Bots list shows") }
        else { XCTAssertTrue(app.tabBars.buttons["More"].waitForExistence(timeout: 20), "signed in: the tabs show") }
    }

    /// The launch-time setup offer may come (plugin missing) or not; close it if it does.
    @MainActor private func dismissSetupOffer() {
        if app.buttons["addon-update.go"].waitForExistence(timeout: 4) { closeUpdateSheet() }
    }

    /// [addon-progress] The update sheet's Update / Set Up (the offer at launch, or Settings' row).
    @MainActor private func updateSheetAsks(timeout: TimeInterval = 40) -> XCUIElement {
        let go = app.buttons["addon-update.go"]
        guard go.waitForExistence(timeout: timeout) else { return go }
        settleUpdateSheet()
        return go
    }

    @MainActor private func headline() -> String {
        let text = app.staticTexts["addon-update.headline"]
        return text.exists ? text.label : ""
    }

    /// [addon-sheet-button] The sheet can still change height as it settles (the button stays pinned at the bottom);
    /// a tap while it moves is lost, so wait until its top (the ✕) has stayed put.
    @MainActor private func settleUpdateSheet() {
        let close = app.buttons["addon-update.close"]
        guard close.waitForExistence(timeout: 5) else { return }
        var last = close.frame, still = 0
        _ = waitUntil(timeout: 8) {
            let now = close.frame
            still = now == last ? still + 1 : 0
            last = now
            return still >= 4   // a second (four 0.25 s looks) without moving
        }
    }

    /// The sheet's ✕ (Not Now, Hide or Done); waits for it to go.
    @MainActor private func closeUpdateSheet() {
        let close = app.buttons["addon-update.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the update sheet's ✕")
        settleUpdateSheet()
        close.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !close.exists }, "the sheet closes")
    }

    @MainActor private func openBot(_ id: String) {
        let row = app.cells["bot-row-\(id)"].exists ? app.cells["bot-row-\(id)"] : app.cells["bot-tile-\(id)"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the \(id) bot is listed")
        row.tap()
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10), "the chat opens")
    }

    @MainActor private func send(_ text: String) {
        let field = app.textViews["composer.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
        let attempts = { ((try? self.account.control("/__fixture/state"))?["promptAttempts"] as? Int) ?? 0 }
        let before = attempts()
        let button = app.buttons["composer.send"]
        button.tap()
        // As the chat e2e does: a tap the keyboard's suggestion bar swallowed is tapped again.
        if !waitUntil(timeout: 3, { attempts() > before }) { button.tap() }
        XCTAssertTrue(waitUntil(timeout: 8) { attempts() > before }, "the prompt went out")
    }

    @MainActor private func chatTitle() -> String {
        let title = app.descendants(matching: .any)["chat.title"]
        return title.exists ? title.label : ""
    }

    @MainActor private func openNotificationSettings() {
        // More › Settings (the Bots bar has no Settings button, as on the web). A second tap on More pops a page left open.
        let more = app.tabBars.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        let settingsRow = app.cells["more-row-settings"]
        for _ in 0..<4 {
            more.tap()
            if settingsRow.waitForExistence(timeout: 2), settingsRow.isHittable { break }
        }
        for _ in 0..<3 {
            settingsRow.tap()
            if app.buttons["settings.gateway-card"].waitForExistence(timeout: 3) { break }
        }
        let row = app.buttons["settings.notifications"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.collectionViews["notifications.list"].waitForExistence(timeout: 5), "Settings › Notifications opens")
    }

    /// The "While the App Is Closed" value (the list draws rows lazily: it scrolls down to it first).
    @MainActor private func pushRowLabel() -> String {
        let row = app.descendants(matching: .any)["notifications.push"]
        let list = app.collectionViews["notifications.list"]
        if !row.exists, list.exists { list.swipeUp() }
        return row.exists ? row.label : ""
    }

    /// Home, then wait until the app is really in the background (an alert delivered before that is the peek).
    @MainActor private func goHome() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitUntil(timeout: 10) { self.app.state == .runningBackground || self.app.state == .runningBackgroundSuspended },
                      "the app went to the background")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    @MainActor private func tapSwitch(_ id: String) {
        let toggle = app.switches[id]
        let list = app.collectionViews["notifications.list"]
        // Lazy rows: look up the list first, then down.
        for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { list.swipeDown() }
        for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { list.swipeUp() }
        // SwiftUI toggles flip from their switch, at the trailing edge.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }

    /// iOS's notification prompt: Allow.
    @MainActor private func allowNotifications() {
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
    }

    /// Permission for this app (a fresh simulator asks once): Settings › Notifications › Send Test asks.
    @MainActor private func ensurePermission() {
        openNotificationSettings()
        let list = app.collectionViews["notifications.list"]
        for _ in 0..<4 where !app.buttons["notifications.test"].isHittable { list.swipeUp() }
        app.buttons["notifications.test"].tap()
        allowNotifications()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        app.navigationBars.buttons.element(boundBy: 0).tap()                 // back to Settings
        let close = app.buttons["settings.close"]
        if close.waitForExistence(timeout: 1) { close.tap() } else { app.tabBars.buttons["Bots"].tap() }
    }

    @MainActor private func banner(containing text: String) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    @MainActor private func tapBanner(containing text: String) {
        let element = banner(containing: text)
        XCTAssertTrue(element.waitForExistence(timeout: 15), "the alert shows: \(text)")
        attach("banner")
        element.tap()
    }

    /// Notification Center pulled down over the Home Screen, its history too: does an alert with `text` wait there? Fails
    /// the test unless the never-read control alert shows (so a pull that didn't open it, or an alert only moved to the
    /// history, can't pass for a cleared alert). Closes it.
    @MainActor private func notificationCenterShows(_ text: String) -> Bool {
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)))
        // Alerts already seen there move to its history, shown by a swipe up: the control and any cleared alert alike.
        let control = banner(containing: "Control fixture reply")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        XCTAssertTrue(control.waitForExistence(timeout: 6), "Notification Center is open, its history shown")
        let shown = banner(containing: text).waitForExistence(timeout: 1)
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        return shown
    }

    private func state() -> [String: Any] { (try? account.control("/__fixture/push")) ?? [:] }
    private func devices() -> [[String: Any]] { ((state()["devices"] as? [String: [String: Any]]) ?? [:]).map(\.value) }
    private func removed() -> [String] { (state()["removed"] as? [String]) ?? [] }
    @MainActor private func chatShows(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    private func approvals() -> [[String: Any]] { (state()["approvals"] as? [[String: Any]]) ?? [] }

    @MainActor private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }
}
