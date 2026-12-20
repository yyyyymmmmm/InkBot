import UIKit
import XCTest

/// This tour uses the DEBUG multi-gateway fixture with a demo-only vault and local gateway clients.
/// Run on a disposable simulator. It does not sign in to or reset a real account.
final class InkBotNavigationTests: XCTestCase {
    private var directoryAppearance: String {
        ProcessInfo.processInfo.environment["HQN_TOUR_DARK"] == "1" ? "dark" : "light"
    }

    @MainActor private func launchDirectoryFixture(_ credentialsKey: String) throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        let fixture = try FixtureAccount.load(credentialsKey: credentialsKey)
        guard URL(string: fixture.url)?.host == "127.0.0.1" else { throw XCTSkip("Local fixtures only") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDebugResetAccounts", "YES", "-InkBotDebugAppearance", directoryAppearance,
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment = ["HQN_SIGNIN_URL": fixture.url, "HQN_SIGNIN_USERNAME": fixture.username, "HQN_SIGNIN_PASSWORD": fixture.password]
        app.launch()
        XCTAssertTrue(app.buttons["inkbot.navigation"].firstMatch.waitForExistence(timeout: 40))
        return app
        #endif
    }

    @MainActor private func reportFixture(_ id: String, credentialsKey: String = "HQN_CAP_A") throws -> XCUIApplication {
        let app = try launchDirectoryFixture(credentialsKey)
        app.buttons["inkbot.navigation"].firstMatch.tap()
        if id == "settings" {
            let settings = app.buttons["inkbot.drawer.settings"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            settings.tap()
            return app
        }
        let search = app.textFields["inkbot.drawer.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(id)
        let row = app.cells["inkbot.drawer." + id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        return app
    }

    @MainActor private func taskScreenshot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.5)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor private func reachDirectoryRow(_ row: XCUIElement, in app: XCUIApplication,
                                               file: StaticString = #filePath, line: UInt = #line) {
        _ = row.waitForExistence(timeout: 3)
        for _ in 0..<6 {
            if row.exists && row.isHittable { return }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.exists && row.isHittable, "Directory row out of reach", file: file, line: line)
    }

    @MainActor private func chooseDirectoryTab(_ labels: [String], tabs: XCUIElement, in app: XCUIApplication,
                                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(tabs.waitForExistence(timeout: 8), file: file, line: line)
        let choice = app.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        if !choice.exists && tabs.elementType == .button { tabs.tap() } // Large accessibility sizes use a menu.
        XCTAssertTrue(choice.waitForExistence(timeout: 5), labels.joined(separator: " / "), file: file, line: line)
        choice.tap()
    }

    @MainActor func testUsageOverview() throws {
        let app = try reportFixture("usage", credentialsKey: "HQN_UI_CREDENTIALS")
        let chart = app.descendants(matching: .any)["more-usage.chart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        taskScreenshot(app, "41-usage-overview")
        let period = app.descendants(matching: .any)["more-usage.period"].firstMatch
        period.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertTrue(chart.waitForExistence(timeout: 8))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        taskScreenshot(app, "42-usage-week")
    }

    @MainActor private func openConnectorDirectory() throws -> XCUIApplication {
        let app = try reportFixture("capabilities")
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(item("capabilities.row.connectors").waitForExistence(timeout: 10))
        item("capabilities.row.connectors").tap()
        XCTAssertTrue(item("connector-row-github").waitForExistence(timeout: 12))
        XCTAssertTrue(item("connectors.add").exists)
        XCTAssertTrue(item("capabilities.bot").exists)
        XCTAssertTrue(item("connectors.explore").waitForExistence(timeout: 8))
        return app
    }

    @MainActor func testConnectorDetails() throws {
        let app = try openConnectorDirectory()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(app.buttons["已连接 4"].waitForExistence(timeout: 5))
        taskScreenshot(app, "43-connected")
        item("connector-row-github").tap()
        XCTAssertTrue(item("connector-page-switch").waitForExistence(timeout: 8))
        taskScreenshot(app, "43-connector")
        let disclosure = item("mcp-tools-disclosure")
        XCTAssertTrue(disclosure.waitForExistence(timeout: 10))
        if !disclosure.isHittable { app.swipeUp(velocity: .slow) }
        disclosure.tap()
        taskScreenshot(app, "44-connector-permissions")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let available = app.buttons["可连接"].firstMatch
        XCTAssertTrue(available.waitForExistence(timeout: 5))
        available.tap()
        let tile = item("catalog-tile-notion")
        XCTAssertTrue(tile.waitForExistence(timeout: 8))
        taskScreenshot(app, "44-available")
        if !tile.isHittable { app.swipeUp() }
        tile.tap()
        XCTAssertTrue(item("catalog-app.install").waitForExistence(timeout: 8))
        taskScreenshot(app, "45-connect")
        item("catalog-app.install").tap()
        XCTAssertTrue(item("catalog-app.confirm").waitForExistence(timeout: 8))
        taskScreenshot(app, "45-confirm")
    }

    @MainActor func testConnectorDiscoveryAndSearch() throws {
        let app = try openConnectorDirectory()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        item("connectors.explore").tap()
        let design = item("connectors.category.2")
        XCTAssertTrue(design.waitForExistence(timeout: 8))
        design.tap()
        XCTAssertTrue(item("catalog-row-figma").waitForExistence(timeout: 5))
        XCTAssertFalse(item("catalog-tile-notion").exists)
        taskScreenshot(app, "45-design")
        item("capabilities.search").tap()
        let field = app.searchFields["capabilities.search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("notion")
        XCTAssertTrue(item("catalog-row-notion").waitForExistence(timeout: 5))
        taskScreenshot(app, "45-search")
        field.buttons.firstMatch.tap()
        XCTAssertTrue(design.waitForExistence(timeout: 5))
        XCTAssertFalse(item("catalog-tile-notion").exists)
        item("catalog-connect-figma").tap()
        XCTAssertTrue(item("catalog-app.confirm").waitForExistence(timeout: 8))
        taskScreenshot(app, "45-direct")
    }

    @MainActor func testConnectorDraft() throws {
        let app = try openConnectorDirectory()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        item("connector-row-github").tap()
        let example = item("connector-example.0")
        XCTAssertTrue(example.waitForExistence(timeout: 10))
        XCTAssertTrue(example.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        example.tap()
        let input = app.textViews["composer.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertEqual(input.value as? String, "总结本周合并的代码改动")
        taskScreenshot(app, "45-draft")
    }

    @MainActor func testConnectorAgentPicker() throws {
        let app = try openConnectorDirectory()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        let picker = item("capabilities.bot")
        picker.tap()
        let ivy = app.buttons["Ivy"].firstMatch
        XCTAssertTrue(ivy.waitForExistence(timeout: 5))
        ivy.tap()
        XCTAssertEqual(picker.value as? String, "Ivy")
        XCTAssertTrue(item("connector-row-github").waitForExistence(timeout: 8))
        taskScreenshot(app, "45-ivy")
    }

    @MainActor func testAgentRosterWithoutCapabilityCard() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The phone uses the agent picker in the header")
        let app = try launchDirectoryFixture("HQN_CAP_A")
        let roster = app.collectionViews["bots.list"].firstMatch
        let agent = roster.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'bot-row-' OR identifier BEGINSWITH 'bot-tile-'")).firstMatch
        let capabilityCard = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'bots.member.'")).firstMatch
        let agents = app.tabButton(id: "tab-bots", label: "智能体")
        XCTAssertTrue(agents.waitForExistence(timeout: 8))
        agents.tap()
        XCTAssertTrue(agent.waitForExistence(timeout: 10))
        XCTAssertFalse(capabilityCard.exists)
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 6))
        taskScreenshot(app, "53-members")
        identity.tap()
        let ivy = app.buttons["inkbot.choose.ivy"].firstMatch
        XCTAssertTrue(ivy.waitForExistence(timeout: 5))
        ivy.tap()
        XCTAssertTrue(identity.wait(for: \.label, toEqual: "Ivy", timeout: 5))
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        XCTAssertFalse(capabilityCard.exists)
        taskScreenshot(app, "53-member-selected")
    }

    /// The More pages fixture has configured platforms and an unconfigured Telegram channel.
    @MainActor func testMessagingChannelsDirectory() throws {
        let app = try reportFixture("settings", credentialsKey: "HQN_UI_CREDENTIALS")
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(item("settings.close").waitForExistence(timeout: 8))
        let messaging = item("settings.more.messaging")
        reachDirectoryRow(messaging, in: app)
        messaging.tap()
        let tabs = item("messaging.tabs")
        XCTAssertTrue(tabs.waitForExistence(timeout: 12))
        XCTAssertTrue(item("more.bot-picker").waitForExistence(timeout: 5))
        let added = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "messaging.row.")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 6))
        let addedID = added.identifier
        let telegram = item("messaging.row.telegram")
        XCTAssertFalse(telegram.exists)
        let center = tabs.frame.midY
        taskScreenshot(app, "54-messaging-added")
        chooseDirectoryTab(["可添加", "Available to Add"], tabs: tabs, in: app)
        XCTAssertTrue(telegram.waitForExistence(timeout: 6))
        XCTAssertFalse(item(addedID).exists)
        XCTAssertEqual(tabs.frame.midY, center, accuracy: 1)
        taskScreenshot(app, "54-messaging-available")
        reachDirectoryRow(telegram, in: app)
        telegram.tap()
        XCTAssertTrue(item("messaging.platform.list").waitForExistence(timeout: 8))
        let setup = app.buttons["messaging.telegram.setup"].firstMatch
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        XCTAssertTrue(setup.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["telegram.open"].exists, "Opening details must not start pairing")
        taskScreenshot(app, "54-messaging-telegram")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(telegram.waitForExistence(timeout: 6))
        chooseDirectoryTab(["已添加", "Added"], tabs: tabs, in: app)
        XCTAssertTrue(item(addedID).waitForExistence(timeout: 5))
        XCTAssertFalse(telegram.exists)
    }

