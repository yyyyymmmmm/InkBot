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
        app.drawerDestination(id).tap()
        return app
    }

    @MainActor private func taskScreenshot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.5)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private enum HomePage: String, CaseIterable {
        case sessions, bots, jobs, artifacts

        var titleID: String {
            switch self {
            case .sessions, .bots: rawValue + ".pageTitle"
            case .jobs: "inkbot.tasks.heading"
            case .artifacts: "inkbot.library.heading"
            }
        }

        var searchID: String { (self == .jobs ? "inkbot.tasks" : rawValue) + ".search" }

        var title: String {
            switch self {
            case .sessions: "会话"
            case .bots: "智能体"
            case .jobs: "任务"
            case .artifacts: "资料库"
            }
        }

        var actions: [String] {
            switch self {
            case .sessions, .bots: [rawValue + ".compose", rawValue + ".filter"]
            case .jobs: ["inkbot.tasks.new", "inkbot.tasks.views"]
            case .artifacts: ["library.select", "inkbot.library.layout"]
            }
        }

        var segments: String? {
            switch self {
            case .sessions: nil
            case .bots: "bots.kind"
            case .jobs: "inkbot.tasks.source"
            case .artifacts: "inkbot.library.categories"
            }
        }
    }

    /// The center title and full-width search control have separate rows. A
    /// visible search button in a trailing menu would not pass these checks.
    @MainActor private func checkHomeHeader(_ page: HomePage, in app: XCUIApplication,
                                            file: StaticString = #filePath, line: UInt = #line) {
        let heading = app.staticTexts[page.titleID].firstMatch
        let field = app.buttons[page.searchID].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), page.titleID, file: file, line: line)
        XCTAssertTrue(field.waitForExistence(timeout: 5), page.searchID, file: file, line: line)
        XCTAssertEqual(heading.label, page.title, file: file, line: line)
        XCTAssertEqual(heading.frame.midX, app.frame.midX, accuracy: 1, file: file, line: line)
        XCTAssertFalse(app.buttons["inkbot.identity"].exists, file: file, line: line)
        XCTAssertEqual(app.buttons.matching(identifier: page.searchID).count, 1, file: file, line: line)
        XCTAssertEqual(field.label, "搜索", file: file, line: line)
        XCTAssertTrue(field.isHittable, file: file, line: line)
        let rect = field.frame
        XCTAssertGreaterThanOrEqual(rect.height, 43, file: file, line: line)
        XCTAssertGreaterThan(rect.width, app.frame.width * 0.8, file: file, line: line)
        XCTAssertEqual(rect.midX, app.frame.midX, accuracy: 1, file: file, line: line)
        XCTAssertGreaterThanOrEqual(rect.minY, heading.frame.maxY, file: file, line: line)
        let menu = app.buttons["inkbot.navigation"].firstMatch
        for id in page.actions {
            checkButtonRow(menu, app.buttons[id].firstMatch, axis: heading.frame.midY, file: file, line: line)
        }
        if let id = page.segments {
            let segments = app.segmentedControls[id].firstMatch
            XCTAssertTrue(segments.waitForExistence(timeout: 5), id, file: file, line: line)
            XCTAssertGreaterThanOrEqual(segments.frame.minY, rect.maxY - 1, id, file: file, line: line)
        }
    }

    @MainActor private func closeSearchField(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // On recent iOS versions UIKit draws the native Cancel as a Close glyph.
        let cancel = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH[c] %@ OR label BEGINSWITH %@ OR label == %@ OR label == %@",
            "Cancel", "取消", "Close", "关闭")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), file: file, line: line)
        cancel.tap()
    }

    @MainActor private func cancelSearch(_ page: HomePage, in app: XCUIApplication,
                                        file: StaticString = #filePath, line: UInt = #line) {
        closeSearchField(in: app, file: file, line: line)
        XCTAssertTrue(app.searchFields[page.searchID + ".field"].firstMatch.waitForNonExistence(timeout: 5),
                      file: file, line: line)
        XCTAssertTrue(app.buttons[page.searchID].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5),
                      file: file, line: line)
    }

    @MainActor private func openAgentPicker(in app: XCUIApplication) {
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let picker = app.buttons["inkbot.drawer.agent"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(picker.frame.height, 43)
        picker.tap()
    }

    /// On iPhone the drawer is a launcher. Returning to the source screen must
    /// leave it interactive with no restored overlay or search keyboard.
    @MainActor private func checkDrawerReturn(in app: XCUIApplication, to source: XCUIElement,
                                              file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.buttons["inkbot.navigation"].firstMatch
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        XCTAssertTrue(source.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        XCTAssertFalse(app.buttons["inkbot.drawer.front"].exists, file: file, line: line)
        XCTAssertFalse(app.tables["inkbot.drawer.list"].exists, file: file, line: line)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), file: file, line: line)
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
        let app = try launchDirectoryFixture("HQN_UI_CREDENTIALS")
        var source: XCUIElement?
        if UIDevice.current.userInterfaceIdiom == .phone {
            let home = NSPredicate(format: "identifier IN %@", HomePage.allCases.map(\.searchID))
            let search = app.buttons.matching(home).firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            source = app.buttons[search.identifier].firstMatch
        }
        app.buttons["inkbot.navigation"].firstMatch.tap()
        app.drawerDestination("usage").tap()
        let chart = app.descendants(matching: .any)["more-usage.chart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        taskScreenshot(app, "41-usage-overview")
        let period = app.descendants(matching: .any)["more-usage.period"].firstMatch
        period.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertTrue(chart.waitForExistence(timeout: 8))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        taskScreenshot(app, "42-usage-week")
        if let source {
            XCTAssertFalse(app.buttons["inkbot.drawer.front"].exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(chart.waitForNonExistence(timeout: 5))
            checkDrawerReturn(in: app, to: source)
        }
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
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The phone uses the agent picker in the sidebar")
        let app = try launchDirectoryFixture("HQN_CAP_A")
        let roster = app.collectionViews["bots.list"].firstMatch
        let agent = roster.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'bot-row-' OR identifier BEGINSWITH 'bot-tile-'")).firstMatch
        let capabilityCard = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'bots.member.'")).firstMatch
        let agents = app.tabButton(id: "tab-bots", label: "智能体")
        XCTAssertTrue(agents.waitForExistence(timeout: 8))
        agents.tap()
        XCTAssertTrue(agent.waitForExistence(timeout: 10))
        XCTAssertFalse(capabilityCard.exists)
        XCTAssertTrue(app.buttons["bots.search"].firstMatch.waitForExistence(timeout: 6))
        taskScreenshot(app, "53-members")
        openAgentPicker(in: app)
        let ivy = app.buttons["inkbot.choose.ivy"].firstMatch
        XCTAssertTrue(ivy.waitForExistence(timeout: 5))
        ivy.tap()
        XCTAssertTrue(app.buttons["inkbot.drawer.agent"].firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let selected = app.buttons["inkbot.drawer.agent"].firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertEqual(selected.label, "Ivy")
        app.buttons["inkbot.drawer.front"].firstMatch.tap()
        XCTAssertTrue(selected.waitForNonExistence(timeout: 5))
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
        XCTAssertTrue(item("inkbot.drawer.settings").waitForExistence(timeout: 5))
        XCTAssertTrue(item("inkbot.drawer.group.workspace").exists)
        XCTAssertTrue(item("inkbot.drawer.tools").isHittable)
        XCTAssertTrue(item("inkbot.drawer.usage").isHittable)
        for id in ["quick-actions", "gateway", "passwords", "terminal", "tools-toggle"] {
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
        XCTAssertFalse(item("settings.tool-calls").exists)
        let summary = item("settings.work-summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        let example = item("settings.work-example")
        let initiallyShown = example.exists
        func toggleSummary() {
            if summary.switches.firstMatch.exists {
                summary.switches.firstMatch.tap()
            } else {
                summary.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                    .withOffset(CGVector(dx: -32, dy: 0)).tap()
            }
        }
        if !initiallyShown { toggleSummary() }
        XCTAssertTrue(example.waitForExistence(timeout: 4))
        example.tap()
        XCTAssertTrue(item("settings.work-example.steps").waitForExistence(timeout: 4))
        item("settings.work-example.close").tap()
        XCTAssertTrue(item("settings.work-example.steps").waitForNonExistence(timeout: 4))
        toggleSummary()
        XCTAssertTrue(example.waitForNonExistence(timeout: 4))
        XCTAssertTrue(item("settings.work-example.reply").exists)
        if initiallyShown { toggleSummary() }
        let more = item("settings.more-display-options")
        reachDirectoryRow(more, in: app)
        more.tap()
        reachDirectoryRow(item("settings.show-file-changes"), in: app)
        taskScreenshot(app, "work-summary")
        #endif
    }

    @MainActor func testHomeSearchSurvivesResumeOnEachTab() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.buttons["inkbot.navigation"].firstMatch.waitForExistence(timeout: 15))
        for page in HomePage.allCases {
            let id = "tab-" + page.rawValue
            let tab = app.tabButton(id: id, label: page.title)
            XCTAssertTrue(tab.waitForExistence(timeout: 5), id)
            tab.tap()
            let search = app.buttons[page.searchID].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5), id)
            let top = search.frame.minY
            let bars = app.navigationBars.count
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 3) || app.state == .runningBackgroundSuspended)
            app.activate()
            XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 5), id)
            XCTAssertEqual(search.frame.minY, top, accuracy: 1, id)
            XCTAssertEqual(app.staticTexts[page.titleID].firstMatch.label, page.title)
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
        app.launchArguments += ["-InkBotDebugHapticsProbe", "YES", "-hqn.haptics", "YES"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(item("inkbot.navigation").waitForExistence(timeout: 15))
        item("inkbot.navigation").tap()
        XCTAssertTrue(item("inkbot.drawer.settings").waitForExistence(timeout: 6))
        item("inkbot.drawer.settings").tap()
        XCTAssertTrue(item("settings.close").waitForExistence(timeout: 6))
        let probe = item("debug.haptics")
        XCTAssertTrue(probe.waitForExistence(timeout: 4))
        var count = try XCTUnwrap((probe.value as? String)?.split(separator: " ").first?
            .split(separator: "=").last.flatMap { Int($0) })
        func expectStep() {
            count += 1
            XCTAssertEqual(probe.value as? String, "count=\(count) last=soft")
        }
        var firstFrame: CGRect?
        for (route, page) in [("capabilities", "capabilities.row.skills"), ("config.safety", "config-page.safety.approvals"),
                              ("config.voice", "config-page.voice.conversation")] {
            let link = item("settings." + route)
            for _ in 0..<5 where !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.isHittable)
            link.tap()
            XCTAssertTrue(item(page).waitForExistence(timeout: 6))
            expectStep()
            taskScreenshot(app, "spacing-" + route.replacingOccurrences(of: ".", with: "-"))
            let bar = app.navigationBars.firstMatch
            // An editable gateway inserts its deployment section before Skills.
            // Compare the first visible section in every configuration.
            let deployment = "settings.inkbot-deployment"
            let firstID = route == "capabilities" && item(deployment).exists ? deployment : page
            let cell = app.cells.containing(.any, identifier: firstID).firstMatch
            XCTAssertTrue(cell.isHittable)
            let frame = cell.frame.offsetBy(dx: 0, dy: -bar.frame.maxY)
            print("Settings geometry", route, frame)
            XCTAssertEqual(frame.height, 56, accuracy: 1, route)
            if route == "capabilities" {
                var rows = ["skills", "tools", "connectors", "plugins"]
                if item("capabilities.row.composio").exists { rows.append("composio") }
                for name in rows {
                    let entry = app.cells.containing(.any, identifier: "capabilities.row." + name).firstMatch
                    XCTAssertEqual(entry.frame.height, 56, accuracy: 1, name)
                    XCTAssertEqual(entry.frame.minX, frame.minX, accuracy: 1, name)
                }
            } else if route == "config.voice" {
                XCTAssertFalse(app.staticTexts["调用次数"].exists)
                let shortcut = item("settings.dictation-shortcut.row")
                XCTAssertTrue(shortcut.isHittable)
                shortcut.tap()
                XCTAssertTrue(item("settings.dictation-shortcut.edit").waitForExistence(timeout: 6))
                expectStep()
                bar.buttons.firstMatch.tap()
                XCTAssertTrue(shortcut.waitForExistence(timeout: 6))
                expectStep()
            }
            if let firstFrame {
                XCTAssertEqual(frame.minY, firstFrame.minY, accuracy: 1)
                XCTAssertEqual(frame.minX, firstFrame.minX, accuracy: 1)
            } else { firstFrame = frame }
            if route == "config.safety" {
                let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)))
            } else {
                bar.buttons.firstMatch.tap()
            }
            XCTAssertTrue(item("settings.close").waitForExistence(timeout: 6))
            expectStep()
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
        // UIKit presents the search cancel affordance as a separate Close glyph on iOS 27.
        let cancel = app.navigationBars.buttons.matching(NSPredicate(
            format: "identifier != %@ AND (label BEGINSWITH[c] %@ OR label BEGINSWITH %@ OR label == %@ OR label == %@)",
            "settings.close", "Cancel", "取消", "Close", "关闭")).firstMatch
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
            XCTAssertGreaterThanOrEqual(cancel.frame.minX, field.frame.maxX - 1)
            taskScreenshot(app, "search-focused")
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

    @MainActor func testSettingsSheetReturnsToActiveTab() throws {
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
        let tab = app.tabButton(id: "tab-sessions", label: "会话")
        if !tab.isSelected { tab.tap() }
        let list = app.collectionViews["sessions.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 6))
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
        // Both forms of dismissal return to the live tab. A drawer snapshot
        // must not cover the list, and the menu must still be able to reopen.
        func verifyReturn() {
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(tab.isSelected)
            XCTAssertTrue(list.isHittable)
            XCTAssertFalse(settings.exists)
        }
        close.tap()
        verifyReturn()
        menu.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        verifyReturn()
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
        for id in ["featherBlue", "pineMist", "notion", "github", "codex", "claude", "vscode", "deepseek", "paper", "ios"] {
            XCTAssertFalse(app.buttons["appearance.theme." + id].exists)
        }
        let follow = app.switches["settings.appearance"].firstMatch
        let day = app.buttons["settings.appearance.light"].firstMatch
        let night = app.buttons["settings.appearance.dark"].firstMatch
        XCTAssertTrue(follow.waitForExistence(timeout: 4))
        if !night.exists { follow.tapAppearanceSwitch() }
        XCTAssertTrue(night.waitForExistence(timeout: 4))
        night.tap()
        XCTAssertTrue(night.wait(for: \.isSelected, toEqual: true, timeout: 4))
        capture("08-night")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(notifications.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.45)
        capture("06-settings-night")
        notifications.tap()
        XCTAssertTrue(app.descendants(matching: .any)["notifications.list"].firstMatch.waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.45)
        capture("07-notifications-night")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.inkBotOpenAppearance(timeout: 8))
        XCTAssertTrue(night.wait(for: \.isSelected, toEqual: true, timeout: 4))
        day.tap()
        XCTAssertTrue(day.wait(for: \.isSelected, toEqual: true, timeout: 4))
        capture("08-day")
        follow.tapAppearanceSwitch()
        XCTAssertTrue(day.waitForNonExistence(timeout: 4))
        XCTAssertFalse(night.exists)
        capture("08-system")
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
        let agent = app.buttons["inkbot.drawer.agent"].firstMatch
        let list = app.tables["inkbot.drawer.list"].firstMatch
        XCTAssertTrue(agent.isHittable)
        XCTAssertGreaterThanOrEqual(agent.frame.height, 43)
        XCTAssertGreaterThanOrEqual(list.frame.minY, agent.frame.maxY - 1)
        XCTAssertEqual(front.frame.minY, app.frame.minY, accuracy: 1)
        XCTAssertEqual(front.frame.height, app.frame.height, accuracy: 1)
        XCTAssertGreaterThanOrEqual(front.frame.minX, app.frame.width * 0.82 - 1)
        XCTAssertLessThanOrEqual(front.frame.minX, app.frame.width * 0.85 + 1)
        let search = app.buttons["inkbot.drawer.search"].firstMatch
        let inbox = app.buttons["inkbot.drawer.inbox"].firstMatch
        let settings = app.buttons["inkbot.drawer.settings"].firstMatch
        for control in [search, inbox, settings] {
            XCTAssertTrue(control.isHittable)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44)
            XCTAssertLessThanOrEqual(control.frame.maxX, front.frame.minX + 1)
        }
        XCTAssertLessThanOrEqual(search.frame.maxY, inbox.frame.minY + 1)
        XCTAssertEqual(search.frame.minX, inbox.frame.minX, accuracy: 1)
        XCTAssertLessThan(inbox.frame.maxY, settings.frame.minY)
        XCTAssertFalse(app.textFields["inkbot.drawer.search"].exists)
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
        checkHomeHeader(.sessions, in: app)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        shot.name = "13-soft-edge"
        add(shot)
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let footer = app.buttons["inkbot.drawer.settings"].firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
        let bottom = footer.frame.maxY
        let title = app.buttons["inkbot.drawer.agent"].firstMatch
        let top = title.frame.minY
        let drawerList = app.tables["inkbot.drawer.list"].firstMatch
        XCTAssertGreaterThanOrEqual(drawerList.frame.minY, title.frame.maxY - 1)
        let tools = drawerList.cells["inkbot.drawer.tools"].firstMatch
        let search = app.buttons["inkbot.drawer.search"].firstMatch
        XCTAssertTrue(tools.isHittable)
        XCTAssertTrue(search.isHittable)
        // A drag across a short workspace must neither open a tool nor move its fixed edges.
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = tools.coordinate(withNormalizedOffset: center)
        let end = search.coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.15, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(tools.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertFalse(app.tables["inkbot.tools.list"].exists)
        XCTAssertEqual(footer.frame.maxY, bottom, accuracy: 1)
        XCTAssertEqual(title.frame.minY, top, accuracy: 1)
        let drawer = XCTAttachment(screenshot: app.screenshot())
        drawer.lifetime = .keepAlways
        drawer.name = "14-drawer-edge"
        add(drawer)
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
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(app.tabButton(id: "tab-artifacts", label: "资料库").isSelected)
        XCTAssertFalse(close.exists)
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
        let share = app.buttons["file.share"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        XCTAssertEqual(save.label, "保存到“文件”")
        XCTAssertTrue(share.waitForExistence(timeout: 4))
        XCTAssertEqual(share.label, "分享")
        XCTAssertTrue(save.isHittable && share.isHittable)
        XCTAssertTrue(app.staticTexts["file.transfer.size"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(status.label, "无法预览")
        taskScreenshot(app, "file-archive")
        app.buttons["file.more"].firstMatch.tap()
        let process = app.buttons["file.process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout: 4))
        XCTAssertFalse(app.menus.buttons["file.share"].exists)
        XCTAssertFalse(app.menus.buttons["file.save"].exists)
        // The transfer menu can cover the upper centre of the screen. Dismiss it
        // on the backdrop and wait for UIKit to return control to the preview.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.78)).tap()
        XCTAssertTrue(process.waitForNonExistence(timeout: 4))
        XCTAssertTrue(share.isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.collectionViews["artifacts.list"].firstMatch.waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "会话中生成的文件和链接")).firstMatch.waitForExistence(timeout: 14))
        taskScreenshot(app, "library-empty")
        #endif
    }

    @MainActor func testWorkDocumentPreview() throws {
        let app = try workDemo(library: true, files: true)
        let row = app.cells["artifact-row-产品周报.md"].firstMatch
        row.tap()
        XCTAssertTrue(app.buttons["file.more"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["file.close"].firstMatch.tap()
        app.buttons["inkbot.library.layout"].firstMatch.tap()
        XCTAssertLessThan(row.frame.width, app.frame.width / 2)
        taskScreenshot(app, "library-preview")
        app.buttons["inkbot.library.layout"].firstMatch.tap()
    }

    /// Creating a card from the task dashboard must not push the standalone
    /// board underneath the editor. One dismissal returns to the same segment.
    @MainActor func testTaskSectionEditorReturnsToDashboard() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone task dashboard")
        let app = try launchDirectoryFixture("HQN_UI_CREDENTIALS")
        let tasks = app.tabButton(id: "tab-jobs", label: "任务")
        tasks.tap()
        let segments = app.segmentedControls["inkbot.tasks.source"].firstMatch
        let board = segments.buttons["看板"].firstMatch
        XCTAssertTrue(board.wait(for: \.isHittable, toEqual: true, timeout: 12))
        board.tap()
        XCTAssertTrue(board.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let create = app.buttons["inkbot.tasks.new"].firstMatch
        XCTAssertTrue(create.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        create.tap()
        let item = app.descendants(matching: .any)["inkbot.tasks.createSection"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let editor = app.descendants(matching: .any)["kanban.new.title"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        taskScreenshot(app, "dashboard-board-editor")
        app.buttons["sheet.close"].firstMatch.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        XCTAssertTrue(board.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(board.isSelected)
        XCTAssertTrue(tasks.isSelected)
        XCTAssertTrue(create.isHittable)
        XCTAssertFalse(app.buttons["kanban.new"].exists)
        taskScreenshot(app, "dashboard-board-return")
    }

    @MainActor func testWorkDashboard() throws {
        let app = try workDemo(library: false)
        let active = app.cells["inkbot.schedule.default|demo-running"].firstMatch
        let issue = app.cells["inkbot.schedule.default|demo-error"].firstMatch
        taskScreenshot(app, "44-work-dashboard")
        XCTAssertTrue(active.exists && issue.exists)
        let filter = app.buttons["inkbot.tasks.views"].firstMatch
        func chooseStatus(_ id: String, label: String) {
            XCTAssertTrue(filter.waitForExistence(timeout: 4))
            filter.tap()
            let option = app.descendants(matching: .any)["inkbot.tasks.status." + id].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 4))
            XCTAssertEqual(option.label, label)
            option.tap()
            XCTAssertEqual(filter.value as? String, label)
        }
        for id in ["attention", "running", "today", "upcoming", "recent"] {
            XCTAssertFalse(app.buttons["inkbot.group." + id].exists)
        }
        let daily = app.cells["inkbot.schedule.default|demo-brief"].firstMatch
        XCTAssertLessThan(issue.frame.minY, active.frame.minY)
        XCTAssertLessThan(active.frame.minY, daily.frame.minY)
        XCTAssertFalse(app.cells["inkbot.completed.default|demo-brief"].exists)
        XCTAssertFalse(app.cells["inkbot.tasks.recommendation.morning-brief"].exists)
        chooseStatus("paused", label: "已暂停")
        XCTAssertTrue(app.cells["inkbot.schedule.default|demo-paused"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(active.exists)
        chooseStatus("completed", label: "已结束")
        XCTAssertTrue(app.cells["inkbot.completed.default|demo-ended"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.cells["inkbot.completed.default|demo-brief"].exists)
        taskScreenshot(app, "46-work-history")
        chooseStatus("enabled", label: "已开启")
        let pause = app.buttons["暂停"].firstMatch
        let run = app.buttons["立即运行"].firstMatch
        daily.swipeLeft()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        XCTAssertTrue(run.waitForExistence(timeout: 3))
        XCTAssertLessThan(run.frame.midX, pause.frame.midX)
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
        let titles = ["全部", "图片", "文件", "其他"]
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
        bar.buttons["图片"].tap()
        XCTAssertTrue(bar.buttons["图片"].isSelected)
        XCTAssertFalse(archive.exists)
        XCTAssertFalse(document.exists)
        XCTAssertEqual(bar.buttons.allElementsBoundByIndex.map(\.label), titles)
        bar.buttons["全部"].tap()
        XCTAssertTrue(document.waitForExistence(timeout: 4))
        XCTAssertTrue(sheet.exists)
        XCTAssertTrue(archive.exists)
    }

    @MainActor func testLibraryLayoutSwipe() throws {
        let app = try workDemo(library: true)
        let row = app.cells["artifact-row-产品周报.md"].firstMatch
        let layout = app.buttons["inkbot.library.layout"].firstMatch
        let gridInitially = row.frame.width < app.frame.width * 0.75
        if gridInitially { layout.tap() }
        XCTAssertEqual(layout.label, "网格")
        XCTAssertGreaterThan(row.frame.width, app.frame.width * 0.75)
        let pin = app.buttons["固定"].firstMatch
        let remove = app.buttons["移除"].firstMatch
        row.swipeRight()
        XCTAssertFalse(app.buttons["file.close"].exists)
        XCTAssertFalse(pin.exists || remove.exists)
        XCTAssertFalse(app.buttons["inkbot.drawer.front"].exists)
        row.swipeLeft()
        XCTAssertTrue(pin.waitForExistence(timeout: 4))
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        XCTAssertLessThan(pin.frame.midX, remove.frame.midX)
        XCTAssertEqual(layout.label, "网格", "Swiping a file must not switch layouts")
        taskScreenshot(app, "40-list-swipe")
        app.staticTexts["inkbot.library.heading"].firstMatch.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 4))
        XCTAssertFalse(pin.exists)
        XCTAssertGreaterThan(row.frame.width, app.frame.width * 0.75)
        layout.tap()
        XCTAssertLessThan(row.frame.width, app.frame.width * 0.75)
        XCTAssertEqual(layout.label, "列表")
        taskScreenshot(app, "39-grid-swipe")
        if !gridInitially { layout.tap() }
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

    /// Exercise the hidden list bar → visible chat bar, with enough history under the title.
    @MainActor func testSessionsOpenAndReopenLongChat() throws {
        let app = try listDemo(["-InkBotConversationPreview", "YES",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"])
        let row = app.cells["session-row-demo-thread-0"].firstMatch
        let title = app.buttons["inkbot.chat.title"].firstMatch
        for pass in 1...2 {
            XCTAssertTrue(row.waitForExistence(timeout: 6))
            row.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 6))
            XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 6))
            XCTAssertTrue(title.isHittable)
            taskScreenshot(app, "chat-edge-\(pass)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["inkbot.navigation"].firstMatch.waitForExistence(timeout: 6))
        }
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
        let title = app.buttons["inkbot.chat.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        taskScreenshot(app, "feather-chat")
        checkChatName(title, topic: "产品周报", owner: "Hermes")
        XCTAssertEqual(title.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertGreaterThan(title.frame.minY, 0)
        XCTAssertLessThan(title.frame.minY, 100)
        XCTAssertTrue(title.isHittable)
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
        for id in ["chat.more.info", "chat.more.bot-chats", "chat.more.pin", "chat.more.advanced",
                   "chat.more.diagnostics", "chat.more.prices", "chat.more.usage", "chat.more.prompts",
                   "chat.more.branch", "chat.more.export", "chat.more.unread", "chat.menu.read-replies",
                   "Tool Calls", "工具调用"] {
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

    @MainActor func testPhoneDrawerWorkspace() throws {
        let app = try workDemo(library: true)
        let menu = app.buttons["inkbot.navigation"].firstMatch
        let source = app.cells["artifact-row-产品周报.md"].firstMatch
        menu.tap()
        let front = app.buttons["inkbot.drawer.front"].firstMatch
        let allTools = app.cells["inkbot.drawer.tools"].firstMatch
        let search = app.buttons["inkbot.drawer.search"].firstMatch
        XCTAssertTrue(allTools.waitForExistence(timeout: 5))
        XCTAssertTrue(front.exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let elements = app.descendants(matching: .any)
        for suffix in ["agent", "search", "inbox", "tools", "usage", "settings"] {
            let matches = elements.matching(identifier: "inkbot.drawer." + suffix)
            XCTAssertEqual(matches.count, 1, suffix)
            XCTAssertTrue(matches.firstMatch.isHittable, suffix)
            XCTAssertGreaterThanOrEqual(matches.firstMatch.frame.height, 44, suffix)
        }
        let duplicates = NSPredicate(format: "identifier BEGINSWITH 'inkbot.drawer.tab.' OR identifier BEGINSWITH 'inkbot.drawer.chat.'")
        XCTAssertEqual(elements.matching(duplicates).count, 0)
        for suffix in ["group.tabs", "group.recent", "archived-chats", "compose", "quick-actions", "tools-toggle"] {
            XCTAssertFalse(elements["inkbot.drawer." + suffix].exists, suffix)
        }
        XCTAssertFalse(app.textFields["inkbot.drawer.search"].exists)
        let groupNames = [("workspace", "工作空间"), ("tools", "常用工具"), ("management", "管理")]
        var headers: [CGRect] = []
        for (id, title) in groupNames {
            let heading = elements["inkbot.drawer.group." + id].firstMatch
            XCTAssertTrue(heading.exists)
            XCTAssertEqual(heading.label, title)
            headers.append(heading.frame)
        }
        XCTAssertLessThanOrEqual(headers[0].maxY, search.frame.minY + 1)
        XCTAssertLessThanOrEqual(headers[1].maxY, allTools.frame.minY + 1)
        XCTAssertLessThanOrEqual(headers[2].maxY, app.buttons["inkbot.drawer.usage"].frame.minY + 1)
        for header in headers.dropFirst() {
            XCTAssertEqual(header.minX, headers[0].minX, accuracy: 1)
            XCTAssertEqual(header.height, headers[0].height, accuracy: 1)
        }
        taskScreenshot(app, "phone-workspace")

        allTools.tap()
        let list = app.tables["inkbot.tools.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertFalse(front.exists)
        XCTAssertFalse(elements["inkbot.tools.quick-actions"].exists)
        taskScreenshot(app, "phone-tools")
        // A real visit to the directory belongs on the back stack. Its
        // launcher must stay closed both here and when leaving the directory.
        let capabilities = list.cells["inkbot.tools.capabilities"].firstMatch
        XCTAssertTrue(capabilities.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capabilities.tap()
        let hub = elements["capabilities.row.connectors"].firstMatch
        XCTAssertTrue(hub.waitForExistence(timeout: 6))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(capabilities.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(front.exists)
        app.buttons["inkbot.tools.search"].firstMatch.tap()
        let field = app.searchFields["inkbot.tools.search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("capabilities")
        XCTAssertTrue(app.cells["inkbot.tools.capabilities"].firstMatch.waitForExistence(timeout: 6))
        taskScreenshot(app, "phone-tools-search")
        closeSearchField(in: app)
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        checkDrawerReturn(in: app, to: source)

        // A pinned tool opens the same hub directly, with no directory to pop.
        menu.tap()
        let pinned = app.cells["inkbot.drawer.capabilities"].firstMatch
        XCTAssertTrue(pinned.wait(for: \.isHittable, toEqual: true, timeout: 5))
        pinned.tap()
        XCTAssertTrue(hub.waitForExistence(timeout: 6))
        XCTAssertFalse(list.exists)
        XCTAssertFalse(front.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        checkDrawerReturn(in: app, to: source)

        menu.tap()
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)

        search.tap()
        let global = app.searchFields["more.search.field"].firstMatch
        XCTAssertTrue(global.waitForExistence(timeout: 6))
        XCTAssertFalse(front.exists)
        // No tap-to-focus workaround. The first keystrokes must reach search.
        global.typeText("Otto")
        let bots = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'more.result.bots.'"))
        XCTAssertTrue(bots.firstMatch.waitForExistence(timeout: 6))
        taskScreenshot(app, "phone-global-search")
        app.buttons["inkbot.search.close"].firstMatch.tap()
        XCTAssertTrue(global.waitForNonExistence(timeout: 5))
        checkDrawerReturn(in: app, to: source)
    }

    /// A detail result belongs above the search. A different tab takes over
    /// navigation and must not leave an orphaned search on the original tab.
    @MainActor func testPhoneSearchDestinationStack() throws {
        let app = try workDemo(library: false)
        let field = app.searchFields["more.search.field"].firstMatch
        let source = app.cells["inkbot.schedule.default|demo-brief"].firstMatch
        func search(_ text: String) {
            app.buttons["inkbot.navigation"].firstMatch.tap()
            let entry = app.buttons["inkbot.drawer.search"].firstMatch
            XCTAssertTrue(entry.wait(for: \.isHittable, toEqual: true, timeout: 5))
            entry.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText(text)
        }

        search("theme")
        let theme = app.cells["more.result.settings.app:appearance"].firstMatch
        XCTAssertTrue(theme.wait(for: \.isHittable, toEqual: true, timeout: 8))
        theme.tap()
        let appearance = app.descendants(matching: .any)["settings.appearance-list"].firstMatch
        XCTAssertTrue(appearance.waitForExistence(timeout: 8))
        taskScreenshot(app, "search-appearance")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(theme.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(field.value as? String, "theme")
        XCTAssertFalse(app.buttons["settings.close"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        app.buttons["inkbot.search.close"].firstMatch.tap()
        checkDrawerReturn(in: app, to: source)

        search("artifacts")
        let library = app.cells["more.result.goTo.tab-artifacts"].firstMatch
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 8))
        library.tap()
        XCTAssertTrue(app.collectionViews["artifacts.list"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.tabButton(id: "tab-artifacts", label: "资料库").isSelected)
        app.tabButton(id: "tab-jobs", label: "任务").tap()
        checkDrawerReturn(in: app, to: source)
        XCTAssertFalse(field.exists)
    }

    @MainActor func testPhoneDrawerToolPins() throws {
        let app = try listDemo()
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let drawer = app.tables["inkbot.drawer.list"].firstMatch
        let allTools = drawer.cells["inkbot.drawer.tools"].firstMatch
        XCTAssertTrue(allTools.waitForExistence(timeout: 6))
        func pins() -> [String] {
            drawer.cells.allElementsBoundByIndex.compactMap { row in
                let id = row.identifier
                guard id.hasPrefix("inkbot.drawer."), id != "inkbot.drawer.tools" else { return nil }
                return String(id.dropFirst("inkbot.drawer.".count))
            }
        }
        func select(_ action: String, on row: XCUIElement) {
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
            row.press(forDuration: 0.9)
            let item = app.descendants(matching: .any)["inkbot.tools." + action].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 4), action)
            if action == "up" { taskScreenshot(app, "phone-tool-actions") }
            item.tap()
            XCTAssertTrue(item.waitForNonExistence(timeout: 5))
        }
        let original = pins()
        XCTAssertFalse(original.isEmpty)
        allTools.tap()
        let directory = app.tables["inkbot.tools.list"].firstMatch
        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        // Work with an unpinned tool from the active gateway. Preserve the user's original order.
        let tool = try XCTUnwrap(directory.cells.allElementsBoundByIndex.first { cell in
            let id = cell.identifier
            return id.hasPrefix("inkbot.tools.") && !original.contains(String(id.dropFirst("inkbot.tools.".count)))
        })
        let id = String(tool.identifier.dropFirst("inkbot.tools.".count))
        XCTAssertNotEqual(id, "quick-actions")
        for _ in 0..<3 where !tool.isHittable { directory.swipeUp() }
        select("pin", on: tool)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        checkDrawerReturn(in: app, to: app.cells["session-row-demo-chat-0"].firstMatch)
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let pinned = drawer.cells["inkbot.drawer." + id].firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
        XCTAssertEqual(pins(), original + [id])
        select("up", on: pinned)
        var moved = original
        moved.insert(id, at: original.count - 1)
        XCTAssertEqual(pins(), moved)
        select("down", on: pinned)
        XCTAssertEqual(pins(), original + [id])
        select("unpin", on: pinned)
        XCTAssertTrue(pinned.waitForNonExistence(timeout: 5))
        XCTAssertEqual(pins(), original)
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
        let select = app.buttons["library.select"].firstMatch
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
        checkHomeHeader(.artifacts, in: app)
        let search = app.buttons["artifacts.search"].firstMatch
        XCTAssertFalse(app.buttons["inkbot.library.filter"].exists)
        XCTAssertFalse(app.buttons["library.filterFiles"].exists)
        XCTAssertEqual(select.label, "选择")
        XCTAssertEqual(layout.label, startedInGrid ? "列表" : "网格")
        search.tap()
        let field = app.searchFields["artifacts.search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(".md")
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 4))
        cancelSearch(.artifacts, in: app)
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable)
        layout.tap()
        XCTAssertTrue(layout.wait(for: \.label, toEqual: startedInGrid ? "网格" : "列表", timeout: 5))
        checkLayout(grid: !startedInGrid)
        layout.tap()
        XCTAssertTrue(layout.wait(for: \.label, toEqual: startedInGrid ? "列表" : "网格", timeout: 5))
        checkLayout(grid: startedInGrid)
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
        categories.buttons["其他"].tap()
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
        // The drawer owns the delivery inbox. Back returns to the same schedule list.
        let inbox = app.buttons["inkbot.drawer.inbox"].firstMatch
        XCTAssertFalse(app.buttons["inkbot.tasks.inbox"].exists)
        XCTAssertFalse(app.buttons["jobs.inbox"].exists)
        app.buttons["inkbot.navigation"].firstMatch.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        XCTAssertTrue((inbox.value as? String ?? "").isEmpty)
        inbox.tap()
        XCTAssertTrue(app.buttons["cron-inbox.filter"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["cron-inbox.empty"].firstMatch.waitForExistence(timeout: 8))
        taskScreenshot(app, "phone-inbox-empty")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        checkDrawerReturn(in: app, to: options)
        XCTAssertFalse(app.buttons["inkbot.tasks.inbox"].exists)
        checkHomeHeader(.jobs, in: app)
        app.buttons["inkbot.tasks.search"].firstMatch.tap()
        let field = app.searchFields["inkbot.tasks.search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        taskScreenshot(app, "tasks-search")
        cancelSearch(.jobs, in: app)
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        let paused = app.descendants(matching: .any)["inkbot.tasks.status.paused"].firstMatch
        XCTAssertTrue(paused.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["定时"].exists)
        taskScreenshot(app, "33-task-more")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.82)).tap()
        XCTAssertTrue(paused.waitForNonExistence(timeout: 4))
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
                               "-InkBotDebugTabMotionDump", "YES",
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
        checkHomeHeader(.sessions, in: app)
        let search = app.buttons["sessions.search"].firstMatch
        let initial = search.frame
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.73))
        let higher = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.49))
        lower.press(forDuration: 0.05, thenDragTo: higher)
        // The size must persist after UIScrollView has finished springing back.
        Thread.sleep(forTimeInterval: 0.85)
        XCTAssertEqual(search.frame.minY, initial.minY, accuracy: 1)
        XCTAssertEqual(search.frame.height, initial.height, accuracy: 1)
        listShot(app, "07-compact")
        for page in [HomePage.bots, .jobs, .artifacts, .sessions] {
            let id = "tab-" + page.rawValue
            app.tabButton(id: id, label: page.title).tap()
            checkHomeHeader(page, in: app)
            let rect = app.buttons[page.searchID].firstMatch.frame
            XCTAssertEqual(rect.midY, initial.midY, accuracy: 1, page.title)
            XCTAssertEqual(rect.width, initial.width, accuracy: 1, page.title)
            listShot(app, "primary-" + id)
        }
        higher.press(forDuration: 0.05, thenDragTo: lower)
        Thread.sleep(forTimeInterval: 0.65)
        XCTAssertEqual(search.frame.height, initial.height, accuracy: 1)
        XCTAssertEqual(search.frame.midY, initial.midY, accuracy: 1)
        #endif
    }

    @MainActor private func listDemo(_ extra: [String] = [], preview: Bool = true, appearance: String? = nil) throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone lists")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-InkBotDemoAllGateways", "YES", "-InkBotDemoSessions", "YES",
                               "-InkBotDebugSessionsPreview", preview ? "YES" : "NO", "-InkBotDebugAppearance", appearance ?? directoryAppearance,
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
        openAgentPicker(in: app)
        let choice = app.buttons["inkbot.choose.otto"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["管理智能体"].exists)
        XCTAssertFalse(app.buttons["Manage Agents"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        listShot(app, "agent-picker")
        choice.tap()
        XCTAssertTrue(app.buttons["inkbot.drawer.agent"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.cells["session-row-demo-chat-0"].exists)
        let compose = app.buttons["sessions.compose"].firstMatch
        XCTAssertTrue(compose.waitForExistence(timeout: 5))
        XCTAssertEqual(compose.value as? String, "Otto")
        compose.tap()
        let start = app.buttons["new-chat-start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        XCTAssertTrue(start.label.contains("Otto"), start.label)
        listShot(app, "new-chat")
        start.tap()
        let chat = app.tables["chat.table"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 8))
        XCTAssertFalse(start.exists)
        taskScreenshot(app, "new-chat-ready")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(chat.waitForNonExistence(timeout: 5))
        XCTAssertTrue(compose.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(start.exists)
        XCTAssertEqual(compose.value as? String, "Otto")
    }

    @MainActor func testSessionFilterKeepsNewChatAgent() throws {
        let app = try listDemo(["-hqn.newChatAsksProject", "YES"])
        let compose = app.buttons["sessions.compose"].firstMatch
        XCTAssertEqual(compose.value as? String, "Hermes")
        app.buttons["sessions.filter"].firstMatch.tap()
        let filters = app.descendants(matching: .any)["sessions.filter.filters"].firstMatch
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
        filters.tap()
        let otto = app.buttons["sessions.chip.otto"].firstMatch
        XCTAssertTrue(otto.waitForExistence(timeout: 5))
        otto.tap()
        XCTAssertTrue(app.cells["session-row-demo-chat-0"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.cells["session-row-demo-chat-1"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["sessions.pageTitle"].firstMatch.label, "会话")
        XCTAssertEqual(compose.value as? String, "Hermes")
        compose.tap()
        let start = app.buttons["new-chat-start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        XCTAssertTrue(start.label.contains("Hermes"), start.label)
    }

    @MainActor func testPhoneSessionMenu() throws {
        let app = try listDemo(["-inkbot.phone.rowLayout", "compact"])
        checkHomeHeader(.sessions, in: app)
        app.buttons["sessions.filter"].firstMatch.tap()
        let filters = app.descendants(matching: .any)["sessions.filter.filters"].firstMatch
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["inkbot.search.sessions.filter"].exists)
        XCTAssertFalse(app.buttons["列表布局"].exists)
        taskScreenshot(app, "31-session-more")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.82)).tap()
        XCTAssertTrue(filters.waitForNonExistence(timeout: 4))
        app.buttons["sessions.search"].firstMatch.tap()
        XCTAssertTrue(app.searchFields["sessions.search.field"].firstMatch.waitForExistence(timeout: 6))
        taskScreenshot(app, "sessions-search")
        cancelSearch(.sessions, in: app)
    }

    @MainActor func testDrawerInboxReturnsToSessions() throws {
        let app = try listDemo(["-InkBotDemoInbox", "YES"])
        let menu = app.buttons["inkbot.navigation"].firstMatch
        let row = app.buttons["inkbot.drawer.inbox"].firstMatch
        let front = app.buttons["inkbot.drawer.front"].firstMatch
        XCTAssertFalse(app.buttons["sessions.inbox"].exists)
        XCTAssertFalse(row.exists)
        let unreadValue = NSPredicate(format: "value CONTAINS %@", "1")
        let unreadOnMenu = XCTNSPredicateExpectation(predicate: unreadValue, object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [unreadOnMenu], timeout: 5), .completed)
        XCTAssertEqual(menu.frame.width, 44, accuracy: 1)
        taskScreenshot(app, "phone-sidebar-unread")
        menu.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, "收件箱")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertTrue(front.exists)
        XCTAssertFalse((row.value as? String ?? "").isEmpty)
        taskScreenshot(app, "phone-workspace-unread")
        row.tap()
        let filter = app.buttons["cron-inbox.filter"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["收件箱"].firstMatch.exists)
        XCTAssertFalse(app.buttons["tab-sessions"].exists)
        XCTAssertFalse(front.exists)
        XCTAssertFalse(menu.exists)
        let message = app.buttons["cron-inbox.row.demo-brief-run"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        XCTAssertTrue(message.isHittable)
        taskScreenshot(app, "phone-inbox")
        message.tap()
        let followUp = app.buttons["ai-inbox.follow-up"].firstMatch
        XCTAssertTrue(followUp.waitForExistence(timeout: 6))
        XCTAssertTrue(followUp.isHittable)
        XCTAssertTrue(app.buttons["ai-inbox.more"].exists)
        taskScreenshot(app, "phone-inbox-detail")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(message.waitForExistence(timeout: 6))
        filter.tap()
        let unread = app.descendants(matching: .any)["cron-inbox.filter.unread"].firstMatch
        XCTAssertTrue(unread.waitForExistence(timeout: 4))
        taskScreenshot(app, "phone-inbox-filter")
        unread.tap()
        XCTAssertTrue(unread.waitForNonExistence(timeout: 4))
        XCTAssertEqual(filter.value as? String, "未读")
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["cron-inbox.empty"].firstMatch.waitForExistence(timeout: 5))
        taskScreenshot(app, "phone-inbox-read")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        checkDrawerReturn(in: app, to: app.cells["session-row-demo-chat-0"].firstMatch)
        XCTAssertFalse((menu.value as? String ?? "").contains("1"))
        XCTAssertEqual(menu.frame.width, 44, accuracy: 1)
        menu.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue((row.value as? String ?? "").isEmpty)
    }

    @MainActor func testInboxSwipeUndo() throws {
        let app = try listDemo(["-InkBotDemoInbox", "YES", "-InkBotDebugUndoSeconds", "30"])
        app.buttons["inkbot.navigation"].firstMatch.tap()
        let inbox = app.buttons["inkbot.drawer.inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        inbox.tap()
        let message = app.buttons["cron-inbox.row.demo-brief-run"].firstMatch
        let other = app.buttons["cron-inbox.row.demo-summary-run"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        XCTAssertEqual(message.value as? String, "未读")
        let archive = app.buttons["cron-inbox.swipe.archive"].firstMatch
        let read = app.buttons["cron-inbox.swipe.read"].firstMatch
        let undo = app.buttons["undo-pill.undo"].firstMatch
        message.swipeRight()
        XCTAssertFalse(app.buttons["ai-inbox.follow-up"].exists)
        XCTAssertFalse(archive.exists || read.exists)
        message.swipeLeft()
        XCTAssertTrue(archive.waitForExistence(timeout: 4))
        XCTAssertTrue(read.waitForExistence(timeout: 4))
        XCTAssertLessThan(read.frame.midX, archive.frame.midX)
        XCTAssertFalse(undo.exists)
        taskScreenshot(app, "inbox-swipe-actions")
        archive.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(message.waitForNonExistence(timeout: 4))
        XCTAssertTrue(other.exists)
        XCTAssertFalse(app.buttons["ai-inbox.follow-up"].exists)
        taskScreenshot(app, "inbox-archive-undo")
        undo.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 4))
        XCTAssertEqual(message.value as? String, "未读")
        XCTAssertTrue(message.isHittable)
        XCTAssertFalse(archive.exists || read.exists)
        taskScreenshot(app, "inbox-archive-restored")
    }

    @MainActor func testSessionSwipeDeleteUndo() throws {
        let app = try listDemo(["-InkBotDebugUndoSeconds", "30", "-InkBotDebugNoSwipePeek", "YES"])
        let row = app.cells["session-row-demo-chat-0"].firstMatch
        let next = app.cells["session-row-demo-chat-1"].firstMatch
        let delete = app.buttons["删除"].firstMatch
        let archive = app.buttons["归档"].firstMatch
        let undo = app.buttons["undo-pill.undo"].firstMatch
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: row.frame.midY / app.frame.height))
        func dragRight() {
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * 0.60, dy: 0)))
            XCTAssertTrue(delete.waitForNonExistence(timeout: 4))
            XCTAssertFalse(archive.exists || app.buttons["inkbot.drawer.front"].exists)
            XCTAssertTrue(row.waitForExistence(timeout: 3))
        }
        func reveal() {
            row.swipeLeft()
            XCTAssertTrue(delete.waitForExistence(timeout: 4))
            XCTAssertTrue(archive.waitForExistence(timeout: 4))
            XCTAssertLessThan(archive.frame.midX, delete.frame.midX)
            XCTAssertFalse(undo.exists, "A full swipe only reveals actions")
        }
        dragRight()
        for title in ["固定", "标为未读", "标为已读"] { XCTAssertFalse(app.buttons[title].exists) }
        reveal()
        XCTAssertFalse(app.buttons["固定"].exists)
        taskScreenshot(app, "session-swipe-actions")
        dragRight()
        reveal()
        app.staticTexts["sessions.pageTitle"].firstMatch.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 4))
        XCTAssertFalse(archive.exists || undo.exists)
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        reveal()
        delete.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(row.waitForNonExistence(timeout: 4))
        XCTAssertTrue(next.exists)
        taskScreenshot(app, "session-delete-undo")
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 4))
        XCTAssertLessThan(row.frame.midY, next.frame.midY)
        XCTAssertTrue(row.isHittable)
        XCTAssertFalse(archive.exists || delete.exists)
        taskScreenshot(app, "session-delete-restored")
    }

    @MainActor func testSessionSwipeSingleOpenAndIdle() throws {
        let app = try listDemo(["-InkBotDebugNoSwipePeek", "YES"], appearance: "dark")
        let first = app.cells["session-row-demo-chat-0"].firstMatch
        let second = app.cells["session-row-demo-chat-1"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        let bounds = second.frame
        let deletes = app.buttons.matching(identifier: "删除")
        first.swipeLeft()
        XCTAssertTrue(deletes.firstMatch.waitForExistence(timeout: 4))
        second.swipeLeft()
        XCTAssertTrue(deletes.firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(deletes.count, 1)
        XCTAssertTrue(bounds.contains(CGPoint(x: deletes.firstMatch.frame.midX, y: deletes.firstMatch.frame.midY)))
        XCTAssertTrue(first.isHittable)
        taskScreenshot(app, "session-swipe-dark")
        XCTAssertTrue(deletes.firstMatch.waitForNonExistence(timeout: 8), "An idle row closes itself")
        XCTAssertTrue(second.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["归档"].exists || app.buttons["undo-pill.undo"].exists)
        XCTAssertTrue(first.isHittable && second.isHittable)
    }

    @MainActor func testSessionSwipeClosesForDrawer() throws {
        let app = try listDemo(["-InkBotDebugNoSwipePeek", "YES"])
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

    @MainActor func testSearchOpensOnTapAndReturnsToList() throws {
        let app = try listDemo()
        let heading = app.staticTexts["sessions.pageTitle"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        let start = heading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 130)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        let search = app.buttons["sessions.search"].firstMatch
        let origin = search.frame
        // Touch the edge, away from the centered glyph and label.
        search.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        let field = app.searchFields["sessions.search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(search.exists)
        listShot(app, "header-search")
        cancelSearch(.sessions, in: app)
        checkHomeHeader(.sessions, in: app)
        XCTAssertEqual(search.frame.midY, origin.midY, accuracy: 1)
        XCTAssertTrue(app.cells["session-row-demo-chat-0"].firstMatch.isHittable)
    }

    @MainActor func testListAgentShortcuts() throws {
        let app = try listDemo(["-InkBotDebugNoSwipePeek", "YES"])
        app.tabButton(id: "tab-bots", label: "智能体").tap()
        let otto = app.cells["bot-row-Mac Studio-otto"].firstMatch
        XCTAssertTrue(otto.waitForExistence(timeout: 8))
        let history = app.buttons["历史会话"].firstMatch
        let create = app.buttons["新建聊天"].firstMatch
        otto.swipeLeft()
        XCTAssertTrue(history.waitForExistence(timeout: 4))
        XCTAssertTrue(create.waitForExistence(timeout: 4))
        XCTAssertLessThan(history.frame.midX, create.frame.midX)
        taskScreenshot(app, "shortcuts")
        history.tap()
        let close = app.buttons["inkbot.space.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["inkbot.space.name"].firstMatch.label, "Otto")
        let sessions = app.tables["inkbot.space.list"].cells
        XCTAssertTrue(sessions.matching(NSPredicate(format: "label BEGINSWITH %@", "智能硬件行业简报")).firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(sessions.matching(NSPredicate(format: "label BEGINSWITH %@", "产品周报")).firstMatch.exists)
        listShot(app, "history")
        close.tap()
        XCTAssertTrue(otto.waitForExistence(timeout: 5))
        otto.swipeLeft()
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
        // The activity indicator belongs to the leading avatar. Tapping the
        // rest of the row would open the agent's own chat instead.
        let face = otto.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        face.withOffset(CGVector(dx: 40, dy: 0)).tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 8))
        let title = app.buttons["inkbot.chat.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        listShot(app, "running-chat")
        checkChatName(title, topic: "智能硬件行业简报", owner: "Otto")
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
        checkHomeHeader(.bots, in: app)
        more.tap()
        let menu = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@", ["bots.manageAgents", "inkbot.tool.spawn-tree", "bots.showHidden"])).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["inkbot.search.bots.filter"].exists)
        XCTAssertFalse(app.buttons["bots.groupByDevice"].exists || app.buttons["bots.all-chats"].exists)
        taskScreenshot(app, "32-agents-more")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.82)).tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 4))
        app.buttons["bots.search"].firstMatch.tap()
        let field = app.searchFields["bots.search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Otto")
        XCTAssertTrue(app.cells["bot-row-Mac Studio-otto"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells["bot-row-Mac Studio-default"].firstMatch.waitForNonExistence(timeout: 5))
        taskScreenshot(app, "agents-search")
        cancelSearch(.bots, in: app)
        XCTAssertTrue(app.cells["bot-row-Mac Studio-default"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testReadableRowsAtAccessibilitySizes() throws {
        let app = try listDemo(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
                                "-InkBotDebugSessionsRunning", "demo-chat-1"])
        let sessions = app.collectionViews["sessions.list"].firstMatch
        let first = sessions.cells["session-row-demo-chat-0"].firstMatch
        let next = sessions.cells["session-row-demo-chat-1"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        XCTAssertTrue(first.isHittable)
        XCTAssertGreaterThanOrEqual(first.frame.height, 64)
        taskScreenshot(app, "accessibility-sessions")
        // AX converts fractional row boundaries independently. Measure actual
        // overlap in points, allowing only sub-pixel rounding at the seam.
        let topRow = first.frame, lowerRow = next.frame
        let overlap = topRow.intersection(lowerRow).height
        let coordinates = XCTAttachment(string: "Row bounds \(topRow), \(lowerRow), overlap \(overlap)")
        coordinates.name = "Accessibility row bounds"
        coordinates.lifetime = .keepAlways
        add(coordinates)
        XCTAssertLessThan(overlap, 0.000001, "\(topRow), \(lowerRow)")
        first.tap()
        let input = app.textViews["composer.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        XCTAssertTrue(input.isHittable)
        XCTAssertTrue(app.frame.contains(input.frame))
        taskScreenshot(app, "accessibility-chat")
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
        func capture(_ name: String, screen: Bool = false) {
            let image = XCTAttachment(screenshot: screen ? XCUIScreen.main.screenshot() : app.screenshot())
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
        let isPhoneLayout = UIDevice.current.userInterfaceIdiom == .phone
        let botsLink = app.descendants(matching: .any).matching(identifier: "inkbot.drawer.tab.0").firstMatch
        let sessionsLink = app.descendants(matching: .any).matching(identifier: "inkbot.drawer.tab.1").firstMatch
        func revealNavigation() {
            if isPhoneLayout {
                tap(phone, "Phone navigation")
                XCTAssertTrue(app.buttons["inkbot.drawer.agent"].firstMatch.waitForExistence(timeout: 5))
                return
            }
            if botsLink.exists, botsLink.isHittable { return }
            if tablet.exists, tablet.isHittable { tap(tablet, "Tablet navigation") }
            else { tap(phone, "Phone navigation") }
            XCTAssertTrue(botsLink.waitForExistence(timeout: 5))
        }
        if !sessions.waitForExistence(timeout: 4) {
            if isPhoneLayout {
                tap(app.tabButton(id: "tab-sessions", label: "会话"), "Switch to conversations")
            } else {
                revealNavigation()
                tap(sessionsLink, "Switch to conversations")
            }
        }
        XCTAssertTrue(sessions.waitForExistence(timeout: 8))
        XCTAssertTrue(sessions.cells.firstMatch.waitForExistence(timeout: 8))
        if isPhoneLayout {
            checkHomeHeader(.sessions, in: app)
            XCTAssertFalse(app.tabBars.buttons["tab-more"].exists)
        }
        capture("01-sessions")
        revealNavigation()
        capture("02-navigation")
        if isPhoneLayout {
            let footer = app.buttons["inkbot.drawer.settings"].firstMatch
            XCTAssertTrue(footer.waitForExistence(timeout: 4))
            XCTAssertLessThanOrEqual(footer.frame.maxY, app.frame.maxY - 16)
            XCTAssertFalse(sessionsLink.exists)
            XCTAssertFalse(botsLink.exists)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "inkbot.drawer.discord-invite").firstMatch.exists)
            let front = app.buttons["inkbot.drawer.front"].firstMatch
            tap(front, "Close workspace")
            XCTAssertTrue(front.waitForNonExistence(timeout: 5))
            tap(app.tabButton(id: "tab-bots", label: "智能体"), "Switch to agents")
        } else {
            tap(botsLink, "Switch to agents")
        }
        XCTAssertTrue(bots.waitForExistence(timeout: 8))
        XCTAssertTrue(bots.cells.firstMatch.waitForExistence(timeout: 8))
        capture("03-agents")
        if isPhoneLayout {
            checkHomeHeader(.bots, in: app)
            XCTAssertTrue(app.buttons["bots.compose"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["bots.filter"].firstMatch.isHittable)
            tap(app.tabButton(id: "tab-jobs", label: "任务"), "Tasks")
            XCTAssertTrue(app.tables["inkbot.tasks"].firstMatch.waitForExistence(timeout: 5))
            checkHomeHeader(.jobs, in: app)
            let statusFilter = app.buttons["inkbot.tasks.views"].firstMatch
            XCTAssertTrue(statusFilter.isHittable)
            XCTAssertLessThanOrEqual(statusFilter.frame.maxY, app.buttons["inkbot.tasks.search"].firstMatch.frame.minY)
            capture("04-tasks")
            tap(app.tabButton(id: "tab-artifacts", label: "资料库"), "Library")
            let filter = app.buttons["library.select"].firstMatch
            func switchLayout(_ purpose: String) {
                let option = app.buttons["inkbot.library.layout"].firstMatch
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
            checkHomeHeader(.artifacts, in: app)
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
            tap(app.buttons["sessions.search"].firstMatch, "Search")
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
            XCTAssertTrue(sessions.isHittable)
            XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(sessions.frame))
            // After rotation an application screenshot can still crop to the old portrait bounds.
            capture("04-rotated", screen: true)
            XCTAssertEqual(app.collectionViews.matching(identifier: "sessions.list").count, 1)
        }
        #endif
    }

    /// The app draws these buttons in the list, UIKit draws them in chat. Check
    /// both sides against the title axis to catch shifts during navigation.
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

    @MainActor private func checkChatName(_ title: XCUIElement, topic: String?, owner: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(title.label, topic ?? owner, file: file, line: line)
        let context = title.value as? String ?? ""
        XCTAssertEqual(context.contains(owner), topic != nil, "Context: \(context)", file: file, line: line)
        if let topic { XCTAssertFalse(context.contains(topic), file: file, line: line) }
    }

    @MainActor func testChatHeaderRestoresAfterKeyboard() throws {
        let app = try listDemo()
        app.cells["session-row-demo-chat-0"].firstMatch.tap()
        let input = app.textViews["composer.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        let title = app.buttons["inkbot.chat.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let header = title.frame
        XCTAssertEqual(header.height, 44, accuracy: 1)
        input.tap()
        let keyboard = app.keyboards.firstMatch
        try XCTSkipUnless(keyboard.waitForExistence(timeout: 5), "Requires the onscreen keyboard")
        XCTAssertEqual(title.frame.height, 44, accuracy: 1)
        XCTAssertEqual(title.frame.minY, header.minY, accuracy: 1)
        checkChatName(title, topic: "产品周报", owner: "Hermes")
        listShot(app, "chat-keyboard")
        // Interactively dismiss the keyboard by dragging from the transcript across its top edge.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: app.frame.midX, dy: input.frame.minY - 45))
        let end = origin.withOffset(CGVector(dx: app.frame.midX, dy: app.frame.maxY - 15))
        start.press(forDuration: 0.08, thenDragTo: end)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(title.frame.height, 44, accuracy: 1)
        XCTAssertEqual(title.frame.minY, header.minY, accuracy: 1)
        checkChatName(title, topic: "产品周报", owner: "Hermes")
    }

    @MainActor func testChatHeaderUsesSessionOwnerAndKeepsDetailsAccessible() throws {
        let app = try listDemo()
        let compose = app.buttons["sessions.compose"].firstMatch
        XCTAssertTrue(compose.waitForExistence(timeout: 5))
        XCTAssertEqual(compose.value as? String, "Hermes")
        let other = app.cells["session-row-demo-chat-1"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        other.tap()
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.collectionViews["sessions.list"].firstMatch.waitForNonExistence(timeout: 5))
        let title = app.buttons["inkbot.chat.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        checkChatName(title, topic: "智能硬件行业简报", owner: "Otto")
        listShot(app, "13-chat-owner")
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        let name = app.buttons["inkbot.space.name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertTrue(name.label.contains("Otto") || (name.value as? String)?.contains("Otto") == true)
        XCTAssertFalse(app.descendants(matching: .any)["chat.title.info"].exists)
        taskScreenshot(app, "14-agent-space")
        app.buttons["inkbot.space.close"].firstMatch.tap()
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        checkChatName(title, topic: "智能硬件行业简报", owner: "Otto")
    }

    @MainActor private func openReadingChat(in list: XCUIElement) throws {
        // The optional title scenarios add newer chats. Cells outside the
        // viewport are virtualized until they scroll into the visible list.
        let row = list.cells["session-row-s-reading"].firstMatch
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: 12))
        for _ in 0..<4 {
            if row.waitForExistence(timeout: 1), row.isHittable { break }
            list.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 4))
        row.tap()
    }

    @MainActor private func clearTitleEditor(_ editor: XCUIElement) {
        // The keyboard may still be switching focus from the message draft.
        // Confirm the selection was deleted before typing the replacement.
        for _ in 0..<2 {
            editor.tap()
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(XCUIKeyboardKey.delete.rawValue)
            if (editor.value as? String ?? "").isEmpty { return }
        }
        XCTFail("Could not clear the current title")
    }

    /// Opt in with HQN_TITLE_REVIEW=1 on both the local morepages server and test runner.
    @MainActor func testChatTitleRejectionAndRecovery() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone &&
                          ProcessInfo.processInfo.environment["HQN_TITLE_REVIEW"] == "1", "Phone title demo")
        let app = try launchDirectoryFixture("HQN_UI_CREDENTIALS")
        let list = app.collectionViews["sessions.list"].firstMatch
        if !list.waitForExistence(timeout: 3) { app.tabButton(id: "tab-sessions", label: "会话").tap() }
        let row = list.cells["session-row-demo-review-label"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        taskScreenshot(app, "title-sessions")
        row.tap()
        let title = app.buttons["inkbot.chat.title"].firstMatch
        let original = "产品评审｜界面与交互体验检查｜0728"
        XCTAssertTrue(title.wait(for: \.label, toEqual: original, timeout: 8))
        XCTAssertLessThanOrEqual(title.frame.width, 185)
        XCTAssertTrue(app.textViews["composer.text"].firstMatch.waitForExistence(timeout: 7))
        taskScreenshot(app, "title-compact")
        title.press(forDuration: 0.7)
        let full = app.descendants(matching: .any)["inkbot.title.full"].firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertEqual(full.value as? String ?? full.label, original)
        taskScreenshot(app, "title-expanded")
        app.buttons["inkbot.title.rename"].firstMatch.tap()
        let editor = app.textViews["rename.field"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        let draft = String(repeating: "Review ", count: 15) + "0728"
        clearTitleEditor(editor)
        editor.typeText(draft)
        let save = app.buttons["inkbot.title.save"].firstMatch
        save.tap()
        let error = app.staticTexts["inkbot.title.error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        XCTAssertTrue(error.label.contains("100"))
        XCTAssertEqual(editor.value as? String, draft)
        taskScreenshot(app, "title-rejected")
        clearTitleEditor(editor)
        let updated = "Release planning and accessibility review 0730"
        editor.typeText(updated)
        save.tap()
        XCTAssertTrue(title.wait(for: \.label, toEqual: updated, timeout: 8))
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        title.press(forDuration: 0.7)
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertEqual(full.value as? String ?? full.label, updated)
        app.buttons["inkbot.title.close"].firstMatch.tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 5))
    }

    /// Long-press reads the original name, while tapping still opens the space.
    /// Cancel the edit so the other fixture tests can reuse the same chat.
    @MainActor func testChatTitleFullNameAndCancelRename() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone title")
        let app = try launchDirectoryFixture("HQN_UI_CREDENTIALS")
        let list = app.collectionViews["sessions.list"].firstMatch
        if !list.waitForExistence(timeout: 3) { app.tabButton(id: "tab-sessions", label: "会话").tap() }
        try openReadingChat(in: list)
        let title = app.buttons["inkbot.chat.title"].firstMatch
        let input = app.textViews["composer.text"].firstMatch
        let original = "Anything worth reading?"
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertTrue(title.wait(for: \.label, toEqual: original, timeout: 6))
        XCTAssertLessThanOrEqual(title.frame.width, min(184, app.frame.width / 2) + 1)
        input.tap()
        input.typeText("Draft")
        let draft = try XCTUnwrap(input.value as? String)
        XCTAssertTrue(draft.contains("Draft"))

        let space = app.buttons["inkbot.space.close"].firstMatch
        let preview = app.descendants(matching: .any)["inkbot.title.full"].firstMatch
        title.press(forDuration: 0.8)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.value as? String ?? preview.label, original)
        XCTAssertFalse(space.exists)
        taskScreenshot(app, "title-full")
        app.buttons["inkbot.title.rename"].firstMatch.tap()
        let editor = app.textViews["rename.field"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, original)
        let save = app.buttons["inkbot.title.save"].firstMatch
        XCTAssertFalse(save.isEnabled)
        clearTitleEditor(editor)
        let edited = "Review materials for the next planning meeting\n"
            + "Feedback on the search experience and accessibility improvements for the upcoming release 0729"
        editor.typeText(edited)
        XCTAssertEqual(editor.value as? String, edited)
        XCTAssertTrue(save.isEnabled)
        taskScreenshot(app, "title-edit")
        app.buttons["inkbot.title.close"].firstMatch.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.value as? String ?? preview.label, original)
        app.buttons["inkbot.title.copy"].firstMatch.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(title.label, original)
        XCTAssertEqual(input.value as? String, draft)
        XCTAssertFalse(space.exists)
        title.tap()
        XCTAssertTrue(space.waitForExistence(timeout: 5))
        space.tap()
        XCTAssertTrue(space.waitForNonExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, draft)
        input.tap()
        input.typeKey("a", modifierFlags: .command)
        input.typeText(XCUIKeyboardKey.delete.rawValue)
    }

    /// Exercise the production chat and its per-agent data through the loopback
    /// gateway, including returning to an in-progress draft after a full-screen zoom.
    @MainActor func testAgentSpaceGatewayTabsAndReturn() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone agent space")
        let app = try launchDirectoryFixture("HQN_UI_CREDENTIALS")
        let list = app.collectionViews["sessions.list"].firstMatch
        if !list.waitForExistence(timeout: 3) { app.tabButton(id: "tab-sessions", label: "会话").tap() }
        // The research profile in morepages owns enough sessions to collapse
        // the space header and still scroll through history on a tall phone.
        try openReadingChat(in: list)
        let input = app.textViews["composer.text"].firstMatch
        let title = app.buttons["inkbot.chat.title"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Anything worth reading?", timeout: 6))
        XCTAssertEqual(title.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertEqual(title.frame.height, 44, accuracy: 1)
        XCTAssertLessThanOrEqual(title.frame.width, min(184, app.frame.width / 2) + 1)
        let elements = app.descendants(matching: .any)
        XCTAssertFalse(elements["composer.previews"].exists)
        XCTAssertFalse(elements["bot-chats-drawer.grabber"].exists)
        XCTAssertFalse(app.navigationBars.buttons["chat.subscription"].exists)
        taskScreenshot(app, "space-chat")
        input.tap()
        input.typeText("Draft")
        let draft = try XCTUnwrap(input.value as? String)
        XCTAssertTrue(draft.contains("Draft"))
        title.tap()
        let close = app.buttons["inkbot.space.close"].firstMatch
        let photo = app.buttons["inkbot.space.photo"].firstMatch
        let name = app.buttons["inkbot.space.name"].firstMatch
        let tabs = elements["inkbot.space.tabs"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tables["inkbot.space.list"].firstMatch.exists)
        XCTAssertFalse(app.tables["info.list"].exists)
        XCTAssertFalse(elements["chat.title.info"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        XCTAssertFalse(tabs.buttons["动态"].exists)
        XCTAssertFalse(tabs.buttons["资料"].exists)
        XCTAssertTrue(photo.isHittable && name.isHittable)
        XCTAssertGreaterThanOrEqual(name.frame.height, 43)
        XCTAssertEqual(photo.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertEqual(name.frame.midX, photo.frame.midX, accuracy: 2)
        XCTAssertGreaterThan(name.frame.midY, photo.frame.midY)
        XCTAssertGreaterThan(tabs.frame.midY, name.frame.midY)
        for (label, key) in [("会话", "chats"), ("文件", "files"), ("能力", "capabilities")] {
            let choice = tabs.buttons[label].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 3), label)
            choice.tap()
            XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 3), label)
            if key == "chats" {
                XCTAssertTrue(elements["inkbot.space.find"].firstMatch.waitForExistence(timeout: 5))
            } else if key == "files" {
                XCTAssertTrue(elements["inkbot.space.search"].firstMatch.waitForExistence(timeout: 5))
                XCTAssertFalse(elements["inkbot.space.filters"].exists)
                XCTAssertTrue(elements["inkbot.space.file.0"].firstMatch.waitForExistence(timeout: 10))
            } else if key == "capabilities" {
                XCTAssertTrue(elements["inkbot.space.skills"].firstMatch.waitForExistence(timeout: 5))
            }
            taskScreenshot(app, "space-" + key)
            if key == "files" {
                let file = elements["inkbot.space.file.0"].firstMatch
                file.tap()
                let dismissFile = app.buttons["file.close"].firstMatch
                XCTAssertTrue(dismissFile.waitForExistence(timeout: 6))
                // A failed transfer still shows a close button. The actions
                // menu becomes available only once the file has loaded.
                XCTAssertTrue(app.buttons["file.more"].firstMatch.waitForExistence(timeout: 8))
                taskScreenshot(app, "space-file-viewer")
                dismissFile.tap()
                XCTAssertTrue(file.wait(for: \.isHittable, toEqual: true, timeout: 6))
                XCTAssertTrue(choice.isSelected)
            }
            if key == "capabilities" {
                XCTAssertFalse(elements["inkbot.space.controls"].exists)
                XCTAssertTrue(elements["inkbot.space.tools"].exists)
                app.buttons["inkbot.space.more"].firstMatch.tap()
                let current = elements["inkbot.space.current"].firstMatch
                XCTAssertTrue(current.waitForExistence(timeout: 3))
                current.tap()
                let editor = app.textViews["rename.field"].firstMatch
                XCTAssertTrue(editor.waitForExistence(timeout: 6))
                XCTAssertEqual(editor.value as? String, "Anything worth reading?")
                app.buttons["inkbot.title.close"].firstMatch.tap()
                XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 6))
                XCTAssertTrue(choice.isSelected)
                let model = elements["inkbot.space.model"].firstMatch
                XCTAssertTrue(model.waitForExistence(timeout: 5))
                if !model.isHittable { app.tables["inkbot.space.list"].firstMatch.swipeDown() }
                model.tap()
                let dismissModel = app.buttons["model.panel.close"].firstMatch
                XCTAssertTrue(dismissModel.waitForExistence(timeout: 6))
                dismissModel.tap()
                XCTAssertTrue(model.wait(for: \.isHittable, toEqual: true, timeout: 6))
                XCTAssertTrue(choice.isSelected)
                let avatar = photo
                XCTAssertTrue(avatar.waitForExistence(timeout: 5))
                if !avatar.isHittable { app.tables["inkbot.space.list"].firstMatch.swipeDown() }
                avatar.tap()
                XCTAssertTrue(app.buttons["edit-bot.save"].firstMatch.waitForExistence(timeout: 5))
                XCTAssertFalse(elements["edit-bot.title"].exists)
                XCTAssertFalse(elements["edit-bot.description"].exists)
                taskScreenshot(app, "space-avatar")
                app.buttons["inkbot.space.cancelAvatar"].firstMatch.tap()
                XCTAssertTrue(close.waitForExistence(timeout: 5))
            }
            if key == "chats" {
                let history = app.tables["inkbot.space.list"].firstMatch
                XCTAssertTrue(elements["inkbot.space.chat.0"].firstMatch.waitForExistence(timeout: 5))
                let before = tabs.frame.midY
                history.swipeUp(velocity: .slow)
                taskScreenshot(app, "space-collapsed")
                XCTAssertLessThan(tabs.frame.midY, before - 20)
                XCTAssertTrue(close.isHittable)
            }
        }
        // Changing sections must not clear a search in this agent's chat history.
        tabs.buttons["会话"].firstMatch.tap()
        let history = app.tables["inkbot.space.list"].firstMatch
        let search = elements["inkbot.space.search"].firstMatch
        let find = elements["inkbot.space.find"].firstMatch
        if !find.isHittable { history.swipeDown() }
        XCTAssertTrue(find.wait(for: \.isHittable, toEqual: true, timeout: 5))
        find.tap()
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        search.tap()
        search.typeText("123")
        tabs.buttons["能力"].firstMatch.tap()
        XCTAssertTrue(elements["inkbot.space.skills"].firstMatch.waitForExistence(timeout: 5))
        tabs.buttons["会话"].firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "123")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(title.label, "Anything worth reading?")
        XCTAssertEqual(input.value as? String, draft)
        XCTAssertFalse(elements["composer.previews"].exists)
        XCTAssertFalse(elements["bot-chats-drawer.grabber"].exists)
        input.tap()
        input.typeKey("a", modifierFlags: .command)
        input.typeText(XCUIKeyboardKey.delete.rawValue)

        // Switching between two ordinary sessions replaces the current chat.
        // A single Back must reach the session list rather than the previous chat.
        let original = title.label
        title.tap()
        let chats = tabs.buttons["会话"].firstMatch
        XCTAssertTrue(chats.wait(for: \.isHittable, toEqual: true, timeout: 6))
        chats.tap()
        let other = elements.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND NOT (label BEGINSWITH %@)", "inkbot.space.chat.", original)).firstMatch
        XCTAssertTrue(other.wait(for: \.isHittable, toEqual: true, timeout: 6))
        other.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertNotEqual(title.label, original)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(list.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(close.exists)
        XCTAssertFalse(title.exists)
    }

    @MainActor func testExpandedSessionChatHeader() throws {
        try checkChatHeader(fromBots: false, screenshot: "11-chat")
    }

    @MainActor func testCollapsedBotChatHeader() throws {
        try checkChatHeader(fromBots: true, screenshot: "12-botchat")
    }

    @MainActor func testAgentDoubleTapReturnsWithOneSwipe() throws {
        try checkChatHeader(fromBots: true, screenshot: "agent-double-tap", doubleTap: true)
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
                for id in ["inkbot.navigation", page + ".search", page + ".filter"] {
                    XCTAssertEqual(app.buttons.matching(identifier: id).count, 1)
                    XCTAssertTrue(app.buttons[id].firstMatch.isHittable)
                }
                XCTAssertFalse(app.navigationBars.firstMatch.exists)
                XCTAssertFalse(app.buttons["inkbot.identity"].exists)
                XCTAssertEqual(app.staticTexts.matching(identifier: page + ".pageTitle").count, 1)
                XCTAssertEqual(app.staticTexts[page + ".pageTitle"].firstMatch.label, label)
            }
        }
        #else
        throw XCTSkip("Demo simulator only")
        #endif
    }

    @MainActor private func checkChatHeader(fromBots: Bool, screenshot: String, doubleTap: Bool = false) throws {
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
        let page: HomePage = fromBots ? .bots : .sessions
        let heading = app.staticTexts[page.titleID].firstMatch
        let search = app.buttons[page.searchID].firstMatch
        let menu = app.buttons["inkbot.navigation"].firstMatch
        let more = app.buttons[page.rawValue + ".filter"].firstMatch
        func checkSingleHeader() {
            checkHomeHeader(page, in: app)
            XCTAssertEqual(app.staticTexts.matching(identifier: page.titleID).count, 1)
            XCTAssertEqual(app.buttons.matching(identifier: page.rawValue + ".filter").count, 1)
            for action in ["filter", "search", "compose"] {
                XCTAssertFalse(app.navigationBars.buttons[page.rawValue + "." + action].firstMatch.exists)
            }
            XCTAssertFalse(app.navigationBars.staticTexts[page.title].firstMatch.exists)
        }
        checkSingleHeader()
        let sourceFrame = heading.frame
        let sourceSearch = search.frame
        let axis = sourceFrame.midY
        let rowTop = row.frame.minY
        listShot(app, screenshot + "-source")
        XCTAssertGreaterThanOrEqual(rowTop, sourceSearch.maxY - 1)
        XCTAssertTrue(row.isHittable)
        if doubleTap { row.doubleTap() } else { row.tap() }
        XCTAssertTrue(app.tables["chat.table"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))

        let detail = app.buttons["inkbot.chat.title"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        listShot(app, screenshot)
        XCTAssertEqual(detail.frame.height, 44, accuracy: 1)
        let returnButton = app.navigationBars.buttons.element(boundBy: 0)
        let chatMore = app.buttons["chat.more"].firstMatch
        checkButtonRow(returnButton, chatMore, axis: axis)
        if !fromBots {
            // The second fixture session still has one unread reply.
            XCTAssertEqual(returnButton.label, "返回，未读 1")
        }
        XCTAssertLessThanOrEqual(detail.frame.width, min(184, app.frame.width / 2) + 1)
        XCTAssertFalse(app.buttons["bot-chats-drawer.grabber"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["composer.previews"].exists)
        XCTAssertGreaterThanOrEqual(detail.frame.minX, returnButton.frame.maxX)
        XCTAssertLessThanOrEqual(detail.frame.maxX, chatMore.frame.minX)
        XCTAssertEqual(detail.frame.midX, sourceFrame.midX, accuracy: 1)
        XCTAssertEqual(detail.frame.midY, axis, accuracy: 1)
        XCTAssertFalse(app.descendants(matching: .any)["chat.title"].firstMatch.exists)
        XCTAssertFalse(app.buttons["inkbot.identity"].exists)
        XCTAssertFalse(search.exists)
        checkChatName(detail, topic: fromBots ? nil : "产品周报", owner: "Hermes")

        // The transcript scrolls independently of the title, in both directions.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
        let end = top.withOffset(CGVector(dx: 0, dy: fromBots ? 100 : -72))
        top.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertEqual(detail.frame.height, 44, accuracy: 1)
        XCTAssertEqual(detail.frame.midY, axis, accuracy: 1)
        checkChatName(detail, topic: fromBots ? nil : "产品周报", owner: "Hermes")
        checkButtonRow(returnButton, chatMore, axis: axis)
        listShot(app, screenshot + "-scrolled")
        // Touch 21 pt above and below the centre, outside the 36 pt inner frame.
        let menuRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.more.'")).firstMatch
        for edge: CGFloat in [-21, 21] {
            chatMore.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: 0, dy: edge)).tap()
            XCTAssertTrue(menuRow.waitForExistence(timeout: 4))
            // A long localized menu can extend over the lower transcript. Use
            // the opposite edge of the navigation bar to dismiss it.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.11)).tap()
            XCTAssertTrue(menuRow.waitForNonExistence(timeout: 4))
        }
        let back = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        back.press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)))
        XCTAssertTrue(list.waitForExistence(timeout: 6))
        checkSingleHeader()
        XCTAssertEqual(heading.frame.midY, axis, accuracy: 1)
        XCTAssertEqual(search.frame.minY, sourceSearch.minY, accuracy: 1)
        checkButtonRow(menu, more, axis: axis)
        if !fromBots { XCTAssertEqual(row.frame.minY, rowTop, accuracy: 1) }
        #endif
    }
}
