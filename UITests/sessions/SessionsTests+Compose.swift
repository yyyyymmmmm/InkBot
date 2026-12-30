// Exercise the list's anchored phone menu and the sheet used by other entry points.

import XCTest

extension SessionsTests {
    @MainActor var phoneCompose: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    // In the regular list, filtering by agent does not target Compose. A split column does.
    @MainActor func launchForAgentCompose(extra: [String] = [], keepView: Bool = false) -> XCUIApplication {
        launch(keepView: keepView, extra: extra + (phoneCompose ? ["-sessions.displayMode", "split"] : []))
    }

    @MainActor func pickComposeScope(_ app: XCUIApplication, _ bot: String) {
        guard phoneCompose else { return tapChip(app, bot) }
        let choice = app.buttons["sessions.agentRail.bot.\(bot)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        XCTAssertTrue(waitUntil(5) { choice.isSelected })
    }

    @MainActor private func fingerTap(_ app: XCUIApplication, _ element: XCUIElement) {
        let frame = element.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    @MainActor func openComposeAgents(_ app: XCUIApplication) {
        app.buttons["sessions.compose"].tap()
        if phoneCompose { phoneLevel(app, agents: true) }
    }

    @MainActor func phoneLevel(_ app: XCUIApplication, agents: Bool) {
        let action = app.buttons[agents ? "new-chat-switch-agent" : "new-chat-project-all"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        fingerTap(app, action)
        let back = app.buttons["new-chat-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, agents ? "Choose an Agent" : "Choose a Project")
        XCTAssertFalse(app.buttons["new-chat-start"].exists)
    }

    @MainActor func composeBack(_ app: XCUIApplication) {
        app.buttons["new-chat-back"].tap()
        XCTAssertTrue(app.buttons["new-chat-start"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["new-chat-back"].exists)
    }

    // A phone selection returns to the main actions. Reopen to verify the checkmark, not just dismissal.
    @MainActor func selectComposeAgent(_ app: XCUIApplication, _ bot: String) {
        let choice = app.buttons["new-chat-bot-\(bot)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        fingerTap(app, choice)
        if phoneCompose {
            XCTAssertTrue(app.buttons["new-chat-start"].waitForExistence(timeout: 5))
            XCTAssertFalse(choice.exists)
            XCTAssertTrue(rpc("session.create").isEmpty, "switching agents alone starts no chat")
            phoneLevel(app, agents: true)
        }
        XCTAssertTrue(waitUntil(3) { choice.exists && choice.isSelected })
        if phoneCompose {
            let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'new-chat-bot-' AND selected == YES"))
            XCTAssertEqual(selected.count, 1)
            composeBack(app)
        }
    }

    @MainActor private func composeWithAFinger(_ app: XCUIApplication, bot: String) {
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        openComposeAgents(app)
        selectComposeAgent(app, bot)
        fingerTap(app, app.buttons["new-chat-start"])
        XCTAssertTrue(waitUntil(8) { self.rpc("session.create").contains { $0["profile"] as? String == bot } }, "session.create in \(bot)")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10), "the new chat opens")
        XCTAssertFalse(app.buttons["new-chat-start"].exists)
        XCTAssertFalse(app.buttons["new-chat-bot-\(bot)"].exists)
        XCTAssertEqual(rpc("session.create").count, 1)
        XCTAssertNil(rpc("session.create").first?["cwd"])
    }

    @MainActor func testC1_ComposePickedWithAFingerOpensTheChat() throws {
        composeWithAFinger(launch(), bot: "research")
    }

    @MainActor func testC2_ComposePickedWithAFingerOpensTheChatInDesktopLook() throws {
        composeWithAFinger(launch(extra: ["-InkBotDebugDesktopLook", "YES"]), bot: "deploys")
    }

    /// Starting a project with another agent adds the project there and remembers the agent.
    @MainActor func testC3_ComposeInAProject() throws {
        let app = launch()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(10) { self.rpc("projects.tree").contains { $0["profile"] as? String == "default" } }, "projects read with the list")
        app.buttons["sessions.compose"].tap()
        let website = app.buttons["new-chat-project-Website"]
        if phoneCompose {
            for id in ["new-chat-start", "new-chat-project-all", "new-chat-switch-agent", "new-chat-project-new"] {
                XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5))
                XCTAssertTrue(app.buttons[id].isHittable)
            }
            XCTAssertFalse(website.exists)
            phoneLevel(app, agents: true)
            XCTAssertTrue(app.buttons["new-chat-bot-default"].isSelected)
        } else {
            XCTAssertTrue(website.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["new-chat-start"].exists && app.buttons["new-chat-project-new"].exists)
            XCTAssertTrue(app.buttons["new-chat-start"].label.contains("Start Chat with Hermes"))
            XCTAssertFalse(app.buttons["new-chat-project-all"].exists)
        }
        selectComposeAgent(app, "research")
        if phoneCompose {
            phoneLevel(app, agents: false)
            XCTAssertFalse(app.textFields["new-chat-all-search"].exists)
        } else {
            XCTAssertTrue(waitUntil(3) { app.buttons["new-chat-start"].label.contains("Start Chat with Research") })
        }
        XCTAssertTrue(website.waitForExistence(timeout: 5))
        XCTAssertFalse(website.label.contains("Last Used"))
        shot(app, "compose-project-choice")
        website.tap()
        XCTAssertTrue(waitUntil(8) {
            self.rpc("projects.create").contains { $0["profile"] as? String == "research" && $0["name"] as? String == "Website" }
        }, "Research is given Website (\(rpc("projects.create")))")
        XCTAssertTrue(waitUntil(8) {
            self.rpc("session.create").contains { $0["cwd"] as? String == "/home/hermes/site" && $0["profile"] as? String == "research" }
        }, "session.create in Website's folder (\(rpc("session.create")))")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10), "the new chat opens")
        backToList(app)
        openComposeAgents(app)
        XCTAssertTrue(app.buttons["new-chat-bot-research"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["new-chat-bot-research"].isSelected, "the bot used last is lit")
        if phoneCompose {
            composeBack(app)
            phoneLevel(app, agents: false)
            XCTAssertTrue(website.waitForExistence(timeout: 5))
            XCTAssertEqual(website.label, "Website")
            XCTAssertFalse(website.isSelected, "a previous project is not preselected")
            composeBack(app)
            app.buttons["new-chat-start"].tap()
            XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10))
            XCTAssertTrue(waitUntil(8) { self.rpc("session.create").count == 2 })
            XCTAssertEqual(rpc("session.create").last?["profile"] as? String, "research")
            XCTAssertNil(rpc("session.create").last?["cwd"], "plain chat must not inherit Website")
        } else {
            XCTAssertTrue(waitUntil(3) { website.label.contains("Last Used") })
        }
        shot(app, "compose-last-used")
    }

    /// The phone keeps projects off the main menu; both pickers search the full list.
    @MainActor func testC3f_ManyProjectsFoldIntoAllProjects() throws {
        fixture("/__fixture/mode", ["projects": "many"])
        let app = launch()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(10) { self.rpc("projects.tree").contains { $0["profile"] as? String == "default" } }, "projects read with the list")
        app.buttons["sessions.compose"].tap()
        let all = app.buttons["new-chat-project-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 5), "All Projects")
        let listed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'new-chat-project-'")).count
        XCTAssertEqual(listed, phoneCompose ? 2 : 7, "two project actions; only the sheet adds five recent rows")
        XCTAssertTrue(app.buttons["new-chat-project-new"].isHittable, "New Project… is on show without a scroll")
        shot(app, "compose-many-projects")
        all.tap()
        let prefix = phoneCompose ? "new-chat-project-" : "new-chat-all-"
        let zebra = app.buttons[prefix + "Zebra"]
        let budget = app.buttons[prefix + "Budget"]
        let field = app.textFields["new-chat-all-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the search field")
        XCTAssertTrue(budget.waitForExistence(timeout: 5), "the first projects are listed")
        if phoneCompose { XCTAssertTrue(app.buttons["new-chat-back"].isHittable) }
        shot(app, "compose-all-projects")
        field.tap()
        field.typeText("zeb")
        XCTAssertTrue(waitUntil(4) { zebra.exists && !budget.exists }, "the search narrows the list")
        zebra.tap()
        XCTAssertTrue(waitUntil(8) {
            self.rpc("session.create").contains { ($0["cwd"] as? String)?.hasSuffix("/many/zebra") == true && $0["profile"] as? String == "default" }
        }, "session.create in Zebra's folder (\(rpc("session.create")))")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10), "the new chat opens")
    }

    /// The list menu offers saved projects only. The empty-agent action still opens the full sheet.
    @MainActor private func checkSavedProjects(_ app: XCUIApplication) {
        phoneLevel(app, agents: false)
        for project in ["App", "Reading", "Website"] {
            XCTAssertTrue(app.buttons["new-chat-project-\(project)"].waitForExistence(timeout: 5))
        }
        for folder in ["checkout", "default", "research", "deploys"] {
            XCTAssertFalse(app.buttons["new-chat-folder-\(folder)"].exists)
            XCTAssertFalse(app.buttons["new-chat-project-\(folder)"].exists)
        }
        XCTAssertFalse(app.textFields["new-chat-all-search"].exists)
        shot(app, "compose-saved-projects")
        composeBack(app)
    }

    @MainActor private func openEmptyAgentSheet(_ app: XCUIApplication) {
        setRow("s-release", ["archived": true], event: true)
        XCTAssertTrue(waitUntil(15) { !self.row(app, "s-release").exists })
        pickComposeScope(app, "deploys")
        let new = app.buttons["sessions.empty.compose"]
        XCTAssertTrue(new.waitForExistence(timeout: 5), "New Chat on the page")
        shot(app, "empty-bot")
        new.tap()
        XCTAssertTrue(app.buttons["new-chat-bot-deploys"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["new-chat-bot-deploys"].isSelected)
        XCTAssertTrue(app.buttons["new-chat-project-new"].exists)
    }

    /// A discovered checkout remains a folder on the sheet, never a saved project.
    @MainActor func testC3g_ABotsOwnFolderIsNotAProject() throws {
        fixture("/__fixture/mode", ["projects": "found"])
        let app = launchForAgentCompose()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(10) { self.rpc("projects.tree").contains { $0["profile"] as? String == "default" } }, "projects read with the list")
        Thread.sleep(forTimeInterval: 2.5)   // each bot's own folder is read after its projects
        app.buttons["sessions.compose"].tap()
        if phoneCompose {
            checkSavedProjects(app)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.75)).tap()
            XCTAssertTrue(app.buttons["new-chat-start"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(rpc("session.create").isEmpty)
            openEmptyAgentSheet(app)
        }
        let checkout = app.buttons["new-chat-folder-checkout"]
        XCTAssertTrue(checkout.waitForExistence(timeout: 5), "a folder Hermes found, as a folder")
        XCTAssertTrue(app.buttons["new-chat-project-Website"].exists && app.buttons["new-chat-project-App"].exists, "saved projects stay projects")
        XCTAssertTrue(app.staticTexts["In a Folder"].exists || app.otherElements["In a Folder"].exists
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'In a folder'")).count > 0, "its own heading")
        for own in ["default", "research", "deploys"] {
            XCTAssertFalse(app.buttons["new-chat-folder-\(own)"].exists || app.buttons["new-chat-project-\(own)"].exists,
                           "\(own)'s own working folder is not offered")
        }
        shot(app, "compose-found-folders")
        app.buttons["new-chat-bot-research"].tap()
        checkout.tap()
        XCTAssertTrue(waitUntil(8) {
            self.rpc("session.create").contains { ($0["cwd"] as? String)?.hasSuffix("/code/checkout") == true && $0["profile"] as? String == "research" }
        }, "the chat starts in the folder (\(rpc("session.create")))")
        XCTAssertTrue(rpc("projects.create").isEmpty, "and no project is made of it (\(rpc("projects.create")))")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10), "the new chat opens")
    }

    /// [own-folder-everywhere] The same tester, 2026-11-21, on build 1166: with their own chats recording no folder, New
    /// Chat still listed the other bots' own folders, and Sessions › Projects listed them as projects. Each bot's folder
    /// is now read from its `terminal.cwd` and is no project or folder anywhere, whichever bot is picked.
    @MainActor func testC3h_NoBotsOwnFolderAnywhere() throws {
        fixture("/__fixture/mode", ["projects": "configured"])
        let app = launchForAgentCompose()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(10) { self.rpc("projects.tree").contains { $0["profile"] as? String == "default" } }, "projects read with the list")
        XCTAssertTrue(waitUntil(10) { !self.rest("GET", "/api/config").isEmpty }, "each bot's config is read with its projects")
        Thread.sleep(forTimeInterval: 2.5)
        app.buttons["sessions.compose"].tap()
        if phoneCompose {
            checkSavedProjects(app)
            for bot in ["research", "deploys"] {
                phoneLevel(app, agents: true)
                selectComposeAgent(app, bot)
                checkSavedProjects(app)
            }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.75)).tap()
            XCTAssertTrue(app.buttons["new-chat-start"].waitForNonExistence(timeout: 5))
            openEmptyAgentSheet(app)
        }
        let checkout = app.buttons["new-chat-folder-checkout"]
        XCTAssertTrue(checkout.waitForExistence(timeout: 5), "a folder Hermes found, as a folder")
        func noOwnFolder(_ picked: String) {
            for own in ["default", "research", "deploys"] {
                XCTAssertFalse(app.buttons["new-chat-folder-\(own)"].exists || app.buttons["new-chat-project-\(own)"].exists,
                               "\(own)'s own working folder is not offered with \(picked) picked")
            }
        }
        if phoneCompose { app.buttons["new-chat-bot-default"].tap() }
        noOwnFolder("the first bot")
        shot(app, "compose-no-bots-folders")
        for bot in ["research", "deploys"] {
            app.buttons["new-chat-bot-\(bot)"].tap()
            Thread.sleep(forTimeInterval: 0.4)
            noOwnFolder(bot)
        }
        XCTAssertTrue(app.buttons["new-chat-project-Website"].exists, "saved projects stay projects")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(waitUntil(6) { !checkout.exists }, "the sheet closes")
        // The phone list only filters by status, source and agent. Inspect the full project
        // filter on a project page, where the native filter is still installed.
        let filterApp: XCUIApplication
        if phoneCompose {
            app.terminate()
            filterApp = launch(projectPages: true, extra: ["-InkBotDebugSessionsGroupBy", "project",
                                                          "-InkBotDebugSessionsProject", "/home/hermes/site"])
            XCTAssertTrue(filterApp.cells["sessions.projectPage"].waitForExistence(timeout: 15))
        } else {
            filterApp = app
        }
        checkProjectFilterFolders(filterApp)
    }

    @MainActor private func checkProjectFilterFolders(_ app: XCUIApplication) {
        // Filter › Project: the saved projects and the checkout; no bot's own folder.
        var listed = false
        for _ in 0..<4 where !listed {
            openFilter(app)
            tapFilter(app, "project")
            listed = filterItem(app, "project.0").waitForExistence(timeout: 3)
            if !listed { closeFilter(app) }
        }
        XCTAssertTrue(listed, "Project lists the projects")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sessions.filter.project.'"))
        let labels = (0..<rows.count).map { rows.element(boundBy: $0).label }
        XCTAssertTrue(labels.contains("checkout") && labels.contains("Website"), "\(labels)")
        for own in ["default", "research", "deploys"] { XCTAssertFalse(labels.contains(own), "\(own) is no project (\(labels))") }
        shot(app, "filter-project-no-bots-folders")
        closeFilter(app)
    }

    /// Long names remain readable to VoiceOver and searchable even when the visible row truncates.
    @MainActor func testC3g_VeryLongProjectNames() throws {
        fixture("/__fixture/mode", ["projects": "long"])
        let long = "A Quarterly Marketing Strategy and Customer Outreach Plan for the Northwest Region 2027"
        let app = launch()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(10) { self.rpc("projects.tree").contains { $0["profile"] as? String == "default" } }, "projects read with the list")
        app.buttons["sessions.compose"].tap()
        if phoneCompose {
            XCTAssertTrue(app.buttons["new-chat-project-new"].isHittable && app.buttons["new-chat-start"].isHittable)
            phoneLevel(app, agents: false)
        }
        let first = app.buttons["new-chat-project-\(long)"]
        XCTAssertTrue(first.waitForExistence(timeout: 5), "the long project is listed")
        let short = app.buttons[phoneCompose ? "new-chat-project-Budget" : "new-chat-project-all"]
        XCTAssertTrue(short.waitForExistence(timeout: 5))
        XCTAssertEqual(first.frame.height, short.frame.height, accuracy: 1, "a long name keeps the row's height")
        XCTAssertEqual(first.frame.width, short.frame.width, accuracy: 1, "and its width: nothing runs off the sheet")
        XCTAssertTrue(first.label.contains(long), "VoiceOver reads the whole name (\(first.label))")
        if phoneCompose {
            XCTAssertTrue(app.buttons["new-chat-back"].isHittable && first.isHittable)
            XCTAssertTrue(app.frame.contains(first.frame))
        } else {
            XCTAssertTrue(app.buttons["new-chat-project-new"].isHittable && app.buttons["new-chat-start"].isHittable)
        }
        shot(app, "compose-long-names")
        first.tap()
        XCTAssertTrue(waitUntil(8) { self.rpc("session.create").contains { ($0["cwd"] as? String)?.hasSuffix("/long/p0") == true } }, "the chat starts in it")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10), "the new chat opens")
        shot(app, "compose-long-name-chat")
        backToList(app)
        app.buttons["sessions.compose"].tap()
        if phoneCompose { phoneLevel(app, agents: false) }
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.frame.height, short.frame.height, accuracy: 1)
        if phoneCompose {
            XCTAssertEqual(first.label, long)
            XCTAssertFalse(first.isSelected)
        } else {
            XCTAssertTrue(waitUntil(3) { first.label.contains("Last Used") })
            shot(app, "compose-long-names-last-used")
            short.tap()
        }
        let prefix = phoneCompose ? "new-chat-project-" : "new-chat-all-"
        let all = app.buttons[prefix + long]
        let budget = app.buttons[prefix + "Budget"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(budget.exists)
        if !phoneCompose {
            let plain = budget.frame.height
            XCTAssertGreaterThan(all.frame.height, plain, "All Projects gives a long name a second line")
            XCTAssertLessThan(all.frame.height, plain * 2, "and no more than two")
        }
        shot(app, "compose-long-names-all")
        let field = app.textFields["new-chat-all-search"]
        field.tap()
        field.typeText("northwest")
        XCTAssertTrue(waitUntil(4) { all.exists && !budget.exists }, "found by a word in the middle of its name")
        shot(app, "compose-long-names-search")
    }

    /// New Project opens the project editor for the current agent.
    @MainActor func testC3b_NewProjectFromTheSheet() throws {
        let app = launch()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        app.buttons["sessions.compose"].tap()
        let new = app.buttons["new-chat-project-new"]
        XCTAssertTrue(new.waitForExistence(timeout: 5), "New Project… in the sheet")
        new.tap()
        XCTAssertTrue(app.navigationBars["New Project"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.textFields["project.name"].exists && app.textFields["project.folder"].exists)
        XCTAssertFalse(app.buttons["project.create"].isEnabled)
        shot(app, "compose-new-project")
    }

    /// Compose targets the selected column or pill; a project row starts the chat there.
    @MainActor func testC3c_ComposeWithAPillAsksForTheProject() throws {
        let app = launchForAgentCompose()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(10) { self.rpc("projects.tree").contains { $0["profile"] as? String == "default" } }, "projects read with the list")
        pickComposeScope(app, "research")
        openComposeAgents(app)
        let pill = app.buttons["new-chat-bot-research"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "New Chat")
        XCTAssertTrue(pill.isSelected, "the picked bot is lit")
        XCTAssertTrue(app.buttons["new-chat-bot-deploys"].exists, "the other bots are one tap away")
        shot(app, "compose-with-pill")
        if phoneCompose {
            composeBack(app)
            phoneLevel(app, agents: false)
            XCTAssertTrue(app.buttons["new-chat-project-Website"].waitForExistence(timeout: 5))
        }
        app.buttons["new-chat-project-Website"].tap()
        XCTAssertTrue(waitUntil(8) {
            self.rpc("session.create").contains { $0["cwd"] as? String == "/home/hermes/site" && $0["profile"] as? String == "research" }
        }, "session.create in Website's folder (\(rpc("session.create")))")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 10), "the new chat opens")
    }

    /// With an agent selected, turning off project choice bypasses both the menu and the sheet.
    @MainActor func testC3d_ComposeWithAPillAndTheSwitchOffStartsAtOnce() throws {
        let app = launchForAgentCompose(extra: ["-hqn.newChatAsksProject", "NO"])
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        pickComposeScope(app, "research")
        XCTAssertTrue(rpc("session.create").isEmpty)
        app.buttons["sessions.compose"].tap()
        XCTAssertFalse(app.buttons["new-chat-start"].exists, "no compose menu")
        XCTAssertTrue(waitUntil(8) { self.rpc("session.create").contains { $0["profile"] as? String == "research" && $0["cwd"] == nil } })
        XCTAssertFalse(app.buttons["new-chat-bot-research"].exists, "no sheet")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 8), "the new chat opens")
    }

    /// The empty page of a bot with no chats: its New Chat opens the same sheet, that bot lit.
    @MainActor func testC3e_EmptyBotPageOpensTheSheet() throws {
        let app = launchForAgentCompose()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        openEmptyAgentSheet(app)
        shot(app, "empty-bot-sheet")
    }
}

