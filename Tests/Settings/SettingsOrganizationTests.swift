// More and Settings organization invariants: section order, row homes, Mac Settings categories, and search routing.

import Testing
import UIKit
@testable import InkBot

@MainActor @Suite struct SettingsOrganizationTests {
    @Test func appLanguageOnlyOverridesTheAppAndCanBeCleared() throws {
        let domain = "InkBotLanguageTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        #expect(InkBotLanguage.stored(defaults, domain: domain) == .system)
        for choice in [InkBotLanguage.chinese, .english, .system] {
            choice.save(defaults)
            #expect(InkBotLanguage.stored(defaults, domain: domain) == choice)
        }
        #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] == nil)
        for index in [SettingsSearch.index(), SettingsSearch.openClawIndex(connected: false)] {
            for query in ["简体中文", "English", "语言"] {
                #expect(SettingsSearch.results(query, in: index).contains { $0.target == .root("row:language") })
            }
        }
    }

    @Test func moreSectionsFollowTaskOrder() {
        #expect(PagesTabs.sectionOrder == ["community", "account", "settings", "workspace", "files", "channels",
                                          "apps", "plugins", "insights", "personal", "system"])
        let pages = Dictionary(grouping: MorePages.pages, by: \.section)
        #expect(Set(MorePages.pages.map(\.id)).count == MorePages.pages.count)
        #expect(MorePages.openClawPageIDs.isSubset(of: MorePages.pages.map(\.id)))
        func ordered(_ group: String) -> [String] {
            (pages[group] ?? []).sorted { $0.order < $1.order }.map(\.id)
        }
        #expect(ordered("workspace") == ["tasks"])
        #expect(ordered("files") == ["files", "review", "terminal"])
        #expect(ordered("channels") == ["profiles", "messaging", "import-sessions"])
        #expect(ordered("apps") == ["webhooks"])
        #expect(!MorePages.openClawPageIDs.contains(PluginCatalogEntry.gbrainRowID))
        #if targetEnvironment(macCatalyst)
        #expect(!PagesTabs.toolPages.contains(PluginCatalogEntry.gbrainRowID))
        #endif
        #expect(ordered("insights") == ["command-center", "usage", "spawn-tree", "star-map"])
        for (id, group) in pages {
            #expect(PagesTabs.sectionOrder.contains(id))
            #expect(Set(group.map(\.header)).count == 1)
        }
    }

    @Test func settingsGroupsAreFlatAndEveryPageHasOneHome() {
        let directory = SettingsDirectory(openClaw: false, connected: true, hasConfig: true)
        #expect(directory.groups.map(\.items) == [
            [.appearance, .chat, .notifications],
            [.config("model"), .config("chat"), .config("voice")],
            [.capabilities, .config("workspace"), .services],
            DeviceWord.isMac ? [.config("safety"), .backup] : [.deviceLock, .config("safety"), .backup],
            [.help, .feedback, .about],
        ])
        let roots = directory.groups.flatMap(\.items)
        #expect(roots.count == (DeviceWord.isMac ? 14 : 15))
        #expect(directory.owner(of: .billing) == .gateway)
        #expect(directory.owner(of: .sounds) == .notifications)
        #expect(directory.owner(of: .passwords) == .config("safety"))
        #expect(directory.owner(of: .shopping) == .services)
        #expect(directory.owner(of: .config("memory")) == .config("chat"))
        #expect(directory.owner(of: .config("browser")) == .capabilities)
        let items = roots + directory.children.values.flatMap { $0 }
        #expect(Set(items).count == items.count)
        #expect(Set(items.map(\.rowIdentifier)).count == items.count)
        for section in ConfigCatalog.sections { #expect(directory.contains(.config(section.id))) }
        for item in items {
            #expect(SettingsDestination(storageKey: item.storageKey) == item)
            #expect(SettingsDestination.section(forRootID: item.storageKey) == item)
            #expect(UIImage(systemName: item.symbol()) != nil)
        }
        let offline = SettingsDirectory(openClaw: false, connected: false, hasConfig: false)
        #expect(offline.contains(.config("voice")))
        #expect(offline.contains(.deviceAccess))
        #expect(!offline.contains(.config("model")))
        #expect(!offline.contains(.shopping))
        #expect(!offline.contains(.backup))
    }

    @Test func everyNativeOpenClawPageHasAnExplicitHome() {
        // The work pages registered in M2Wiring are also eligible for tabs. The shared
        // Files, Channels and Status routes use their existing More IDs.
        let work: Set<String> = [
            "openclaw-workboard", "openclaw-dashboards", "openclaw-questions", "openclaw-custodian",
            "openclaw-live", "openclaw-systems",
            "openclaw-skills", "openclaw-skill-workshop", "openclaw-plugins", "openclaw-mcp",
            "openclaw-dreaming", "openclaw-activity", "openclaw-memory", "openclaw-meetings",
        ]
        let native = Set(SettingsSearch.openClawMoreKeywords.keys)
        let outsideSettings = native.filter { !SettingsDirectory.isSetupPage($0) }
        #expect(outsideSettings == work.union(native.intersection(MorePages.openClawPageIDs)))
        #expect(work.isSubset(of: TabChoice.pageIDs))
    }

    @Test func openClawSeparatesSetupFromWorkAndRestoresOnlyAvailablePages() {
        let directory = SettingsDirectory(openClaw: true, connected: true, hasConfig: false)
        let disconnected = SettingsDirectory(openClaw: true, connected: false, hasConfig: false)
        let entries = Set(SettingsSearch.openClawPages.map(\.id))
        let items = directory.groups.flatMap(\.items)
        #expect(Set(items).count == items.count)
        #expect(items.count == (DeviceWord.isMac ? 14 : 15))
        #expect(directory.owner(of: .openClaw("status")) == .gateway)
        let setup = items + (directory.children[.gateway] ?? [])
        #expect(Set(setup.compactMap { item -> String? in
            guard case .openClaw(let id) = item else { return nil }
            return id
        }) == Set(SettingsDirectory.openClawSetup))
        for item in setup {
            guard case .openClaw(let id) = item else { continue }
            #expect(entries.contains(item.storageKey))
            #expect(!disconnected.contains(item))
            #expect(SettingsDirectory.isSetupPage("openclaw-" + id))
            #expect(SettingsDestination(storageKey: "more:openclaw-" + id) == item)
            #expect(UIImage(systemName: item.symbol()) != nil)
        }
        for id in ["workboard", "skills", "questions", "live", "memory", "meetings", "activity", "dashboards"] {
            #expect(!SettingsDirectory.isSetupPage("openclaw-" + id))
        }
        for item: SettingsDestination in [.capabilities, .shopping, .providers, .deviceAccess, .config("voice"), .notifications] {
            #expect(!directory.contains(item))
            #expect(!disconnected.contains(item))
        }
        #expect(disconnected.groups.flatMap(\.items) == [.appearance, .chat, .sounds] + (DeviceWord.isMac ? [] : [.deviceLock]) + [.help, .feedback, .about])
    }

    @Test func supportRemainsAvailableWithoutAGateway() {
        for openClaw in [false, true] {
            let directory = SettingsDirectory(openClaw: openClaw, connected: false, hasConfig: false)
            #expect(directory.groups.last?.items == [.help, .feedback, .about])
            let index = openClaw ? SettingsSearch.openClawIndex(connected: false) : SettingsSearch.index()
            for (term, route) in [("故障", "help"), ("客服", "feedback"), ("反馈", "feedback"),
                                  ("隐私", "about:privacy"), ("协议", "about:terms")] {
                #expect(SettingsSearch.results(term, in: index).first?.target == .root(route))
            }
        }
    }

    @Test func modelSettingsSearchUsesTheGatewaySpecificRoute() {
        let title = DeviceWord.isMac ? String(localized: "Models") : String(localized: "Models & Providers")
        let hermes = SettingsSearch.index()
        let openClaw = SettingsSearch.openClawIndex(connected: true)
        #expect(SettingsSearch.results(title, in: hermes).first?.target == .root("config:model"))
        #expect(SettingsSearch.results(title, in: openClaw).first?.target == .root("openclaw:models"))
        for key in ["model.main", "model.context", "advanced.runtime", "advanced.delegation"] {
            #expect(hermes.first { $0.target == .page(key) }?.context == title)
        }
        for term in ["提供商", "服务商"] {
            #expect(SettingsSearch.results(term, in: hermes).contains { $0.target == .root("config:model") })
        }
    }

    @Test func recentDestinationsAreAvailableDistinctAndNeverReplayFileActions() {
        let ids = ["missing", "action:reset", "app:theme", "page:appearance", "section:model"]
        let hermes = SettingsRootModel.recentDestinations(in: SettingsSearch.index(), ids: ids)
        #expect(hermes.map(\.target) == [.root("appearance"), .root("config:model")])
        let clawIndex = SettingsSearch.openClawIndex(connected: true)
        let claw = SettingsRootModel.recentDestinations(in: clawIndex, ids: ids)
        #expect(!claw.contains { $0.target == .root("config:model") })
        #expect(SettingsRootModel.recentDestinations(in: clawIndex, ids: []).isEmpty)
    }

    @Test func settingsSearchUsesTheSameSymbolsAsTheDestination() {
        for openClaw in [false, true] {
            let directory = SettingsDirectory(openClaw: openClaw, connected: true, hasConfig: true)
            for destination in directory.groups.flatMap(\.items) {
                let symbol = SettingsDestination.searchSymbol(for: .root(destination.storageKey))
                #expect(symbol == destination.symbol())
                #expect(UIImage(systemName: symbol) != nil)
            }
        }
        for tab in CapabilitiesTab.allCases {
            #expect(SettingsDestination.searchSymbol(for: .root(tab.rawValue)) == tab.symbol)
        }
        #expect(SettingsDestination.searchSymbol(for: .field(page: "safety.approvals", key: "approvals.mode")) == "checkmark.shield")
        #expect(SettingsDestination.searchSymbol(for: .root("more:messaging")) == "message")
    }

    @Test func searchingDisplayedPageNamesTakesYouThereFirst() {
        let index = SettingsSearch.index(tasks: true, calls: true)
        for (label, route) in [("Appearance", "appearance"), ("Chat", "chat"), (SettingsSearch.soundsSection, "sounds"),
                               ("Models", "config:model"), ("Services & Keys", "services"),
                               ("Workspace", "config:workspace"), ("Voice & Calls", "config:voice"),
                               ("Personalization & Memory", "config:chat"), ("Chat Behavior", "config:chat"),
                               ("Data Management", "backup-reset")] {
            #expect(SettingsSearch.results(label, in: index).first?.target == .root(route), "\(label)")
        }
        #expect(SettingsSearch.results("UI Scale", in: index).first?.context == "Appearance")
        #expect(SettingsSearch.results("check for plugin updates", in: index).first?.context == "Tools & Extensions")
    }

    #if DEBUG
    @Test func chatBackgroundSearchOpensAppearance() throws {
        let services = FakeAppServices()
        services.account = FakeOpenClawNativeClient().account
        let root = SettingsRootController(services: services)
        let navigation = UINavigationController(rootViewController: root)
        root.router.navigation = navigation
        let look = SettingsSearch.openClawIndex(connected: false, openClawLook: true)
        let target = try #require(SettingsSearch.results("Contour Lines", in: look).first?.target)
        #expect(target == .root(AppearanceRows.chatBackground))
        root.open(target: target)
        #expect(navigation.viewControllers.count == 2)
        #expect(navigation.topViewController?.title == AppearancePage.title)
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController === root)
    }

    @Test func nativeChatBackgroundSearchReturnsDirectlyToSettings() throws {
        let services = FakeAppServices()
        services.account = FakeOpenClawNativeClient().account
        let root = SettingsRootController(services: services)
        let navigation = UINavigationController(rootViewController: root)
        root.router.navigation = navigation
        navigation.loadViewIfNeeded()
        let native = SettingsSearch.openClawIndex(connected: false, openClawLook: false)
        let target = try #require(SettingsSearch.results("Chat Background", in: native).first?.target)
        #expect(target == .root("background:app"))
        root.open(target: target)
        #expect(navigation.viewControllers.count == 2)
        #expect(navigation.topViewController?.title == "App Background")
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController === root)
    }

    @Test func workSummaryIsOneChatPreferenceForBothGateways() {
        let target = SettingsSearchEntry.Target.root(ChatSettingsRows.workSummary)
        for entries in [SettingsSearch.index(side: .hermes), SettingsSearch.openClawIndex(connected: false),
                        SettingsSearch.openClawIndex(connected: true)] {
            #expect(entries.filter { $0.target == target }.map(\.label) == [SettingsSearch.workSummaryLabel])
            #expect(!entries.contains { $0.target == .root("tool-calls") })
            let recent = SettingsRootModel.recentDestinations(in: entries, ids: ["app:tool-calls", "app:tool-call-style", "app:work-summary"])
            #expect(recent.map(\.target) == [target])
            for query in ["Tool Call Style", "Tool Calls After Reply", "hide steps", "工作过程", "工具调用", "过程摘要"] {
                #expect(SettingsSearch.results(query, in: entries).contains { $0.target == target })
            }
        }
        #expect(SettingsRootModel.category(ofRow: ChatSettingsRows.workSummary) == .chat)
        #expect(!ChatSettingsRows.isDisplayOption(ChatSettingsRows.workSummary))
        #expect(ChatSettingsRows.isDisplayOption(ChatSettingsRows.showTaskProgress))
        #expect(ChatSettingsRows.isDisplayOption(ChatSettingsRows.showFileChanges))
    }

    @Test func workSummaryHonorsLegacyVisibilityAndUsesDefaultWithoutPersistingAnOverride() {
        let d = UserDefaults.standard
        let key = ToolCallSettings.afterReplyKey
        let previous = d.object(forKey: key)
        defer {
            if let previous { d.set(previous, forKey: key) } else { d.removeObject(forKey: key) }
        }
        d.removeObject(forKey: key)
        #expect(ToolCallSettings.presentationStyle == .line)
        #expect(ToolCallSettings.showsSummary)
        d.set("hide", forKey: key)
        #expect(!ToolCallSettings.showsSummary)
        #expect(ToolCallSettings.hidesSteps)
        ToolCallSettings.showsSummary = true
        #expect(!ToolCallSettings.hidesSteps)
        #expect(d.object(forKey: key) == nil)
        ToolCallSettings.showsSummary = false
        #expect(d.string(forKey: key) == "hide")
    }

    @Test func taskProgressSearchOpensChatAndBackReturnsToSettings() throws {
        let services = FakeAppServices()
        services.account = FakeOpenClawNativeClient().account
        let root = SettingsRootController(services: services)
        let navigation = UINavigationController(rootViewController: root)
        root.router.navigation = navigation
        let entries = SettingsRootModel.searchEntries(services: services)
        let target = try #require(SettingsSearch.results("Show Task Progress", in: entries).first?.target)
        #expect(target == .root(ChatSettingsRows.showTaskProgress))
        root.open(target: target)
        #expect(navigation.viewControllers.count == 2)
        #expect(navigation.topViewController?.title == ChatSettingsPage.title)
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController === root)
    }

    @Test func mobileChatSearchOmitsRetiredPreferences() {
        guard !DeviceWord.isMac else { return }
        let entries = SettingsRootModel.searchEntries(services: FakeAppServices())
        for id in ["row:tips", "row:swipe-left", "row:message-reactions", "row:session-strip"] {
            #expect(!entries.contains { $0.target == .root(id) })
        }
        #expect(entries.contains { $0.target == .root(ChatSettingsRows.sendWhileBusy) })
    }

    @Test func mobileSearchFindsTasksOnlyWhenTheirControlsAreAvailable() {
        guard !DeviceWord.isMac else { return }
        let entries = SettingsRootModel.searchEntries(services: FakeAppServices())
        #expect(SettingsSearch.results("字体大小", in: entries).first?.target == .root(AppearanceRows.uiScale))
        #expect(SettingsSearch.results("排队发送", in: entries).first?.target == .root(ChatSettingsRows.sendWhileBusy))
        #expect(!SettingsSearch.results("换模型", in: entries).contains { $0.target == .root("config:model") })
        #expect(!SettingsSearch.results("安装插件", in: entries).contains { $0.target == .root("plugins") })
    }

    @Test func searchUsesTheSameHeadingsAndAvailabilityAsTheList() {
        let services = FakeAppServices()
        let entries = SettingsRootModel.searchEntries(services: services)
        let directory = SettingsDirectory(services: services)
        for item: SettingsDestination in [.appearance, .chat, .notifications, .help, .feedback, .about, .config("voice")] {
            let group = directory.groups.first { $0.items.contains(item) }
            let entry = entries.first { $0.target == .root(item.storageKey) }
            #expect(entry != nil)
            #expect(entry?.context == group?.title)
        }
        for id in ["backup-reset", "billing", "row:check-plugin-updates", "tab-order:kanban"] {
            #expect(!entries.contains { $0.target == .root(id) })
        }
    }

    @Test func phoneGlobalResultReturnsDirectlyToTheSearchPage() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let results = UIViewController()
        let navigation = UINavigationController(rootViewController: results)
        let services = FakeAppServices()
        SettingsScreens.pushTarget(.root("appearance"), on: navigation, services: services, returnToResults: true)
        #expect(navigation.viewControllers.count == 2)
        let page = try #require(navigation.topViewController)
        #expect(page.title == AppearancePage.title)
        #expect(page.hidesBottomBarWhenPushed)
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController === results)
        SettingsScreens.pushTarget(.root("appearance"), on: navigation, services: services)
        #expect(navigation.viewControllers.count == 3)
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController is SettingsRootController)
    }

    @Test func phoneShortcutSheetOwnsItsDestinationBeforePresentation() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let navigation = SettingsScreens.makeSheet(from: UIViewController(), services: FakeAppServices()) { nav in
            (nav.viewControllers.first as? SettingsRootController)?.open(target: .root("licenses"))
        }
        let root = try #require(navigation.viewControllers.first as? SettingsRootController)
        #expect(root.router.navigation === navigation)
        #expect(root.isSheetRoot)
        #expect(navigation.viewControllers.count == 3)
        for page in navigation.viewControllers.dropFirst() {
            let closes = page.navigationItem.rightBarButtonItems?.filter { $0.accessibilityIdentifier == "settings.close" }
            #expect(closes?.count == 1)
        }
        navigation.popToRootViewController(animated: false)
        root.open(target: .root("appearance"))
        #expect(navigation.topViewController?.title == AppearancePage.title)
    }

    @Test func directResultsPushExactlyOnePageAboveSettings() {
        let root = SettingsRootController(services: FakeAppServices())
        let navigation = UINavigationController(rootViewController: root)
        root.router.navigation = navigation
        for (target, title) in [("appearance", "Appearance"), ("chat", "Chat"), ("sounds", "Notifications & Sounds"),
                                ("backup-reset", "Data Management"), ("row:plugin-update-checks", "Tools & Extensions")] {
            root.open(target: .root(target))
            #expect(navigation.viewControllers.count == 2)
            #expect(navigation.topViewController?.title == title)
            navigation.popToRootViewController(animated: false)
        }
    }
    #endif

    @Test func taskProgressDefaultsOnAndNotifiesOpenChatsOncePerChange() {
        let key = ChatProgressPreference.key
        let defaults = UserDefaults.standard
        let before = defaults.object(forKey: key)
        defer { defaults.set(before, forKey: key) }
        defaults.removeObject(forKey: key)
        #expect(ChatProgressPreference.isEnabled)
        var changes: [Bool] = []
        let observer = NotificationCenter.default.addObserver(forName: ChatProgressPreference.didChange,
                                                               object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { changes.append(ChatProgressPreference.isEnabled) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        ChatProgressPreference.isEnabled = false
        ChatProgressPreference.isEnabled = false
        #expect(defaults.object(forKey: key) as? Bool == false)
        ChatProgressPreference.isEnabled = true
        #expect(changes == [false, true])
    }

    @Test func macSettingsCategoriesAreBalanced() {
        #expect(SettingsCategory.allCases == [.general, .appearance, .chat, .gateway, .accounts, .tools, .about])
        #expect(SettingsCategory.accounts.title == "Accounts & Keys")
    }

    #if targetEnvironment(macCatalyst)
    @Test func sidebarMenusLinkToSettingsWithoutSwitchingBotLayouts() {
        func titles(in menu: UIMenu) -> [String] {
            menu.children.flatMap { element -> [String] in
                if let submenu = element as? UIMenu { return titles(in: submenu) }
                return [element.title]
            }
        }
        for menu in [SidebarEditing.spaceMenu(), SidebarEditing.rowMenu(for: .main(.sessions))] {
            let actions = titles(in: menu)
            #expect(!actions.contains("Bots in Sidebar"))
            #expect(actions.contains("Sidebar Settings…"))
            #expect(actions.contains("Plan Usage"))
        }
        let sidebar = SettingsSearch.results("Sidebar", in: SettingsSearch.index())
        #expect(!sidebar.contains { $0.target == .root("tab-order") })
        #expect(SettingsDestination.section(forRootID: "tab-order") == .appearance)
    }
    #endif

    @Test func retiredDashboardDoesNotReappearInTabsOrSettings() {
        #expect(TabChoice(key: "page.pinned") == nil)
        #expect(TabChoice(tag: TabChoice.firstPageTag + 14) == nil)
        #expect(TabChoice.page("terminal").tag == TabChoice.firstPageTag + 15)
        #expect(!SettingsSearch.rootPages.contains { $0.target == .root("tile-model") })
    }

    @Test func retiredDashboardStampsDoNotSendDeletions() throws {
        let domain = "InkBotRetiredSettingsTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let retired = ["hq.artifactPins.view", "hq.artifactPins.gridNames", "hq.tileModels.default|{account}"]
        let active = "hqn.appearance"
        let stamps = Dictionary(uniqueKeysWithValues: (retired + [active]).map { ($0, 42.0) })
        defaults.set(stamps, forKey: "hq.gatewaySync.stamps.settings|example")
        defaults.set("grid", forKey: retired[0])
        defaults.set(["model": "old"], forKey: "hq.tileModels.default|example")
        let sync = SettingsSync(library: false, accountId: "example", defaults: defaults)
        defer { sync.close() }
        let snapshot = sync.syncValue()
        for key in retired { #expect(snapshot[key] == nil) }
        #expect(snapshot[active]?["at"]?.double == 42)
        #expect(snapshot[active]?["v"] == JSONValue.null)
    }

    @Test func navigatorCategoriesMatchNewHomes() {
        for id in ["vault", "providers", "keys", "billing"] {
            #expect(SettingsNavigator.category(of: id) == .accounts, "\(id)")
        }
        for id in ["phone-calls", "browser-use-cloud", "sessions", "backup-reset", "attachment-limit"] {
            #expect(SettingsNavigator.category(of: id) == .gateway, "\(id)")
        }
        for id in ["notifications", "device-access", "sound-picker"] {
            #expect(SettingsNavigator.category(of: id) == .general, "\(id)")
        }
        #expect(SettingsNavigator.category(of: "tool-calls") == .chat)
        #expect(SettingsNavigator.category(of: "capabilities") == .tools)
        #expect(SettingsNavigator.category(of: "about") == .about)
    }

    @Test func rootRowRoutingCoversAppearanceChatSoundsAndTasks() {
        #expect(AppearanceRows.contains(AppearanceRows.uiScale))
        #expect(SettingsRootModel.category(ofRow: AppearanceRows.uiScale) == .appearance)
        #expect(AppearanceRows.contains(AppearanceRows.windowTransparency) == DeviceWord.isMac)
        #expect(SettingsRootModel.category(ofRow: AppearanceRows.windowTransparency) == (DeviceWord.isMac ? .appearance : nil))
        #expect(SettingsRootModel.category(ofRow: SoundsHapticsRows.completionSound) == .general)
        #expect(SettingsRootModel.category(ofRow: SoundsHapticsRows.sound) == .general)
        #expect(SettingsRootModel.category(ofRow: ChatSettingsRows.resumeLastChat) == .general)
        #expect(SettingsRootModel.category(ofRow: ChatSettingsRows.tips) == .general)
        #expect(SettingsRootModel.category(ofRow: ChatSettingsRows.showFileChanges) == .chat)
        #expect(SettingsRootModel.category(ofRow: ChatSettingsRows.showTaskProgress) == .chat)
        #expect(SettingsRootModel.category(ofRow: ChatSettingsRows.sendWhileBusy) == .chat)
        #expect(SettingsRootModel.category(ofRow: "row:tasks") == .gateway)
        #expect(SettingsRootModel.category(ofRow: "row:plugin-update-checks") == .tools)
        #expect(SettingsRootModel.category(ofRow: "row:check-plugin-updates") == .tools)
    }

    @Test func searchIndexReflectsReorganizedHomes() {
        let index = SettingsSearch.index()
        for (query, id) in [("切换语言", "app:language"), ("配色", "app:appearance"), ("暗黑", "app:appearance")] {
            #expect(SettingsSearch.results(query, in: index).first?.id == id)
        }
        let words = index.first { $0.id == "app:appearance" }?.keywords ?? []
        #expect(!words.contains("reply bubbles") && !words.contains("回复气泡"))
        #expect(!index.contains { $0.id == "app:theme" })
        #if targetEnvironment(macCatalyst)
        #expect(SettingsSearch.results("window transparency", in: index).first?.target == .root(AppearanceRows.windowTransparency))
        #expect(SettingsSearch.results("frosted", in: index).contains { $0.target == .root(AppearanceRows.windowTransparency) })
        #endif
        #expect(SettingsSearch.results("tasks", in: index).first?.context == "Workspace")
        for query in ["phone calls", "samplehost API key", "samplehst", "voice connection"] {
            #expect(SettingsSearch.results(query, in: index).first?.target == .root("phone-calls"))
        }
        #expect(!TabChoice.pageIDs.contains("phone-calls"))
        #expect(SettingsSearch.results("backup", in: index).contains { $0.target == .root("backup-reset") })
        #expect(SettingsSearch.results("export", in: index).first?.target == .action("export"))
    }

    @Test func macInWindowSettingsSectionsMatchIOSParity() {
        // Round-trip every section kind through its persisted storageKey
        let samples: [MacSettingsSection] = [
            .gateway, .appearance, .chat, .notifications, .sounds, .deviceAccess,
            .config("model"), .config("voice"), .config("advanced"), .capabilities,
            .services, .passwords, .providers, .keys, .billing, .more("profiles"), .backup, .help, .feedback, .about
        ]
        for section in samples {
            #expect(MacSettingsSection(storageKey: section.storageKey) == section, "\(section.storageKey)")
        }
        // Legacy category mapping ensures router.jump(.gateway) never throws Advanced/Voice back to Models
        #expect(MacSettingsSection.config("model").legacyCategory == .gateway)
        #expect(MacSettingsSection.config("advanced").legacyCategory == .gateway)
        #expect(MacSettingsSection.config("voice").legacyCategory == .gateway)
        #expect(MacSettingsSection.gateway.legacyCategory == .gateway)
        #expect(MacSettingsSection.providers.legacyCategory == .accounts)
        #expect(MacSettingsSection.passwords.legacyCategory == .accounts)
        #expect(MacSettingsSection.capabilities.legacyCategory == .tools)
        #expect(MacSettingsSection.more("profiles").legacyCategory == .tools)
        // Root IDs map directly to the exact iOS-matched sidebar section
        #expect(MacSettingsSection.section(forRootID: "gateway") == .gateway)
        #expect(MacSettingsSection.section(forRootID: "theme") == .appearance)
        #expect(MacSettingsSection.section(forRootID: "tab-order") == .appearance)
        #expect(MacSettingsSection.section(forRootID: "tool-calls") == .chat)
        #expect(MacSettingsSection.section(forRootID: "sound-picker") == .sounds)
        #expect(MacSettingsSection.section(forRootID: "phone-calls") == .config("voice"))
        #expect(MacSettingsSection.section(forRootID: "browser-use-cloud") == .config("browser"))
        #expect(MacSettingsSection.section(forRootID: "sessions") == .config("workspace"))
        #expect(MacSettingsSection.section(forRootID: "tile-model") == nil)
        #expect(MacSettingsSection.section(forRootID: "auxiliary-models") == .config("model"))
        #expect(MacSettingsSection.section(forRootID: "capabilities") == .capabilities)
        #expect(MacSettingsSection.section(forRootID: "connectors") == .capabilities)
        #expect(MacSettingsSection.section(forRootID: ComposioRow.id) == .capabilities)
        #expect(MacSettingsSection.section(forRootID: "vault") == .passwords)
        #expect(MacSettingsSection.section(forRootID: "providers") == .providers)
        #expect(MacSettingsSection.section(forRootID: "keys") == .keys)
        #expect(MacSettingsSection.section(forRootID: "billing") == .billing)
        #expect(MacSettingsSection.section(forRootID: "backup-reset") == .backup)
        #expect(MacSettingsSection.section(forRootID: "about") == .about)
        #expect(MacSettingsSection.section(forRootID: "licenses") == .about)
        #expect(MacSettingsSection.section(forRootID: "diagnostics") == .help)
        // Row IDs land on their owning section
        #expect(MacSettingsSection.section(forRowID: AppearanceRows.uiScale) == .appearance)
        #expect(MacSettingsSection.section(forRowID: AppearanceRows.chatBackground) == .appearance)
        #expect(MacSettingsSection.section(forRowID: ChatSettingsRows.showFileChanges) == .chat)
        #expect(MacSettingsSection.section(forRowID: ChatSettingsRows.showTaskProgress) == .chat)
        #expect(MacSettingsSection.section(forRowID: "row:share-menu") == .chat)
        #expect(MacSettingsSection.section(forRowID: SoundsHapticsRows.completionSound) == .sounds)
        #expect(MacSettingsSection.section(forRowID: "row:plugin-update-checks") == .capabilities)
        #expect(MacSettingsSection.section(forRowID: "row:check-plugin-updates") == .capabilities)
        #expect(MacSettingsSection.section(forRowID: "row:tasks") == .config("workspace"))
    }
}