    @MainActor func testModelAndProviderDirectory() throws {
        let app = try reportFixture("settings")
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        let row = item("settings.config.model")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("模型与服务商") || row.label.contains("Models & Providers"), row.label)
        taskScreenshot(app, "46-settings")
        reachDirectoryRow(row, in: app)
        row.tap()
        let model = item("main-model.model")
        XCTAssertTrue(model.waitForExistence(timeout: 8))
        XCTAssertTrue(item("provider.anthropic").waitForExistence(timeout: 12))
        taskScreenshot(app, "46-models")
        XCTAssertTrue(model.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        model.tap()
        XCTAssertTrue(item("model-chooser.provider").waitForExistence(timeout: 8))
        let search = item("model-chooser.search")
        let sonnet = item("model-option.claude-sonnet-5")
        let ultra = item("model-option.claude-opus-ultra")
        XCTAssertTrue(sonnet.waitForExistence(timeout: 8))
        XCTAssertTrue(ultra.waitForExistence(timeout: 5))
        taskScreenshot(app, "46-model-chooser")
        search.tap()
        search.typeText("ultra")
        XCTAssertTrue(sonnet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(ultra.exists)
        taskScreenshot(app, "46-model-search")
        let clear = item("model-chooser.clear-search")
        XCTAssertTrue(clear.waitForExistence(timeout: 4))
        clear.tap()
        XCTAssertTrue(sonnet.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(model.waitForExistence(timeout: 6))
        reachDirectoryRow(item("provider.anthropic"), in: app)
        item("provider.anthropic").tap()
        XCTAssertTrue(item("provider-page.on").waitForExistence(timeout: 8))
        taskScreenshot(app, "47-provider")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let all = item("models.all-providers")
        reachDirectoryRow(all, in: app)
        all.tap()
        XCTAssertTrue(item("add-provider.search").waitForExistence(timeout: 8))
        taskScreenshot(app, "48-all")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let custom = item("models.custom-provider")
        reachDirectoryRow(custom, in: app)
        custom.tap()
        let save = item("custom-provider.save")
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertFalse(save.isEnabled, "An incomplete provider cannot be saved")
        XCTAssertTrue(app.secureTextFields["custom-provider.key"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["custom-provider.key"].exists)
        taskScreenshot(app, "49-custom")
    }

    @MainActor func testInstalledAndDiscoverDirectories() throws {
        let app = try reportFixture("capabilities")
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        for (tab, labels, installed) in [("skills", ["发现技能", "Discover Skills"], "skill-row-github-pr"),
                                         ("plugins", ["发现插件", "Discover Plugins"], "plugin-row-kanban")] {
            let row = item("capabilities.row." + tab)
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            let tabs = item("capabilities.\(tab).tabs")
            XCTAssertTrue(tabs.waitForExistence(timeout: 8))
            XCTAssertTrue(app.navigationBars.buttons["capabilities.bot"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(item(installed).waitForExistence(timeout: 12))
            let center = tabs.frame.midY
            taskScreenshot(app, "50-" + tab)
            chooseDirectoryTab(labels, tabs: tabs, in: app)
            XCTAssertTrue(item(installed).waitForNonExistence(timeout: 5))
            let discovery = item(tab == "skills" ? "skill-preview-blender-mcp" : "plugins.find.all")
            XCTAssertTrue(discovery.waitForExistence(timeout: 8))
            XCTAssertEqual(tabs.frame.midY, center, accuracy: 1)
            taskScreenshot(app, "51-" + tab)
            if tab == "skills" {
                reachDirectoryRow(discovery, in: app)
                discovery.tap()
                XCTAssertTrue(item("skill.preview.install").waitForExistence(timeout: 8))
                XCTAssertFalse(app.alerts.firstMatch.exists, "Preview leaves installation up to the user")
                taskScreenshot(app, "52-skill-preview")
                app.navigationBars.buttons.element(boundBy: 0).tap()
                XCTAssertTrue(discovery.waitForExistence(timeout: 5))
            }
            chooseDirectoryTab(["已安装", "Installed"], tabs: tabs, in: app)
            XCTAssertTrue(item(installed).waitForExistence(timeout: 5))
            if tab == "plugins" {
                let plugin = item("plugin-row-web-clipper")
                reachDirectoryRow(plugin, in: app)
                XCTAssertEqual(tabs.frame.midY, center, accuracy: 1)
                plugin.tap()
                XCTAssertTrue(item("plugin-page").waitForExistence(timeout: 8))
                taskScreenshot(app, "52-plugin-detail")
                app.navigationBars.buttons.element(boundBy: 0).tap()
                XCTAssertTrue(tabs.waitForExistence(timeout: 5))
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    @MainActor func testCommonToolsAndChatSettings() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(item("inkbot.navigation").waitForExistence(timeout: 10))
        item("inkbot.navigation").tap()
        let list = app.tables["inkbot.drawer.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let group = item("inkbot.drawer.group.workspace")
        if !group.isHittable { list.swipeUp() }
        XCTAssertTrue(group.waitForExistence(timeout: 4))
        group.tap()
        if !item("inkbot.drawer.quick-actions").isHittable { list.swipeUp() }
        XCTAssertTrue(item("inkbot.drawer.quick-actions").waitForExistence(timeout: 5))
        for id in ["usage", "gateway", "capabilities", "passwords", "terminal"] {
            XCTAssertFalse(item("inkbot.drawer." + id).exists)
        }
        taskScreenshot(app, "slim-drawer")
        item("inkbot.drawer.settings").tap()
        XCTAssertTrue(item("settings.chat-row").waitForExistence(timeout: 5))
        item("settings.chat-row").tap()
        XCTAssertTrue(item("settings.send-while-busy").waitForExistence(timeout: 5))
        XCTAssertTrue(item("settings.open-links-in").exists)
        for id in ["show-file-changes", "session-strip", "message-reactions", "new-chat-asks-project", "clear-models", "tips", "swipe-left.chats"] {
            XCTAssertFalse(item("settings." + id).exists)
        }
        taskScreenshot(app, "slim-chat")
        item("settings.tool-calls").tap()
        XCTAssertTrue(app.navigationBars["工具调用"].waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(item("settings.show-file-changes").waitForExistence(timeout: 5))
        taskScreenshot(app, "slim-tools")
        #endif
    }

    @MainActor func testIdentitySurvivesResumeOnEachHomeTab() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 15))
        for id in ["tab-sessions", "tab-bots", "tab-jobs", "tab-artifacts"] {
            let tab = app.tabBars.buttons[id].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 5), id)
            tab.tap()
            XCTAssertTrue(identity.wait(for: \.isHittable, toEqual: true, timeout: 5), id)
            let label = identity.label
            let bars = app.navigationBars.count
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 3) || app.state == .runningBackgroundSuspended)
            app.activate()
            XCTAssertTrue(identity.wait(for: \.label, toEqual: label, timeout: 5), id)
            XCTAssertTrue(identity.isHittable, id)
            XCTAssertTrue(tab.isSelected, id)
            XCTAssertEqual(app.navigationBars.count, bars, id)
        }
        #endif
    }

    @MainActor func testSettingsRepeatedResume() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(item("inkbot.navigation").waitForExistence(timeout: 15))
        item("inkbot.navigation").tap()
        XCTAssertTrue(item("inkbot.drawer.settings").waitForExistence(timeout: 6))
        item("inkbot.drawer.settings").tap()
        XCTAssertTrue(item("settings.close").waitForExistence(timeout: 6))
        let close = item("settings.close")
        let notifications = item("settings.notifications")
        for delay in [0.0, 0.0, 4.0, 12.0] {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 3) || app.state == .runningBackgroundSuspended)
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            let started = ProcessInfo.processInfo.systemUptime
            app.activate()
            // Activation can return before the sheet accepts hits. Include readiness in the tap budget.
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 1),
                          "Settings did not become interactive after \(delay)s in background")
            notifications.tap()
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 3.0,
                              "Settings stalled on the first tap after Home (background: \(delay)s)")
            XCTAssertTrue(item("notifications.list").waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5),
                          "Wait for the navigation pop to finish before pressing Home again")
        }
        let y = notifications.frame.minY
        app.swipeUp()
        XCTAssertTrue(!notifications.isHittable || notifications.frame.minY < y - 10)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(item("inkbot.drawer.settings").waitForNonExistence(timeout: 3))
        XCTAssertTrue(item("inkbot.navigation").isHittable)
        XCTAssertFalse(app.navigationBars.staticTexts["会话"].firstMatch.exists)
        item("inkbot.navigation").tap()
        XCTAssertTrue(item("inkbot.drawer.settings").waitForExistence(timeout: 3))
        #endif
    }

    @MainActor func testSettingsListAlignment() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(item("inkbot.navigation").waitForExistence(timeout: 15))
        item("inkbot.navigation").tap()
        XCTAssertTrue(item("inkbot.drawer.settings").waitForExistence(timeout: 6))
        item("inkbot.drawer.settings").tap()
        XCTAssertTrue(item("settings.close").waitForExistence(timeout: 6))
        var firstFrame: CGRect?
        for (route, page) in [("capabilities", "capabilities.row.skills"), ("config.safety", "config-page.safety.approvals"),
                              ("config.voice", "config-page.voice.conversation")] {
            let link = item("settings." + route)
            for _ in 0..<5 where !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.isHittable)
            link.tap()
            XCTAssertTrue(item(page).waitForExistence(timeout: 6))
            taskScreenshot(app, "spacing-" + route.replacingOccurrences(of: ".", with: "-"))
            let bar = app.navigationBars.firstMatch
            let cell = app.cells.containing(.any, identifier: page).firstMatch
            XCTAssertTrue(cell.isHittable)
            let frame = cell.frame.offsetBy(dx: 0, dy: -bar.frame.maxY)
            print("Settings geometry", route, frame)
            if let firstFrame {
                XCTAssertEqual(frame.minY, firstFrame.minY, accuracy: 1)
                XCTAssertEqual(frame.minX, firstFrame.minX, accuracy: 1)
            } else { firstFrame = frame }
            bar.buttons.firstMatch.tap()
            XCTAssertTrue(item("settings.close").waitForExistence(timeout: 6))
        }
        #else
        throw XCTSkip("Simulator demo only")
        #endif
    }

    @MainActor func testInkBotAboutDocuments() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(item("inkbot.navigation").waitForExistence(timeout: 12))
        item("inkbot.navigation").tap()
        let settings = item("inkbot.drawer.settings")
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(item("settings.close").waitForExistence(timeout: 6))
        let about = item("settings.about")
        for _ in 0..<7 {
            if about.exists && about.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(about.isHittable)
        XCTAssertTrue(item("settings.help").exists)
        XCTAssertTrue(item("settings.feedback").exists)
        taskScreenshot(app, "inkbot-support")
        item("settings.feedback").tap()
        let submit = item("feedback.submit")
        XCTAssertTrue(submit.waitForExistence(timeout: 6))
        XCTAssertFalse(submit.isEnabled)
        taskScreenshot(app, "inkbot-feedback")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(item("settings.help").waitForExistence(timeout: 6))
        item("settings.help").tap()
        XCTAssertTrue(item("help.connections").waitForExistence(timeout: 6))
        taskScreenshot(app, "inkbot-help")
        let logs = item("help.logs")
        for _ in 0..<3 where !logs.isHittable { app.swipeUp() }
        logs.tap()
        XCTAssertTrue(item("about.detailed-log").waitForExistence(timeout: 5))
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(about.waitForExistence(timeout: 6))
        about.tap()
        XCTAssertTrue(item("about.credits").waitForExistence(timeout: 6))
        XCTAssertTrue(item("about.website").exists)
        for id in ["about.mark", "about.whats-new", "about.rate", "about.feedback", "about.diagnostics"] {
            XCTAssertFalse(item(id).exists)
        }
        taskScreenshot(app, "inkbot-about")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        let privacy = item("about.privacy")
        for _ in 0..<3 where !privacy.isHittable { app.swipeUp() }
        XCTAssertTrue(privacy.isHittable)
        for (key, heading) in [("privacy", "连接与登录"), ("terms", "使用 InkBot")] {
            item("about." + key).tap()
            XCTAssertTrue(app.staticTexts[heading].firstMatch.waitForExistence(timeout: 6))
            taskScreenshot(app, "inkbot-" + key)
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(item("about.privacy").waitForExistence(timeout: 6))
        }
        #else
        throw XCTSkip("Demo simulator only")
        #endif
    }

    @MainActor func testSettingsSearchKeepsDirectoryAndSeparatesClearCancelAndClose() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("iPhone search layout only") }
        let app = try listDemo()
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let settings = app.buttons["inkbot.drawer.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()

        let field = app.searchFields["settings.search"]
        let close = app.buttons["settings.close"]
        let directory = app.buttons["settings.gateway-card"]
        let noResults = app.descendants(matching: .any)["settings.search-empty"].firstMatch
        let cancel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH %@", "Cancel", "取消")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertTrue(close.exists)
        XCTAssertTrue(directory.isHittable)
        XCTAssertGreaterThan(field.frame.midY, close.frame.midY, "Search is below the normal navigation bar")
        for _ in 0..<2 {
            field.tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 4))
            XCTAssertFalse(close.exists, "Only search's Cancel is offered while focused")
            XCTAssertTrue(directory.isHittable, "Focusing an empty search must not discard the settings directory")
            XCTAssertFalse(noResults.exists)
            field.typeText("zzzzzz")
            XCTAssertTrue(noResults.waitForExistence(timeout: 4))
            XCTAssertFalse(directory.isHittable)

            let clear = field.buttons.firstMatch
            XCTAssertTrue(clear.waitForExistence(timeout: 3), "The native field exposes a separate clear action")
            clear.tap()
            XCTAssertTrue(noResults.waitForNonExistence(timeout: 4))
            XCTAssertTrue(directory.isHittable, "Clearing the query restores the full list")
            XCTAssertTrue(cancel.exists, "Clearing text must not end search")
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 4))
            XCTAssertTrue(field.isHittable, "Cancelling search returns to Settings instead of closing it")
            XCTAssertTrue(close.isHittable)
        }
    }

    @MainActor func testSettingsSheetReturnsToDrawer() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let menu = app.buttons["inkbot.navigation"].firstMatch
        if !menu.waitForExistence(timeout: 6), app.buttons["pane.navigationToggle"].firstMatch.exists {
            throw XCTSkip("Phone drawer only")
        }
        XCTAssertTrue(menu.exists)
        menu.tap()
        let settings = app.buttons["inkbot.drawer.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let close = app.buttons["settings.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Settings sheet"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        close.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        #endif
    }

    @MainActor func testLanguagePreferenceSurvivesRelaunch() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES"]
        func openSettings() throws {
            app.launch()
            let drawer = app.buttons["inkbot.navigation"].firstMatch
            if !drawer.waitForExistence(timeout: 8) { throw XCTSkip("Phone drawer only") }
            drawer.tap()
            let settings = app.buttons["inkbot.drawer.settings"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            settings.tap()
            XCTAssertTrue(app.buttons["settings.language"].firstMatch.waitForExistence(timeout: 8))
        }
        func choose(_ title: String) {
            app.buttons["settings.language"].firstMatch.tap()
            let item = app.buttons[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 4))
            item.tap()
            Thread.sleep(forTimeInterval: 0.8)
            app.terminate()
        }
        try openSettings()
        choose("English")
        try openSettings()
        XCTAssertTrue(app.buttons["settings.appearance-row"].firstMatch.label.contains("Appearance"))
        choose("简体中文")
        try openSettings()
        XCTAssertTrue(app.buttons["settings.appearance-row"].firstMatch.label.contains("外观"))
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "18-language"
        image.lifetime = .keepAlways
        add(image)
        choose("跟随系统")
        #endif
    }

    @MainActor func testAppearanceAndIconPreview() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDebugAppearance", "light", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.lifetime = .keepAlways
            image.name = name
            add(image)
        }
        let phone = app.buttons["inkbot.navigation"].firstMatch
        if !phone.waitForExistence(timeout: 4), app.buttons["pane.navigationToggle"].firstMatch.exists {
            throw XCTSkip("Phone drawer only")
        }
        XCTAssertTrue(phone.waitForExistence(timeout: 5))
        phone.tap()
        let settings = app.buttons["inkbot.drawer.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let notifications = app.buttons["settings.notifications"].firstMatch
        XCTAssertTrue(notifications.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 0.5)
        capture("06-settings")
        notifications.tap()
        XCTAssertTrue(app.descendants(matching: .any)["notifications.list"].firstMatch.waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.5)
        capture("07-notifications")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.inkBotOpenAppearance(timeout: 8))
        Thread.sleep(forTimeInterval: 0.7)
        capture("08-appearance")
        XCTAssertFalse(app.buttons["appearance.customColors"].exists)
        XCTAssertFalse(app.buttons["settings.theme-row"].exists)
        for id in ["inkbot", "terracotta", "lagoon", "plumInk"] {
            XCTAssertFalse(app.buttons["appearance.theme." + id].exists)
        }
        for id in ["notion", "github", "codex", "claude", "vscode", "deepseek", "paper", "ios"] {
            let choice = app.inkBotAppearance(app.buttons["appearance.theme." + id].firstMatch)
            XCTAssertTrue(choice.isHittable, id)
            choice.tap()
            XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 5), id)
            if ["claude", "deepseek", "paper", "ios"].contains(id) { capture("08-" + id) }
        }
        XCTAssertFalse(app.switches["appearance.replyBubbles"].exists)
        XCTAssertFalse(app.staticTexts["回复气泡"].exists)
        XCTAssertFalse(app.buttons["appearance.advanced"].exists)
        let iconRow = app.inkBotAppearance(app.buttons["settings.app-icon"].firstMatch)
        XCTAssertTrue(iconRow.isHittable)
        for id in ["theme.replyBubbles", "theme.density", "settings.tab-order", "settings.appearance-reset"] {
            XCTAssertFalse(app.descendants(matching: .any)[id].firstMatch.exists, id)
        }
        capture("08-controls")
        iconRow.tap()
        let option = app.buttons["appearance.icon.wingBot"].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.6)
        capture("09-icons")
        option.tap()
        Thread.sleep(forTimeInterval: 0.9)
        XCTAssertTrue(option.isSelected)
        capture("10-wing-bot")
        XCTAssertTrue(app.buttons["appearance.applyIcon"].firstMatch.isEnabled)
        #endif
    }

    @MainActor func testDarkDrawerGeometry() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone drawer")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDebugAppearance", "dark", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let menu = app.buttons["inkbot.navigation"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        func shot(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        let y = menu.frame.midY
        shot("15-dark-closed")
        menu.tap()
        let front = app.buttons["inkbot.drawer.front"].firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.45)
        shot("16-dark-open")
        XCTAssertEqual(front.frame.minY, app.frame.minY, accuracy: 1)
        XCTAssertEqual(front.frame.height, app.frame.height, accuracy: 1)
        XCTAssertEqual(front.frame.minX, app.frame.width * 0.79, accuracy: 1)
        let rows = app.descendants(matching: .any)
        let first = rows["inkbot.drawer.tab.1"].firstMatch
        let second = rows["inkbot.drawer.tab.0"].firstMatch
        XCTAssertEqual(second.frame.minY - first.frame.minY, 44, accuracy: 1)
        XCTAssertFalse(rows["inkbot.drawer.group.tools"].exists)
        XCTAssertFalse(rows["inkbot.drawer.group.search"].exists)
        XCTAssertFalse(rows["inkbot.drawer.searchAll"].exists)
        XCTAssertTrue(app.textFields["inkbot.drawer.search"].firstMatch.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertEqual(menu.frame.midY, y, accuracy: 1)
        #endif
    }

    @MainActor func testSoftScrollEdges() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone edge treatment")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDebugAppearance", "light", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let list = app.collectionViews["sessions.list"].firstMatch
        if !list.waitForExistence(timeout: 3) {
            app.tabButton(id: "tab-sessions", label: "会话").tap()
        }
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: 8))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.42))
        lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.25)
        Thread.sleep(forTimeInterval: 0.45)
        let compact = app.buttons["inkbot.identity"].firstMatch
        XCTAssertEqual(compact.frame.height, 44, accuracy: 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        shot.name = "13-soft-edge"
        add(shot)
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let footer = app.buttons["inkbot.drawer.settings"].firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
        let bottom = footer.frame.maxY
        let title = app.staticTexts["inkbot.drawer.title"].firstMatch
        let top = title.frame.minY
        let drawerList = app.tables["inkbot.drawer.list"].firstMatch
        XCTAssertEqual(drawerList.frame.minY, title.frame.maxY, accuracy: 1)
        // The default six recent chats fit without scrolling. Expand Tools to exercise a long list.
        let tools = drawerList.descendants(matching: .any)["inkbot.drawer.group.workspace"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 4))
        if !tools.isHittable { drawerList.swipeUp() }
        tools.tap()
        drawerList.swipeDown()
        let recent = drawerList.descendants(matching: .any)["inkbot.drawer.group.recent"].firstMatch
        let row = drawerList.cells["inkbot.drawer.tab.0"].firstMatch
        XCTAssertTrue(recent.isHittable)
        XCTAssertTrue(row.isHittable)
        let rowY = row.frame.minY
        let groupState = recent.value as? String
        // Start on a real section button after it begins tracking, not an arbitrary
        // fraction of the table that can land on a different control across phones.
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = recent.coordinate(withNormalizedOffset: center)
        let end = row.coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        Thread.sleep(forTimeInterval: 0.35)
        XCTAssertEqual(footer.frame.maxY, bottom, accuracy: 1)
        XCTAssertEqual(title.frame.minY, top, accuracy: 1)
        let drawer = XCTAttachment(screenshot: app.screenshot())
        drawer.lifetime = .keepAlways
        drawer.name = "14-drawer-edge"
        add(drawer)
        XCTAssertTrue(!row.exists || row.frame.minY < rowY - 20, "Dragging a section button should scroll its list")
        XCTAssertEqual(recent.value as? String, groupState, "A drag must not fold the section")
        #endif
    }

    @MainActor func testTaskBottomEdgeAfterLibrary() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone tab bar")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotLongTaskList", "YES", "-InkBotDebugAppearance", "light",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let library = app.tabButton(id: "tab-artifacts", label: "资料库")
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        let tasks = app.tabButton(id: "tab-jobs", label: "任务")
        let list = app.tables["inkbot.tasks"].firstMatch
        for name in ["21-tasks-edge", "22-tasks-edge-return"] {
            library.tap()
            tasks.tap()
            XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: 8))
            XCTAssertGreaterThan(list.cells.count, 14)
            XCTAssertEqual(list.frame.maxY, app.frame.maxY, accuracy: 1)
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.68))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.42))
            lower.press(forDuration: 0.1, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.45)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        #endif
    }

    #if targetEnvironment(simulator)
    @MainActor private func openDemoTasks(readOnly: Bool = false) throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone layout")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if readOnly { app.launchArguments += ["-InkBotPagesReadOnly", "YES"] }
        app.launch()
        let tasks = app.tabButton(id: "tab-jobs", label: "任务")
        XCTAssertTrue(tasks.waitForExistence(timeout: 8))
        tasks.tap()
        return app
    }

    @MainActor func testTaskOverviewReturnsWithoutPlugin() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone task overview")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDemoMissingTasksPlugin", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let tab = app.tabButton(id: "tab-jobs", label: "任务")
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let schedule = app.cells["inkbot.schedule.default|demo-brief"].firstMatch
        let suggestion = app.cells["inkbot.tasks.recommendation.morning-brief"].firstMatch
        XCTAssertTrue(schedule.waitForExistence(timeout: 10))
        XCTAssertFalse(suggestion.exists)
        let y = schedule.frame.minY
        taskScreenshot(app, "24-task-overview")
        schedule.tap()
        let detail = app.descendants(matching: .any)["job.detail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["job.edit"].firstMatch.exists)
        taskScreenshot(app, "25-task-details")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 8))
        XCTAssertTrue(schedule.waitForExistence(timeout: 8))
        XCTAssertFalse(suggestion.exists)
        XCTAssertFalse(app.collectionViews["jobs.list"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "plugin not found")).firstMatch.exists)
        taskScreenshot(app, "26-task-return")
        XCTAssertEqual(schedule.frame.minY, y, accuracy: 2)
    }

    @MainActor func testReadOnlyTaskViewer() throws {
        let app = try openDemoTasks(readOnly: true)
        let row = app.cells["inkbot.schedule.default|demo-brief"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["job.detail"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["job.editor.more"].exists)
        XCTAssertFalse(app.buttons["job.editor.save"].exists)
        for id in ["job.edit", "job.run", "job.pause", "job.delete"] {
            XCTAssertFalse(app.buttons[id].exists)
        }
        taskScreenshot(app, "27-read-only")
    }

    @MainActor func testTaskEditAndSave() throws {
        let app = try openDemoTasks()
        let row = app.cells["inkbot.schedule.default|demo-brief"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        app.buttons["job.edit"].firstMatch.tap()
        let more = app.buttons["job.editor.more"].firstMatch
        let save = app.buttons["job.editor.save"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        let name = app.textFields["job.editor.name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" QA")
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        XCTAssertFalse(more.exists)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["job.edit"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["job.edit"].firstMatch.tap()
        XCTAssertTrue(more.waitForExistence(timeout: 6))
        XCTAssertTrue((name.value as? String)?.contains("QA") == true)
        more.tap()
        let run = app.buttons["job.editor.run"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["job.editor.pause"].exists)
        XCTAssertTrue(app.buttons["job.editor.delete"].exists)
        taskScreenshot(app, "28-task-actions")
        run.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor private func workDemo(library: Bool, files: Bool = false, appearance: String = "light") throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone work pages")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotWorkReview", "YES",
                               "-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN","-InkBotDebugAppearance",appearance]
        if files { app.launchArguments += ["-InkBotFileReview", "YES"] }
        app.launch()
        app.tabButton(id: library ? "tab-artifacts" : "tab-jobs", label: library ? "资料库" : "任务").tap()
        let first = library ? "artifact-row-产品周报.md" : "inkbot.schedule.default|demo-brief"
        XCTAssertTrue(app.cells[first].firstMatch.waitForExistence(timeout: 14))
        return app
        #else
        throw XCTSkip("Demo only")
        #endif
    }

    @MainActor func testFileLandingPage() throws {
        let app = try workDemo(library: true, files: true)
        let close = app.buttons["file.close"].firstMatch
        let open = app.cells["artifact-row-产品周报.md"].firstMatch
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["file.more"].firstMatch.waitForExistence(timeout: 8))
        taskScreenshot(app, "file-markdown")
        app.buttons["file.more"].firstMatch.tap()
        XCTAssertTrue(app.buttons["file.share"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["file.save"].firstMatch.exists)
        XCTAssertTrue(app.buttons["file.process"].firstMatch.exists)
        let source = app.buttons["file.source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        taskScreenshot(app, "file-options")
        source.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor func testFileTransferStates() throws {
        let app = try workDemo(library: true, files: true)
        let close = app.buttons["file.close"].firstMatch
        let action = app.buttons["file.action"].firstMatch
        let status = app.staticTexts["file.status"].firstMatch
        func show(_ name: String) {
            let cell = app.cells["artifact-row-" + name].firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 5))
            cell.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 5))
        }
        show("十二月工作计划.xlsx")
        XCTAssertTrue(action.wait(for: \.label, toEqual: "取消", timeout: 6))
        XCTAssertTrue(status.label.contains("正在下载"))
        taskScreenshot(app, "file-large")
        action.tap()
        XCTAssertTrue(status.wait(for: \.label, toEqual: "已取消", timeout: 4))
        taskScreenshot(app, "file-cancel")
        close.tap()
        show("智能硬件行业发展趋势与用户调研分析报告.pdf")
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        taskScreenshot(app, "file-failure")
        action.tap()
        XCTAssertTrue(app.buttons["file.more"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["file.pdf"].firstMatch.waitForExistence(timeout: 8))
        taskScreenshot(app, "file-recovered")
        close.tap()
        show("工作归档.zip")
        let save = app.buttons["file.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        XCTAssertEqual(save.label, "保存")
        XCTAssertFalse(app.buttons["file.share"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["file.transfer.size"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(status.label, "无法预览")
        taskScreenshot(app, "file-archive")
        app.buttons["file.more"].firstMatch.tap()
        XCTAssertTrue(app.buttons["file.share"].firstMatch.waitForExistence(timeout: 4))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        close.tap()
        XCTAssertTrue(app.cells["artifact-row-产品周报.md"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testFileWorkspace() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone only")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotWorkReview", "YES",
                               "-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN","-InkBotDebugAppearance","light",
                               "-InkBotFileReview","YES","-InkBotWorkspaceReview","YES"]
        app.launch()
        let table = app.tables["more.files"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        let file = table.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "产品周报")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 6))
        file.tap()
        XCTAssertTrue(app.buttons["file.more"].firstMatch.waitForExistence(timeout: 8))
        taskScreenshot(app, "file-workspace")
        app.buttons["file.close"].firstMatch.tap()
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        #endif
    }

    @MainActor func testFileChat() throws {
        let app = try workDemo(library: true, files: true)
        app.cells["artifact-row-产品周报.md"].firstMatch.tap()
        let more = app.buttons["file.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        app.buttons["file.source"].firstMatch.tap()
        let chat = app.tables["chat.table"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 8))
        taskScreenshot(app, "file-from-chat")
        let file = chat.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "产品周报")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 6))
        file.tap()
        XCTAssertTrue(app.buttons["file.more"].firstMatch.waitForExistence(timeout: 8))
        taskScreenshot(app, "file-chat")
        more.tap()
        app.buttons["file.process"].firstMatch.tap()
        XCTAssertTrue(chat.waitForExistence(timeout: 6))
    }

    @MainActor func testWorkEmptyPages() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone work pages")
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotEmptyWorkReview", "YES",
                               "-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN","-InkBotDebugAppearance","light"]
        app.launch()
        app.tabButton(id: "tab-jobs", label: "任务").tap()
        let create = app.buttons["新建定时任务"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 14))
        taskScreenshot(app, "work-empty")
        app.tabButton(id: "tab-artifacts", label: "资料库").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "会话里生成的文件和链接")).firstMatch.waitForExistence(timeout: 14))
        taskScreenshot(app, "library-empty")
        #endif
    }

    @MainActor func testWorkDocumentPreview() throws {
        let app = try workDemo(library: true, files: true)
        let row = app.cells["artifact-row-产品周报.md"].firstMatch
        row.tap()
        XCTAssertTrue(app.buttons["file.more"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["file.close"].firstMatch.tap()
        app.buttons["inkbot.library.filter"].firstMatch.tap()
        app.buttons["inkbot.library.layout"].firstMatch.tap()
        XCTAssertLessThan(row.frame.width, app.frame.width / 2)
        taskScreenshot(app, "library-preview")
        app.buttons["inkbot.library.filter"].firstMatch.tap()
        app.buttons["inkbot.library.layout"].firstMatch.tap()
    }

    @MainActor func testWorkDashboard() throws {
        let app = try workDemo(library: false)
        let active = app.cells["inkbot.schedule.default|demo-running"].firstMatch
        let issue = app.cells["inkbot.schedule.default|demo-error"].firstMatch
        taskScreenshot(app, "44-work-dashboard")
        XCTAssertTrue(active.exists && issue.exists)
        let strip = app.segmentedControls["inkbot.tasks.status"].firstMatch
        XCTAssertEqual(strip.buttons.allElementsBoundByIndex.map(\.label), ["已开启", "已暂停", "已结束"])
        for id in ["attention", "running", "today", "upcoming", "recent"] {
            XCTAssertFalse(app.buttons["inkbot.group." + id].exists)
        }
        let daily = app.cells["inkbot.schedule.default|demo-brief"].firstMatch
        XCTAssertLessThan(issue.frame.minY, active.frame.minY)
        XCTAssertLessThan(active.frame.minY, daily.frame.minY)
        XCTAssertFalse(app.cells["inkbot.completed.default|demo-brief"].exists)
        XCTAssertFalse(app.cells["inkbot.tasks.recommendation.morning-brief"].exists)
        strip.buttons["已暂停"].tap()
        XCTAssertTrue(app.cells["inkbot.schedule.default|demo-paused"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(active.exists)
        strip.buttons["已结束"].tap()
        XCTAssertTrue(app.cells["inkbot.completed.default|demo-ended"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.cells["inkbot.completed.default|demo-brief"].exists)
        taskScreenshot(app, "46-work-history")
        strip.buttons["已开启"].tap()
        daily.swipeLeft()
        XCTAssertTrue(app.buttons["暂停"].firstMatch.waitForExistence(timeout: 3))
        taskScreenshot(app, "work-actions")
    }

    @MainActor func testTaskDarkMode() throws {
        let app = try workDemo(library: false, appearance: "dark")
        taskScreenshot(app, "dark-list")
        app.cells["inkbot.schedule.default|demo-brief"].firstMatch.tap()
        let history = app.buttons["job.run-row.demo-brief-run"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        taskScreenshot(app, "dark-detail")
        history.tap()
        XCTAssertTrue(app.buttons["job.result.chat"].firstMatch.waitForExistence(timeout: 8))
        taskScreenshot(app, "dark-result")
    }

    @MainActor func testWorkScheduling() throws {
        let app = try workDemo(library: false)
        app.buttons["inkbot.tasks.new"].firstMatch.tap()
        app.buttons["inkbot.tasks.custom"].firstMatch.tap()
        let prompt = app.descendants(matching: .any)["job.editor.prompt"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
        prompt.tap()
        prompt.typeText("Otto daily 09:15 report")
        let apply = app.buttons["job.editor.interpret"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 6))
        XCTAssertTrue(apply.label.contains("15"))
        apply.tap()
        taskScreenshot(app, "work-draft")
        XCTAssertTrue(app.buttons["job.editor.save"].firstMatch.exists)
    }

    @MainActor func testLibraryCategoryPills() throws {
        let app = try workDemo(library: true, files: true)
        let heading = app.staticTexts["inkbot.library.heading"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["今天"].exists)
        let bar = app.segmentedControls["inkbot.library.categories"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let titles = ["全部", "图片", "文件", "链接", "其他"]
        XCTAssertEqual(bar.buttons.allElementsBoundByIndex.map(\.label), titles)
        taskScreenshot(app, "41-library-categories")
        let document = app.cells["artifact-row-产品周报.md"].firstMatch
        let sheet = app.cells["artifact-row-十二月工作计划.xlsx"].firstMatch
        let archive = app.cells["artifact-row-工作归档.zip"].firstMatch
        bar.buttons["文件"].tap()
        XCTAssertTrue(document.waitForExistence(timeout: 4))
        XCTAssertTrue(sheet.waitForExistence(timeout: 4))
        XCTAssertFalse(archive.exists)
        XCTAssertFalse(app.buttons["inkbot.library.clear"].exists)
        taskScreenshot(app, "42-library-files")
        bar.buttons["其他"].tap()
        XCTAssertTrue(archive.waitForExistence(timeout: 4))
        XCTAssertFalse(document.exists)
        XCTAssertFalse(sheet.exists)
        XCTAssertFalse(app.buttons["inkbot.library.clear"].exists)
        taskScreenshot(app, "43-library-other")
        for title in ["图片", "链接"] {
            bar.buttons[title].tap()
            XCTAssertTrue(bar.buttons[title].isSelected)
            XCTAssertFalse(archive.exists)
            XCTAssertFalse(document.exists)
            XCTAssertEqual(bar.buttons.allElementsBoundByIndex.map(\.label), titles)
        }
        bar.buttons["全部"].tap()
        XCTAssertTrue(document.waitForExistence(timeout: 4))
        XCTAssertTrue(sheet.exists)
        XCTAssertTrue(archive.exists)
    }

    @MainActor func testLibraryLayoutSwipe() throws {
        let app = try workDemo(library: true)
        let row = app.cells["artifact-row-产品周报.md"].firstMatch
        let gridInitially = row.frame.width < app.frame.width * 0.75
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.41))
        for offset in [-128.0, 128.0] {
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: offset, dy: 0)))
            let grid = (offset < 0) != gridInitially
            XCTAssertEqual(row.frame.width < app.frame.width * 0.75, grid)
            taskScreenshot(app, grid ? "39-grid-swipe" : "40-list-swipe")
        }
    }

    @MainActor func testComposerPlaneSend() throws {
        let app = try listDemo()
        app.cells["session-row-demo-chat-0"].firstMatch.tap()
        let input = app.textViews["composer.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("Motion preview")
        let send = app.buttons["composer.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        taskScreenshot(app, "motion-ready")
        send.tap()
        let outgoing = app.tables["chat.table"].descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Motion preview")).firstMatch
        XCTAssertTrue(outgoing.waitForExistence(timeout: 8))
        taskScreenshot(app, "motion-sent")
    }

    @MainActor func testWideTableStaysInReplyAndExpands() throws {
        let app = try listDemo(["-InkBotConversationPreview", "YES", "-InkBotWidthTest", "YES"])
        app.cells["session-row-demo-thread-0"].firstMatch.tap()
        let expand = app.buttons["chat.table.expand"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        XCTAssertTrue(expand.isHittable)
        XCTAssertLessThanOrEqual(expand.frame.maxX, 16 + floor((app.frame.width - 32) * 0.88))
        taskScreenshot(app, "WidthTable")
        expand.tap()
        XCTAssertTrue(app.descendants(matching: .any)["table.sheet.contents"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testFeatherConversation() throws {
        let app = try listDemo(["-InkBotConversationPreview", "YES"])
        let row = app.cells["session-row-demo-thread-0"].firstMatch
        let last = row.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "新增用户")).firstMatch
        let mine = app.cells["session-row-demo-thread-1"].descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "我：只保留")).firstMatch
        taskScreenshot(app, "FeatherSessions")
        XCTAssertTrue(last.waitForExistence(timeout: 5) || row.label.contains("新增用户"))
        XCTAssertTrue(mine.waitForExistence(timeout: 5) || app.cells["session-row-demo-thread-1"].label.contains("我：只保留"))
        row.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8))
        let identity = app.buttons["inkbot.identity"].firstMatch
        let visible = identity.waitForExistence(timeout: 4)
        taskScreenshot(app, "FeatherChat")
        XCTAssertTrue(visible)
        XCTAssertEqual(identity.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertTrue(identity.frame.minY > 0)
        XCTAssertLessThan(identity.frame.minY, 100)
        XCTAssertTrue(identity.isHittable)
        let position = XCTAttachment(string: identity.debugDescription)
        position.name = "IdentityGeometry"
        position.lifetime = .keepAlways
        add(position)
        XCTAssertTrue(app.buttons["chat.more"].exists)
        XCTAssertFalse(app.buttons["chat.voiceCall"].exists)
    }

    @MainActor func testAdaptiveChatInput() throws {
        let app = try listDemo()
        app.cells["session-row-demo-chat-0"].firstMatch.tap()
        let input = app.textViews["composer.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        // The demo restores drafts between launches, including after an interrupted test.
        if app.buttons["composer.send"].exists {
            input.tap()
            input.typeKey("a", modifierFlags: .command)
            input.typeText(XCUIKeyboardKey.delete.rawValue)
        }
        XCTAssertTrue(app.buttons["composer.mic"].waitForExistence(timeout: 5))
        let talk = app.buttons["composer.talk"].firstMatch
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chat.voiceCall"].exists)
        XCTAssertLessThanOrEqual(app.buttons["composer.mic"].frame.maxX, talk.frame.minX + 1)
        XCTAssertTrue(app.buttons["chat.intro.starter.0"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chat.intro.talk"].exists)
        XCTAssertFalse(app.buttons["memo.tip.close"].waitForExistence(timeout: 2))
        taskScreenshot(app, "composer-idle")
        input.tap()
        input.typeText("Draft")
        let send = app.buttons["composer.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["composer.mic"].exists)
        XCTAssertFalse(talk.exists)
        XCTAssertLessThanOrEqual(input.frame.maxX, app.buttons["composer.mic"].frame.minX + 1)
        let single = input.frame
        taskScreenshot(app, "composer-short")
        input.typeText(" for the next meeting. Please summarize the decisions and the next steps.")
        XCTAssertGreaterThan(input.frame.width, single.width)
        XCTAssertGreaterThan(input.frame.height, single.height)
        taskScreenshot(app, "composer-multiline")
        input.typeText(String(repeating: " More detail for this paragraph.", count: 12))
        let resize = app.buttons["composer.resize"].firstMatch
        XCTAssertTrue(resize.waitForExistence(timeout: 5))
        let capped = input.frame.height
        resize.tap()
        XCTAssertGreaterThan(input.frame.height, capped)
        let plus = app.buttons["composer.plus"].firstMatch
        XCTAssertTrue(plus.isHittable)
        XCTAssertLessThanOrEqual(input.frame.maxY, resize.frame.minY + 2)
        XCTAssertEqual(plus.frame.midY, resize.frame.midY, accuracy: 2)
        taskScreenshot(app, "composer-expanded")
        resize.tap()
        XCTAssertEqual(input.frame.height, capped, accuracy: 2)
        app.buttons["composer.plus"].firstMatch.tap()
        XCTAssertTrue(app.buttons["composer.plus.files"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["composer.plus.photos"].exists)
        XCTAssertFalse(app.buttons["composer.plus.dictate"].exists, "dictation is not an entry in the Add panel")
        XCTAssertFalse(app.buttons["composer.plus.talk"].exists)
        XCTAssertFalse(app.buttons["composer.plus.memo"].exists)
    }

    @MainActor func testChatActionPlacement() throws {
        let app = try listDemo()
        app.cells["session-row-demo-chat-0"].firstMatch.tap()
        let more = app.buttons["chat.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        XCTAssertTrue(app.buttons["chat.more.newChat"].firstMatch.waitForExistence(timeout: 5))
        for id in ["chat.more.info", "chat.more.pin", "chat.menu.read-replies", "Tool Calls"] {
            XCTAssertFalse(app.buttons[id].exists, id)
        }
        XCTAssertTrue(app.buttons["chat.voiceCall"].exists)
        taskScreenshot(app, "37-chat-actions")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.75)).tap()
        app.buttons["composer.plus"].firstMatch.tap()
        XCTAssertTrue(app.buttons["composer.plus.files"].firstMatch.waitForExistence(timeout: 6))
        for id in ["composer.plus.link", "composer.plus.commands", "composer.plus.prompts", "chat.more.browser", "最新截图"] {
            XCTAssertFalse(app.buttons[id].exists, id)
        }
        taskScreenshot(app, "38-chat-attachments")
    }

    @MainActor func testDrawerQuickActionsWithoutDashboard() throws {
        let app = try workDemo(library: true)
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertFalse(item("tile.new").exists)
        item("inkbot.navigation").tap()
        let list = app.tables["inkbot.drawer.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let quick = item("inkbot.drawer.quick-actions")
        if !quick.exists {
            let group = item("inkbot.drawer.group.workspace")
            if !group.isHittable { list.swipeUp() }
            group.tap()
        }
        if !quick.isHittable { list.swipeUp() }
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
        XCTAssertFalse(item("inkbot.drawer.pinned").exists)
        quick.tap()
        XCTAssertTrue(item("quick-actions.grid").waitForExistence(timeout: 8))
        taskScreenshot(app, "45-quick-actions")
        item("quick-actions.add").tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["磁贴"].exists)
        taskScreenshot(app, "46-actions-gallery")
    }

    @MainActor func testLibraryPinsAndUnpinsFileWithoutTileControls() throws {
        let app = try workDemo(library: true)
        let library = app.collectionViews["artifacts.list"].firstMatch
        let files = library.cells.matching(identifier: "artifact-row-十二月工作计划.xlsx")
        let file = files.firstMatch
        let newer = library.cells["artifact-row-产品周报.md"].firstMatch
        let pinned = library.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "已固定")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        XCTAssertTrue(newer.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tile.new"].exists)
        XCTAssertGreaterThan(file.frame.minY, newer.frame.minY)

        file.press(forDuration: 0.9)
        let pin = app.buttons["artifact.pin"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        pin.tap()
        XCTAssertTrue(pin.waitForNonExistence(timeout: 5))
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
        taskScreenshot(app, "library-pinned")
        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(newer.exists)
        XCTAssertLessThan(pinned.frame.minY, file.frame.minY)
        XCTAssertLessThan(file.frame.minY, newer.frame.minY)

        file.press(forDuration: 0.9)
        let unpin = app.buttons["artifact.unpin"].firstMatch
        XCTAssertTrue(unpin.waitForExistence(timeout: 5))
        unpin.tap()
        XCTAssertTrue(unpin.waitForNonExistence(timeout: 5))
        XCTAssertTrue(pinned.waitForNonExistence(timeout: 5))
        XCTAssertEqual(files.count, 1, "Unpinning must keep the original file")
        XCTAssertTrue(newer.exists)
        XCTAssertGreaterThan(file.frame.minY, newer.frame.minY)
    }

    @MainActor func testWorkLibrary() throws {
        let app = try workDemo(library: true)
        let row = app.cells["artifact-row-产品周报.md"].firstMatch
        let sheet = app.cells["artifact-row-十二月工作计划.xlsx"].firstMatch
        let more = app.buttons["inkbot.library.filter"].firstMatch
        let layout = app.buttons["inkbot.library.layout"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let initialWidth = row.frame.width
        let startedInGrid = initialWidth < app.frame.width / 2
        func checkLayout(grid: Bool) {
            taskScreenshot(app, grid ? "library-grid" : "library-list")
            XCTAssertTrue(row.exists && sheet.exists)
            if grid {
                XCTAssertLessThan(row.frame.width, app.frame.width / 2)
            } else {
                XCTAssertGreaterThan(row.frame.width, app.frame.width * 0.75)
            }
        }
        checkLayout(grid: startedInGrid)
        let searches = app.buttons.matching(identifier: "artifacts.search")
        let search = searches.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        XCTAssertTrue(search.isHittable && more.isHittable)
        XCTAssertEqual(searches.count, 1)
        XCTAssertEqual(search.label, "搜索")
        XCTAssertEqual(search.frame.maxX, more.frame.minX, accuracy: 1)
        XCTAssertEqual(search.frame.midY, more.frame.midY, accuracy: 1)
        XCTAssertGreaterThanOrEqual(search.frame.width, 44)
        XCTAssertGreaterThanOrEqual(more.frame.width, 44)
        search.tap()
        let field = app.searchFields["artifacts.search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(".md")
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 4))
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))

        more.tap()
        let select = app.buttons["library.select"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 4))
        XCTAssertTrue(layout.exists)
        XCTAssertEqual(select.label, "选择")
        XCTAssertEqual(layout.label, startedInGrid ? "列表" : "网格")
        XCTAssertLessThan(select.frame.midY, layout.frame.midY)
        XCTAssertFalse(app.buttons["inkbot.search.inkbot.library.filter"].exists)
        XCTAssertFalse(app.buttons["library.filterFiles"].exists)
        taskScreenshot(app, "34-library-more")
        layout.tap()
        XCTAssertTrue(layout.waitForNonExistence(timeout: 5))
        checkLayout(grid: !startedInGrid)
        more.tap()
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        layout.tap()
        XCTAssertTrue(layout.waitForNonExistence(timeout: 5))
        XCTAssertEqual(row.frame.width, initialWidth, accuracy: 1)

        row.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["artifact.pin"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["打开"].exists)
        for removed in ["library.details", "library.add", "复制路径", "分享…", "分享"] {
            XCTAssertFalse(app.buttons[removed].exists, removed)
        }
        taskScreenshot(app, "library-menu")
    }

    @MainActor func testWorkLibrarySelectionAndDraft() throws {
        let app = try workDemo(library: true)
        let row = app.cells["artifact-row-产品周报.md"].firstMatch
        let plan = app.cells["artifact-row-十二月工作计划.xlsx"].firstMatch
        let selectAll = app.buttons["library.selectAll"].firstMatch
        let cancel = app.buttons["library.cancelSelection"].firstMatch
        let analyze = app.buttons["library.analyze"].firstMatch
        let analyzeMenu = app.buttons["library.analyzeSelectionMenu"].firstMatch
        func beginSelection() {
            app.buttons["inkbot.library.filter"].firstMatch.tap()
            app.buttons["library.select"].firstMatch.tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        }
        beginSelection()
        XCTAssertEqual(cancel.label, "取消")
        XCTAssertFalse(app.buttons["library.remove"].exists)
        XCTAssertFalse(app.buttons["library.done"].exists)
        XCTAssertEqual(selectAll.label, "全选")
        XCTAssertFalse(analyze.isEnabled)
        selectAll.tap()
        XCTAssertEqual(selectAll.label, "取消全选")
        selectAll.tap()
        XCTAssertEqual(selectAll.label, "全选")
        row.tap()
        XCTAssertTrue(analyze.isEnabled)
        let categories = app.segmentedControls["inkbot.library.categories"].firstMatch
        categories.buttons["链接"].tap()
        XCTAssertFalse(analyze.isEnabled, "Changing coverage clears old marks")
        categories.buttons["全部"].tap()
        XCTAssertFalse(analyze.isEnabled, "Returning to the old category doesn't restore previous marks")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 4))
        XCTAssertTrue(row.exists && plan.exists, "Cancel does not remove anything")

        beginSelection()
        row.tap()
        plan.press(forDuration: 0.9)
        XCTAssertFalse(analyzeMenu.exists, "A long press on an unselected file must not select it")
        XCTAssertFalse(app.buttons["artifact.remove"].exists)
        plan.tap()
        taskScreenshot(app, "library-selected")
        row.press(forDuration: 0.9)
        XCTAssertTrue(analyzeMenu.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["artifact.remove"].exists)
        analyzeMenu.tap()
        let compare = app.buttons["对比文件"].firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 6))
        compare.tap()
        taskScreenshot(app, "library-analysis")
        app.buttons["library.review"].firstMatch.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 8))
        taskScreenshot(app, "library-chat")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "产品周报.md", "十二月工作计划.xlsx")).firstMatch.exists)
    }

    @MainActor func testTaskCreationSheet() throws {
        let app = try openDemoTasks()
        let plus = app.buttons["inkbot.tasks.new"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 6))
        plus.tap()
        app.buttons["inkbot.tasks.custom"].firstMatch.tap()
        let elements = app.descendants(matching: .any)
        XCTAssertTrue(elements["job.editor.name"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(elements["job.editor.prompt"].firstMatch.exists)
        XCTAssertFalse(app.buttons["job.editor.save"].firstMatch.isEnabled)
        XCTAssertTrue(elements["job.editor.frequency"].firstMatch.exists)
        taskScreenshot(app, "20-new-task")
    }

    @MainActor func testRecommendationSendsOnce() throws {
        let gateway = try FixtureAccount.load(credentialsKey: "HQN_JOB_REVIEW")
        guard URL(string: gateway.url)?.host == "127.0.0.1" else { throw XCTSkip("Local fixture only") }
        _ = try gateway.control("/__fixture/reset", [:])
        func calls(_ method: String) throws -> Int {
            let rows = try gateway.control("/__fixture/state")["rpc"] as? [[String: Any]] ?? []
            return rows.filter { $0["method"] as? String == method }.count
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDebugResetAccounts", "YES", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment = ["HQN_SIGNIN_URL": gateway.url, "HQN_SIGNIN_USERNAME": gateway.username, "HQN_SIGNIN_PASSWORD": gateway.password]
        app.launch()
        let tab = app.tabButton(id: "tab-jobs", label: "任务")
        XCTAssertTrue(tab.waitForExistence(timeout: 30))
        tab.tap()
        app.buttons["inkbot.tasks.new"].firstMatch.tap()
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inkbot.tasks.recommendation.")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        let before = try calls("prompt.submit")
        let sessions = try calls("session.create")
        card.tap()
        let confirm = app.buttons["job.draft.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        XCTAssertEqual(try calls("prompt.submit"), before)
        taskScreenshot(app, "46-review")
        confirm.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<25 {
            if try calls("prompt.submit") > before { break }
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertEqual(try calls("session.create"), sessions + 1)
        XCTAssertEqual(try calls("prompt.submit"), before + 1)
        let rest = try gateway.control("/__fixture/state")["rest"] as? [[String: Any]] ?? []
        XCTAssertFalse(rest.contains { $0["path"] as? String == "/api/cron/blueprints/instantiate" })
    }

    @MainActor func testRecommendationPreview() throws {
        let app = try openDemoTasks()
        app.buttons["inkbot.tasks.new"].firstMatch.tap()
        let card = app.buttons["inkbot.tasks.recommendation.morning-brief"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        taskScreenshot(app, "21-recommendations")
        card.tap()
        let edit = app.buttons["job.draft.edit"].firstMatch
        let save = app.buttons["job.editor.save"].firstMatch
        if edit.waitForExistence(timeout: 3) {
            XCTAssertTrue(app.buttons["job.draft.confirm"].exists)
            XCTAssertFalse(app.tables["chat.table"].exists)
            taskScreenshot(app, "22-preview")
            edit.tap()
        }
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["job.editor.slot.time"].firstMatch.exists)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        XCTAssertFalse(card.exists)
        let jobs = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inkbot.schedule."))
        XCTAssertEqual(jobs.count, 3)
        taskScreenshot(app, "23-confirmed")
    }
    #endif

    @MainActor func testScheduledTaskList() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone layout")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let tasks = app.tabButton(id: "tab-jobs", label: "任务")
        XCTAssertTrue(tasks.waitForExistence(timeout: 8))
        tasks.tap()
        let options = app.buttons["inkbot.tasks.views"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        let search = app.buttons["inkbot.search.inkbot.tasks.views"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["定时"].exists)
        taskScreenshot(app, "33-task-more")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.82)).tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 4))
        let card = app.cells["inkbot.schedule.default|demo-brief"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["jobs.actions.default|demo-brief"].exists)
        Thread.sleep(forTimeInterval: 0.5)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "19-schedules"
        image.lifetime = .keepAlways
        add(image)
        card.tap()
        XCTAssertTrue(app.buttons["job.edit"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["job.run"].firstMatch.exists)
        XCTAssertTrue(app.buttons["job.pause"].firstMatch.exists)
        let history = app.buttons["job.run-row.demo-brief-run"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        if !history.isHittable { app.swipeUp() }
        taskScreenshot(app, "29-run-history")
        history.tap()
        let chat = app.buttons["job.result.chat"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 6))
        let output = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "设计评审", "设计评审"))
        XCTAssertTrue(output.firstMatch.waitForExistence(timeout: 6))
        taskScreenshot(app, "30-task-result")
        chat.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 8))
        #endif
    }

    @MainActor func testShortListHeader() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotShortList", "YES",
                               "-InkBotDebugAppearance", "light", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let sessions = app.collectionViews["sessions.list"].firstMatch
        if app.buttons["pane.navigationToggle"].firstMatch.exists { throw XCTSkip("Phone layout only") }
        if !sessions.waitForExistence(timeout: 2) {
            let conversations = app.tabButton(id: "tab-sessions", label: "会话")
            XCTAssertTrue(conversations.waitForExistence(timeout: 6))
            conversations.tap()
        }
        XCTAssertTrue(sessions.cells.firstMatch.waitForExistence(timeout: 10))
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 5))
        let expanded = identity.frame.height
        XCTAssertEqual(expanded, 80, accuracy: 1)
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.73))
        let higher = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.49))
        lower.press(forDuration: 0.05, thenDragTo: higher)
        // The size must persist after UIScrollView has finished springing back.
        Thread.sleep(forTimeInterval: 0.85)
        XCTAssertEqual(identity.frame.height, 44, accuracy: 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        shot.name = "07-compact"
        add(shot)
        let axis = identity.frame.midY
        for (id, label, action) in [("tab-bots", "智能体", "bots.filter"), ("tab-jobs", "任务", "inkbot.tasks.views"),
                                    ("tab-artifacts", "资料库", "inkbot.library.filter"), ("tab-sessions", "会话", "sessions.filter")] {
            app.tabButton(id: id, label: label).tap()
            XCTAssertTrue(identity.waitForExistence(timeout: 5))
            XCTAssertEqual(identity.frame.height, 44, accuracy: 1, label)
            XCTAssertEqual(identity.frame.midY, axis, accuracy: 1, label)
            checkButtonRow(app.buttons["inkbot.navigation"].firstMatch, app.buttons[action].firstMatch, axis: axis)
        }
        higher.press(forDuration: 0.05, thenDragTo: lower)
        Thread.sleep(forTimeInterval: 0.65)
        XCTAssertEqual(identity.frame.height, expanded, accuracy: 1)
        #endif
    }

    @MainActor private func listDemo(_ extra: [String] = [], preview: Bool = true) throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone lists")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDebugSessionsPreview", preview ? "YES" : "NO", "-InkBotDebugAppearance", directoryAppearance,
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + extra
        app.launch()
        let list = app.collectionViews["sessions.list"].firstMatch
        if !list.waitForExistence(timeout: 4) { app.tabButton(id: "tab-sessions", label: "会话").tap() }
        let first = extra.contains("-InkBotConversationPreview") ? "session-row-demo-thread-0" : "session-row-demo-chat-0"
        XCTAssertTrue(list.cells[first].waitForExistence(timeout: 10))
        return app
        #else
        throw XCTSkip("Isolated demo simulator only")
        #endif
    }

    @MainActor private func listShot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testListAgentSelection() throws {
        let app = try listDemo(["-hqn.newChatAsksProject", "YES"])
        let identity = app.buttons["inkbot.identity"].firstMatch
        identity.tap()
        let choice = app.buttons["inkbot.choose.otto"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["管理智能体"].exists)
        XCTAssertFalse(app.buttons["Manage Agents"].exists)
        listShot(app, "agent-picker")
        choice.tap()
        XCTAssertTrue(identity.wait(for: \.label, toEqual: "Otto", timeout: 4))
        XCTAssertTrue(app.cells["session-row-demo-chat-0"].exists)
        app.buttons["sessions.compose"].firstMatch.tap()
        let start = app.buttons["new-chat-start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        XCTAssertTrue(start.label.contains("Otto"), start.label)
        listShot(app, "new-chat")
    }

    @MainActor func testSessionFilterKeepsNewChatAgent() throws {
        let app = try listDemo(["-hqn.newChatAsksProject", "YES"])
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertEqual(identity.label, "Hermes")
        app.buttons["sessions.filter"].firstMatch.tap()
        let filters = app.descendants(matching: .any)["sessions.filter.filters"].firstMatch
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
        filters.tap()
        let otto = app.buttons["sessions.chip.otto"].firstMatch
        XCTAssertTrue(otto.waitForExistence(timeout: 5))
        otto.tap()
        XCTAssertTrue(app.cells["session-row-demo-chat-0"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.cells["session-row-demo-chat-1"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(identity.label, "Hermes")
        let compose = app.buttons["sessions.compose"].firstMatch
        XCTAssertEqual(compose.value as? String, "Hermes")
        compose.tap()
        let start = app.buttons["new-chat-start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        XCTAssertTrue(start.label.contains("Hermes"), start.label)
    }

    @MainActor func testPhoneSessionMenu() throws {
        let app = try listDemo(["-inkbot.phone.rowLayout", "compact"])
        XCTAssertFalse(app.buttons["sessions.search"].firstMatch.exists)
        app.buttons["sessions.filter"].firstMatch.tap()
        let search = app.buttons["inkbot.search.sessions.filter"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["列表布局"].exists)
        taskScreenshot(app, "31-session-more")
        search.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 6))
    }

    @MainActor func testDrawerInboxReturnsToSessions() throws {
        let app = try listDemo()
        let menu = app.buttons["inkbot.navigation"].firstMatch
        let row = app.buttons["inkbot.drawer.inbox"].firstMatch
        let front = app.buttons["inkbot.drawer.front"].firstMatch
        XCTAssertFalse(app.buttons["sessions.inbox"].exists)
        XCTAssertFalse(row.exists)
        menu.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, "收件箱")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertTrue(front.exists)
        row.tap()
        XCTAssertTrue(app.buttons["cron-inbox.filter"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(front.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.collectionViews["sessions.list"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertFalse(front.exists)
    }

    @MainActor func testSessionSwipeClosesForDrawer() throws {
        let app = try listDemo()
        let row = app.cells["session-row-demo-chat-0"].firstMatch
        let delete = app.buttons["删除"].firstMatch
        let menu = app.buttons["inkbot.navigation"].firstMatch
        for edge in [false, true] {
            row.swipeLeft()
            XCTAssertTrue(delete.waitForExistence(timeout: 4))
            XCTAssertTrue(app.buttons["归档"].firstMatch.waitForExistence(timeout: 3))
            taskScreenshot(app, edge ? "swipe-before-edge" : "swipe-before-menu")
            if edge {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.45))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 290, dy: 0)))
            } else {
                menu.tap()
            }
            let front = app.buttons["inkbot.drawer.front"].firstMatch
            XCTAssertTrue(front.waitForExistence(timeout: 5))
            front.tap()
            XCTAssertTrue(front.waitForNonExistence(timeout: 5))
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertFalse(delete.exists)
        }
    }

    @MainActor func testPullDoesNotOpenSearch() throws {
        let app = try listDemo()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.35))
        start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 245)), withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 90)), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertFalse(app.searchFields.firstMatch.waitForExistence(timeout: 1.5))
    }

    @MainActor func testHeaderPullOpensSearchOnlyWhenExpanded() throws {
        let app = try listDemo()
        let identity = app.buttons["inkbot.identity"].firstMatch
        func drag(_ distance: CGFloat) {
            let start = identity.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: distance < 0 ? 0.9 : 0.5))
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertEqual(identity.frame.height, 80, accuracy: 1)
        drag(-76)
        XCTAssertEqual(identity.frame.height, 44, accuracy: 1)
        drag(130)
        XCTAssertEqual(identity.frame.height, 80, accuracy: 1)
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        drag(45)
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        drag(130)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        listShot(app, "header-search")
    }

    @MainActor func testListAgentShortcuts() throws {
        let app = try listDemo()
        app.tabButton(id: "tab-bots", label: "智能体").tap()
        let otto = app.cells["bot-row-Mac Studio-otto"].firstMatch
        XCTAssertTrue(otto.waitForExistence(timeout: 8))
        otto.swipeLeft()
        let history = app.buttons["历史会话"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 4))
        listShot(app, "shortcuts")
        history.tap()
        let sessions = app.collectionViews["sessions.list"].firstMatch
        if sessions.waitForExistence(timeout: 3) {
            XCTAssertTrue(sessions.cells["session-row-demo-chat-1"].waitForExistence(timeout: 4))
            XCTAssertFalse(sessions.cells["session-row-demo-chat-0"].exists)
            listShot(app, "history")
            app.tabButton(id: "tab-bots", label: "智能体").tap()
        } else {
            let close = app.buttons["bot-chats-drawer.close"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 4))
            XCTAssertTrue(app.cells["bot-chats-drawer.chat.demo-chat-1"].waitForExistence(timeout: 4))
            XCTAssertFalse(app.cells["bot-chats-drawer.chat.demo-chat-0"].exists)
            listShot(app, "history")
            close.tap()
        }
        XCTAssertTrue(otto.waitForExistence(timeout: 5))
        otto.swipeLeft()
        let create = app.buttons["新建聊天"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 4))
        create.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor func testListRunningAgentOpensItsWork() throws {
        let app = try listDemo(["-InkBotDebugSessionsRunning", "demo-chat-1"])
        let working = app.cells["session-row-demo-chat-1"].firstMatch
        XCTAssertTrue(working.waitForExistence(timeout: 6))
        listShot(app, "working-a")
        Thread.sleep(forTimeInterval: 0.45)
        listShot(app, "working-b")
        app.tabButton(id: "tab-bots", label: "智能体").tap()
        let otto = app.cells["bot-row-Mac Studio-otto"].firstMatch
        XCTAssertTrue(otto.waitForExistence(timeout: 8))
        listShot(app, "running-agent")
        otto.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 8))
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 5))
        listShot(app, "running-chat")
        XCTAssertEqual(identity.label, "Otto")
        checkNoTopic(identity, "智能硬件行业简报")
    }

    @MainActor func testPreviewSurvivesLateSyncAndReturningFromChat() throws {
        let app = try listDemo(["-InkBotConversationPreview", "YES", "-InkBotPreviewSyncTest", "YES"], preview: false)
        let row = app.cells["session-row-demo-thread-0"].firstMatch
        let mine = app.cells["session-row-demo-thread-1"].firstMatch
        func hasWords(_ row: XCUIElement, _ words: String) -> Bool {
            row.label.contains(words) || row.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 2)
            XCTAssertTrue(hasWords(row, "新增用户"))
            XCTAssertTrue(hasWords(mine, "我：只保留"))
        }
        taskScreenshot(app, "PreviewAfterSync")
        row.tap()
        XCTAssertTrue(app.textViews["composer.text"].waitForExistence(timeout: 8))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertTrue(hasWords(row, "新增用户"))
        taskScreenshot(app, "PreviewAfterReturn")

        app.buttons["sessions.filter"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["sessions.filter.filters"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sessions.filter.preview"].firstMatch.exists)
        XCTAssertFalse(app.buttons["消息预览"].firstMatch.exists)
        taskScreenshot(app, "PreviewMenu")
        app.terminate()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotConversationPreview", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        XCTAssertTrue(hasWords(row, "新增用户"))
        XCTAssertTrue(hasWords(mine, "我：只保留"))
        taskScreenshot(app, "PreviewAfterRelaunch")
    }

    @MainActor func testSessionPreviewIgnoresLegacyPreference() throws {
        let preview = "已生成 3 张图片"
        for enabled in [true, false] {
            let app = try listDemo(preview: enabled)
            let row = app.cells["session-row-demo-chat-2"].firstMatch
            let title = row.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "冬日山景")).firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 4) || row.label.contains("冬日山景"))
            let words = row.label + (title.exists ? title.label : "")
            XCTAssertTrue(words.contains(preview), words)
            app.terminate()
        }
    }

    @MainActor func testListFailureDetails() throws {
        let app = try listDemo(["-InkBotListPreview", "YES"])
        let row = app.cells["session-row-demo-chat-2"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        XCTAssertTrue(app.navigationBars["错误详情"].firstMatch.waitForExistence(timeout: 8))
        listShot(app, "error-detail")
    }

    @MainActor func testPhoneAgentMenu() throws {
        let app = try listDemo(["-InkBotListPreview", "YES"])
        app.tabButton(id: "tab-bots", label: "智能体").tap()
        let more = app.buttons["bots.filter"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["bots.search"].firstMatch.exists)
        more.tap()
        let search = app.buttons["inkbot.search.bots.filter"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["bots.groupByDevice"].exists || app.buttons["bots.all-chats"].exists)
        taskScreenshot(app, "32-agents-more")
        search.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testPendingConversationsAndAgentRoles() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone list only")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotListPreview", "YES",
                               "-InkBotDebugSessionsRunning", "demo-chat-1", "-InkBotDebugSessionsPreview", "YES",
                               "-InkBotDebugAppearance", "light", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let list = app.collectionViews["sessions.list"].firstMatch
        if !list.waitForExistence(timeout: 3) { app.tabButton(id: "tab-sessions", label: "会话").tap() }
        let pending = app.buttons["sessions.pending"].firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 10))
        XCTAssertTrue(list.cells["session-row-demo-chat-1"].waitForExistence(timeout: 5))
        capture("conversations")
        pending.tap()
        XCTAssertTrue(list.cells["session-row-demo-chat-1"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(list.cells["session-row-demo-chat-0"].exists)
        XCTAssertTrue(list.cells["session-row-demo-chat-4"].exists)
        capture("pending")
        app.tabButton(id: "tab-bots", label: "智能体").tap()
        let agents = app.collectionViews["bots.list"].firstMatch
        XCTAssertTrue(agents.cells["bot-row-Mac Studio-otto"].waitForExistence(timeout: 8))
        capture("agents")
        #else
        throw XCTSkip("Demo simulator only")
        #endif
    }

    @MainActor func testPrimaryNavigation() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES", "-InkBotDebugAppearance", "light",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchArguments += ["-inkbot.library.grid", "NO"]
        app.launch()
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.lifetime = .keepAlways
            image.name = name
            add(image)
        }
        func tap(_ element: XCUIElement, _ context: String) {
            XCTAssertTrue(element.waitForExistence(timeout: 8), context)
            XCTAssertTrue(element.isHittable, context)
            element.tap()
        }
        let tablet = app.buttons["pane.navigationToggle"].firstMatch
        let phone = app.buttons["inkbot.navigation"].firstMatch
        let sessions = app.collectionViews["sessions.list"].firstMatch
        let bots = app.collectionViews["bots.list"].firstMatch
        let botsLink = app.descendants(matching: .any).matching(identifier: "inkbot.drawer.tab.0").firstMatch
        let sessionsLink = app.descendants(matching: .any).matching(identifier: "inkbot.drawer.tab.1").firstMatch
        func revealNavigation() {
            if botsLink.exists, botsLink.isHittable { return }
            if tablet.exists, tablet.isHittable { tap(tablet, "Tablet navigation") }
            else { tap(phone, "Phone navigation") }
            XCTAssertTrue(botsLink.waitForExistence(timeout: 5))
        }
        if !sessions.waitForExistence(timeout: 4) {
            revealNavigation()
            tap(sessionsLink, "Switch to conversations")
        }
        XCTAssertTrue(sessions.waitForExistence(timeout: 8))
        XCTAssertTrue(sessions.cells.firstMatch.waitForExistence(timeout: 8))
        let isPhoneLayout = phone.exists && phone.isHittable
        if isPhoneLayout {
            XCTAssertTrue(app.buttons["inkbot.identity"].firstMatch.waitForExistence(timeout: 4))
            XCTAssertTrue(app.buttons["sessions.compose"].firstMatch.isHittable)
            XCTAssertFalse(app.tabBars.buttons["tab-more"].exists)
        }
        let identity = app.buttons["inkbot.identity"].firstMatch
        let expandedY = isPhoneLayout ? identity.frame.minY : 0
        func checkHeader(_ action: String) {
            XCTAssertFalse(app.buttons["inkbot.title"].exists)
            XCTAssertEqual(identity.frame.height, 80, accuracy: 1)
            XCTAssertEqual(identity.frame.minY, expandedY, accuracy: 1)
            checkButtonRow(phone, app.buttons[action].firstMatch, axis: expandedY + 22)
        }
        if isPhoneLayout { checkHeader("sessions.filter") }
        capture("01-sessions")
        revealNavigation()
        capture("02-navigation")
        if isPhoneLayout {
            let footer = app.buttons["inkbot.drawer.settings"].firstMatch
            XCTAssertTrue(footer.waitForExistence(timeout: 4))
            XCTAssertLessThanOrEqual(footer.frame.maxY, app.frame.maxY - 16)
            XCTAssertGreaterThan(sessionsLink.frame.minY, app.frame.minY + 90)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "inkbot.drawer.discord-invite").firstMatch.exists)
        }
        tap(botsLink, "Switch to agents")
        XCTAssertTrue(bots.waitForExistence(timeout: 8))
        XCTAssertTrue(bots.cells.firstMatch.waitForExistence(timeout: 8))
        capture("03-agents")
        if isPhoneLayout {
            checkHeader("bots.filter")
            XCTAssertTrue(app.buttons["bots.compose"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["bots.filter"].firstMatch.isHittable)
            tap(app.tabButton(id: "tab-jobs", label: "任务"), "Tasks")
            XCTAssertTrue(app.tables["inkbot.tasks"].firstMatch.waitForExistence(timeout: 5))
            checkHeader("inkbot.tasks.views")
            capture("04-tasks")
            tap(app.tabButton(id: "tab-artifacts", label: "资料库"), "Library")
            let filter = app.buttons["inkbot.library.filter"].firstMatch
            func switchLayout(_ purpose: String) {
                tap(filter, "Library display options")
                let option = app.descendants(matching: .any)["inkbot.library.layout"].firstMatch
                XCTAssertTrue(option.waitForExistence(timeout: 3))
                tap(option, purpose)
            }
            let library = app.collectionViews["artifacts.list"].firstMatch
            let firstFile = library.cells["artifact-row-产品周报.md"].firstMatch
            let longFile = library.cells["artifact-row-智能硬件行业发展趋势与用户调研分析报告.pdf"].firstMatch
            XCTAssertTrue(filter.waitForExistence(timeout: 5))
            XCTAssertTrue(firstFile.waitForExistence(timeout: 10))
            // The first launch uses the list. Switch to the grid and back below.
            XCTAssertTrue(longFile.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.75)
            let listFrame = firstFile.frame
            XCTAssertGreaterThan(listFrame.width, library.frame.width * 0.85)
            XCTAssertGreaterThanOrEqual(longFile.frame.minY, listFrame.maxY - 1)
            checkHeader("inkbot.library.filter")
            capture("05-library")
            switchLayout("Show library grid")
            Thread.sleep(forTimeInterval: 0.75)
            capture("17-library-grid")
            XCTAssertTrue(firstFile.isHittable && longFile.isHittable)
            let left = firstFile.frame, right = longFile.frame
            let viewport = library.frame.intersection(app.frame)
            for frame in [left, right] {
                XCTAssertTrue(viewport.contains(frame), "Library item \(frame) outside \(viewport)")
                XCTAssertGreaterThanOrEqual(frame.width, 130)
                XCTAssertLessThan(frame.width, viewport.width / 2)
                XCTAssertGreaterThanOrEqual(frame.height, 140)
                XCTAssertLessThan(frame.height, 240)
            }
            XCTAssertEqual(left.minY, right.minY, accuracy: 1)
            XCTAssertEqual(left.width, right.width, accuracy: 1)
            XCTAssertEqual(right.minX - left.maxX, 12, accuracy: 1)
            switchLayout("Restore library list")
            Thread.sleep(forTimeInterval: 0.75)
            XCTAssertTrue(firstFile.isHittable && longFile.isHittable)
            XCTAssertEqual(firstFile.frame.width, listFrame.width, accuracy: 1)
            XCTAssertEqual(firstFile.frame.minY, listFrame.minY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(longFile.frame.minY, firstFile.frame.maxY - 1)
            tap(app.tabButton(id: "tab-sessions", label: "会话"), "Return to conversations")
            tap(app.buttons["sessions.filter"].firstMatch, "More")
            tap(app.buttons["inkbot.search.sessions.filter"].firstMatch, "Search")
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
            capture("06-search")
        } else {
            revealNavigation()
            tap(sessionsLink, "Return to conversations")
            XCTAssertTrue(sessions.waitForExistence(timeout: 8))
            XCTAssertEqual(app.collectionViews.matching(identifier: "sessions.list").count, 1)
            let original = XCUIDevice.shared.orientation
            defer { XCUIDevice.shared.orientation = original }
            XCUIDevice.shared.orientation = original.isLandscape ? .portrait : .landscapeLeft
            XCTAssertTrue(tablet.waitForExistence(timeout: 8))
            Thread.sleep(forTimeInterval: 1.2)
            XCTAssertEqual(app.frame.width > app.frame.height, !original.isLandscape)
            capture("04-rotated")
            XCTAssertEqual(app.collectionViews.matching(identifier: "sessions.list").count, 1)
        }
        #endif
    }

    /// The app draws these buttons in the list, UIKit draws them in chat. Checking only
    /// the identity misses a shift of both side buttons during navigation.
    @MainActor private func checkButtonRow(_ left: XCUIElement, _ right: XCUIElement, axis: CGFloat,
                                          file: StaticString = #filePath, line: UInt = #line) {
        for item in [left, right] {
            XCTAssertTrue(item.waitForExistence(timeout: 5), file: file, line: line)
            let frame = item.frame
            XCTAssertEqual(frame.midY, axis, accuracy: 1, item.identifier, file: file, line: line)
            // UIKit reports the native menu item's inner image container. Its
            // outer touch area is exercised at both edges in checkChatHeader.
            if item.identifier != "chat.more" {
                XCTAssertGreaterThanOrEqual(frame.height, 43, item.identifier, file: file, line: line)
            }
            XCTAssertTrue(item.isHittable, item.identifier, file: file, line: line)
        }
    }

    @MainActor private func checkNoTopic(_ identity: XCUIElement, _ topic: String,
                                       file: StaticString = #filePath, line: UInt = #line) {
        let value = identity.value as? String ?? ""
        XCTAssertFalse(value.contains(topic), "Unexpected \(topic) in \(value)", file: file, line: line)
    }

    @MainActor func testChatHeaderRestoresAfterKeyboard() throws {
        let app = try listDemo()
        app.cells["session-row-demo-chat-0"].firstMatch.tap()
        let input = app.textViews["composer.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertEqual(identity.frame.height, 80, accuracy: 1)
        input.tap()
        let keyboard = app.keyboards.firstMatch
        try XCTSkipUnless(keyboard.waitForExistence(timeout: 5), "Requires the onscreen keyboard")
        XCTAssertEqual(identity.frame.height, 44, accuracy: 1)
        checkNoTopic(identity, "产品周报")
        listShot(app, "chat-keyboard")
        // Interactively dismiss the keyboard by dragging from the transcript across its top edge.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: app.frame.midX, dy: input.frame.minY - 45))
        let end = origin.withOffset(CGVector(dx: app.frame.midX, dy: app.frame.maxY - 15))
        start.press(forDuration: 0.08, thenDragTo: end)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(identity.frame.height, 80, accuracy: 1)
        checkNoTopic(identity, "产品周报")
    }

    @MainActor func testChatHeaderUsesSessionOwnerAndKeepsDetailsAccessible() throws {
        let app = try listDemo()
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 5))
        XCTAssertEqual(identity.label, "Hermes")
        let other = app.cells["session-row-demo-chat-1"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        other.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.collectionViews["sessions.list"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(identity.waitForExistence(timeout: 5))
        XCTAssertEqual(identity.label, "Otto")
        checkNoTopic(identity, "智能硬件行业简报")
        listShot(app, "13-chat-owner")
        identity.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        let info = app.descendants(matching: .any)["chat.title.info"].firstMatch
        let showsInfo = info.waitForExistence(timeout: 4)
        listShot(app, "14-chat-menu")
        XCTAssertTrue(showsInfo)
    }

    @MainActor func testExpandedSessionChatHeader() throws {
        try checkChatHeader(fromBots: false, screenshot: "11-chat")
    }

    @MainActor func testCollapsedBotChatHeader() throws {
        try checkChatHeader(fromBots: true, screenshot: "12-botchat")
    }

    @MainActor func testPhoneRootHeaderAfterTabSwitches() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        for _ in 0..<3 {
            for (page, label) in [("bots", "智能体"), ("sessions", "会话")] {
                let tab = app.tabButton(id: "tab-" + page, label: label)
                XCTAssertTrue(tab.waitForExistence(timeout: 6))
                tab.tap()
                XCTAssertTrue(app.collectionViews[page + ".list"].waitForExistence(timeout: 5))
                for id in ["inkbot.navigation", "inkbot.identity", page + ".filter"] {
                    XCTAssertEqual(app.buttons.matching(identifier: id).count, 1)
                    XCTAssertTrue(app.buttons[id].firstMatch.isHittable)
                }
                XCTAssertFalse(app.navigationBars.firstMatch.exists)
                XCTAssertFalse(app.staticTexts[label].firstMatch.exists)
            }
        }
        #else
        throw XCTSkip("Demo simulator only")
        #endif
    }

    @MainActor private func checkChatHeader(fromBots: Bool, screenshot: String) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("For the isolated demo simulator only.")
        #else
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone header only")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDebugAppearance", "light", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let list = app.collectionViews[fromBots ? "bots.list" : "sessions.list"].firstMatch
        if !list.waitForExistence(timeout: 2) {
            let tab = app.tabButton(id: fromBots ? "tab-bots" : "tab-sessions", label: fromBots ? "智能体" : "会话")
            XCTAssertTrue(tab.waitForExistence(timeout: 6))
            tab.tap()
        }
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        let ids = fromBots
            ? ["bot-row-Mac Studio-default", "bot-tile-Mac Studio-default", "bot-row-default", "bot-tile-default"]
            : ["session-row-demo-chat-0"]
        let row = list.cells.matching(NSPredicate(format: "identifier IN %@", ids)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let identity = app.buttons["inkbot.identity"].firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 5))
        XCTAssertEqual(identity.frame.height, 80, accuracy: 1)
        if fromBots {
            // Drag the header itself so the primary bot stays in view even on a small iPhone.
            let start = identity.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            let end = identity.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        let sourceFrame = identity.frame
        let listHeight = sourceFrame.height
        let menu = app.buttons["inkbot.navigation"].firstMatch
        let page = fromBots ? "bots" : "sessions"
        let more = app.buttons[page + ".filter"].firstMatch
        func checkSingleHeader() {
            XCTAssertEqual(app.buttons.matching(identifier: "inkbot.identity").count, 1)
            XCTAssertEqual(app.buttons.matching(identifier: page + ".filter").count, 1)
            for action in ["filter", "search", "compose"] {
                XCTAssertFalse(app.navigationBars.buttons[page + "." + action].firstMatch.exists)
            }
            XCTAssertFalse(app.navigationBars.staticTexts[fromBots ? "智能体" : "会话"].firstMatch.exists)
        }
        checkSingleHeader()
        let axis = sourceFrame.minY + 22
        checkButtonRow(menu, more, axis: axis)
        let rowTop = row.frame.minY
        listShot(app, screenshot + "-source")
        XCTAssertEqual(identity.label, "Hermes")
        XCTAssertEqual(listHeight, fromBots ? 44 : 80, accuracy: 1)
        XCTAssertTrue(row.isHittable)
        row.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))

        let detail = app.buttons["inkbot.identity"].firstMatch
        let hasIdentity = detail.waitForExistence(timeout: 5)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.lifetime = .keepAlways
        image.name = screenshot
        add(image)
        XCTAssertTrue(hasIdentity)
        XCTAssertEqual(detail.frame.height, listHeight, accuracy: 1)
        let returnButton = app.navigationBars.buttons.element(boundBy: 0)
        let chatMore = app.buttons["chat.more"].firstMatch
        checkButtonRow(returnButton, chatMore, axis: axis)
        if fromBots {
            XCTAssertEqual(detail.frame.midY, axis, accuracy: 1)
        } else {
            checkNoTopic(detail, "产品周报")
            // The second fixture session still has one unread reply.
            XCTAssertEqual(returnButton.label, "返回，未读 1")
        }
        XCTAssertEqual(detail.frame.width, sourceFrame.width, accuracy: 1)
        XCTAssertEqual(detail.frame.midX, sourceFrame.midX, accuracy: 1)
        XCTAssertEqual(detail.frame.minY, sourceFrame.minY, accuracy: 1)
        XCTAssertFalse(app.descendants(matching: .any)["chat.title"].firstMatch.exists)
        XCTAssertEqual(detail.label, "Hermes")

        // Start on the title plate and keep the entire swipe below the status bar.
        let top = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: fromBots ? 0.5 : 0.85))
        let end = top.withOffset(CGVector(dx: 0, dy: fromBots ? 100 : -72))
        top.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertEqual(detail.frame.height, fromBots ? 80 : 44, accuracy: 1)
        XCTAssertEqual(detail.label, "Hermes")
        checkButtonRow(returnButton, chatMore, axis: axis)
        if !fromBots {
            XCTAssertEqual(detail.frame.midY, axis, accuracy: 1)
            checkNoTopic(detail, "产品周报")
        }
        listShot(app, screenshot + "-toggled")
        // Touch 21 pt above and below the centre, outside the 36 pt inner frame.
        let menuRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.more.'")).firstMatch
        for edge: CGFloat in [-21, 21] {
            chatMore.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: 0, dy: edge)).tap()
            XCTAssertTrue(menuRow.waitForExistence(timeout: 4))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.75)).tap()
            XCTAssertTrue(menuRow.waitForNonExistence(timeout: 4))
        }
        let back = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        back.press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)))
        XCTAssertTrue(list.waitForExistence(timeout: 6))
        XCTAssertEqual(identity.frame.height, listHeight, accuracy: 1)
        XCTAssertEqual(identity.frame.minY, sourceFrame.minY, accuracy: 1)
        checkButtonRow(menu, more, axis: axis)
        checkSingleHeader()
        if !fromBots { XCTAssertEqual(row.frame.minY, rowTop, accuracy: 1) }
        #endif
    }
}