extension SessionsTests {
    /// Check both looks with short and scrolling rosters. On phones the menu stays anchored
    /// below Compose while its agent list scrolls. HQN_SHOT_HOLD holds each screenshot state.
    @MainActor func testC4_ComposeSheetClearsTheBottomEdge() throws {
        for (look, extra, count) in [("plain", [String](), 3), ("desktop", ["-InkBotDebugDesktopLook", "YES"], 3),
                                     ("plain-12", [], 12), ("desktop-12", ["-InkBotDebugDesktopLook", "YES"], 12)] {
            fixture("/__fixture/mode", ["bots": count])
            let app = launch(extra: extra)
            XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
            let anchor = app.buttons["sessions.compose"].frame
            openComposeAgents(app)
            let bots = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'new-chat-bot-'"))
            XCTAssertTrue(bots.firstMatch.waitForExistence(timeout: 5), "New Chat")
            Thread.sleep(forTimeInterval: 0.8)
            shot(app, "compose-sheet-\(look)")
            Thread.sleep(forTimeInterval: Double(ProcessInfo.processInfo.environment["HQN_SHOT_HOLD"] ?? "") ?? 0)
            if phoneCompose {
                let back = app.buttons["new-chat-back"]
                XCTAssertGreaterThanOrEqual(back.frame.minY, anchor.maxY)
                let last = app.buttons[count == 3 ? "new-chat-bot-deploys" : "new-chat-bot-inbox"]
                let top = back.frame.minY
                for _ in 0..<4 where !last.isHittable {
                    let from = back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 5))
                    let to = back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.5))
                    from.press(forDuration: 0.05, thenDragTo: to)
                }
                XCTAssertTrue(last.isHittable)
                XCTAssertLessThan(last.frame.maxY, app.frame.maxY)
                XCTAssertEqual(back.frame.minY, top, accuracy: 1)
            } else {
                app.collectionViews.firstMatch.swipeUp()
                app.collectionViews.firstMatch.swipeUp()
            }
            Thread.sleep(forTimeInterval: 0.8)
            shot(app, "compose-sheet-\(look)-scrolled")
            Thread.sleep(forTimeInterval: Double(ProcessInfo.processInfo.environment["HQN_SHOT_HOLD"] ?? "") ?? 0)
            app.terminate()
        }
    }
}

extension SessionsTests {
    /// The phone welcome screen names the session from More, not from the agent profile.
    @MainActor private func openPhoneNameEditor(_ app: XCUIApplication) -> XCUIElement {
        let more = app.buttons["chat.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        let rename = app.buttons["chat.more.rename"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        let field = app.textViews["rename.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String ?? "", "")
        return field
    }

    @MainActor func testC5_NameChatFromTheEmptyChat() throws {
        let app = launchForAgentCompose(extra: ["-hqn.newChatAsksProject", "NO"])
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        pickComposeScope(app, "research")
        app.buttons["sessions.compose"].tap()
        XCTAssertFalse(app.buttons["new-chat-start"].exists, "no compose menu")
        XCTAssertTrue(app.tables["chat.table"].waitForExistence(timeout: 8), "the new chat")
        if phoneCompose {
            let field = openPhoneNameEditor(app)
            let save = app.buttons["inkbot.title.save"].firstMatch
            XCTAssertTrue(save.exists)
            XCTAssertFalse(save.isEnabled)
            field.tap()
            field.typeText("Hiring plan")
            XCTAssertTrue(save.isEnabled)
            save.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            XCTAssertTrue(waitUntil(5) { self.sessionTitle(app).label.contains("Hiring plan") })
            XCTAssertTrue(waitUntil(8) { self.rpc("session.title").contains { $0["title"] as? String == "Hiring plan" } })
            return
        }
        let name = app.buttons["chat.intro.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "an unnamed chat offers Name Chat")
        XCTAssertEqual(name.label, "Name Chat")
        XCTAssertGreaterThanOrEqual(name.frame.height, 44)
        let info = app.buttons["chat.intro.info"]
        if info.exists { XCTAssertGreaterThan(name.frame.minY, info.frame.maxY, "under the capsules") }
        shot(app, "C5-name-chat-intro")
        name.tap()
        let field = app.textFields["rename.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Name Chat expands inline into a text field")
        XCTAssertEqual(field.value as? String ?? "", field.placeholderValue ?? "", "the field opens empty, not \"New Chat\"")
        let save = app.buttons["chat.intro.name.save"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled, "Save waits for a name")
        shot(app, "C5-name-chat-inline")
        field.typeText("Hiring plan")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(waitUntil(5) { !field.exists }, "the inline field closed")
        XCTAssertTrue(waitUntil(5) { self.sessionTitle(app).label.contains("Hiring plan") }, "the bar shows it at once")
        XCTAssertTrue(waitUntil(8) { self.rpc("session.title").contains { $0["title"] as? String == "Hiring plan" } },
                      "session.title before the first message (\(rpc("session.title")))")
        XCTAssertTrue(waitUntil(5) { !name.exists }, "a named chat drops the shortcut")
        XCTAssertTrue(app.buttons["chat.intro.info"].exists || !info.exists, "the rest of the intro stays")
        shot(app, "C5-named")
    }

    /// Owner 2026-11-22: "Waking up…" over a new chat's intro, the keyboard up, sat right on the intro's name (the
    /// head hidden under the bar). The intro keeps clear of the pill.
    @MainActor func testC5c_WakingUpClearsTheIntro() throws {
        let app = launchForAgentCompose()
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        pickComposeScope(app, "research")
        fixture("/__fixture/fail", ["rpc": "session.resume", "delay": 25, "count": 1])
        app.buttons["sessions.compose"].tap()
        let start = app.buttons["new-chat-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let pill = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Waking up…")).firstMatch
        let intro = app.staticTexts["chat.intro.title"]
        let both = waitUntil(15) { intro.exists && pill.exists }
        shot(app, "C5c-waking-intro")
        XCTAssertTrue(both, "the new chat's intro under Waking up… (intro \(intro.exists), pill \(pill.exists))")
        app.textViews["composer.text"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(pill.exists, "still waking")
        shot(app, "C5c-waking-intro-keyboard")
        // Squeezed by the keys the intro leaves out its face, so the name is its top (12 pt under the pill before).
        let title = app.staticTexts["chat.intro.title"]
        XCTAssertTrue(title.exists, "the intro's name is on screen")
        XCTAssertGreaterThanOrEqual(title.frame.minY, pill.frame.maxY + 20,
                                    "the intro starts clear of the pill (name \(title.frame), pill \(pill.frame))")
    }

    /// The same shortcut in the Desktop Look (screenshots; every look is checked, not just the iOS one).
    @MainActor func testC5b_NameChatInDesktopLook() throws {
        let app = launchForAgentCompose(extra: ["-InkBotDebugDesktopLook", "YES", "-hqn.newChatAsksProject", "NO"])
        XCTAssertTrue(row(app, "s-garden").waitForExistence(timeout: 15))
        pickComposeScope(app, "research")
        app.buttons["sessions.compose"].tap()
        XCTAssertFalse(app.buttons["new-chat-start"].exists, "no compose menu")
        if phoneCompose {
            let field = openPhoneNameEditor(app)
            app.buttons["inkbot.title.close"].firstMatch.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            XCTAssertTrue(rpc("session.title").isEmpty)
            _ = openPhoneNameEditor(app)
            return
        }
        let name = app.buttons["chat.intro.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "an unnamed chat offers Name Chat")
        XCTAssertGreaterThanOrEqual(name.frame.height, 44)
        shot(app, "C5b-name-chat-desktop")
        name.tap()
        let field = app.textFields["rename.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shot(app, "C5b-name-chat-inline-desktop")
        app.buttons["chat.intro.name.cancel"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5), "Cancel keeps it")
    }
}
