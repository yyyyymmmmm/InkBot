import Testing
import UIKit
@testable import InkBot

@MainActor private final class DrawerInboxFixture: PagesServices {
    var client = FakeGatewayClient(account: GatewayAccount(id: UUID().uuidString,
        baseURL: URL(string: "https://example.invalid")!, kind: .password, username: "tester", label: "fixture"))
    var account: GatewayAccount? { client.account }
    var gateway: (any GatewayClient)? { client }
    var bots: [Bot] { [] }
    var readOnlyGateway = true
    var onSignOutPages: (() -> Void)?
    func chat(for session: SessionSummary) -> ChatSessionModel { fatalError("Unexpected chat") }
}

@MainActor struct DrawerInboxTests {
    @Test func phoneWidthLeavesTheChatEdgeReachable() {
        for (container, expected) in [(320, 256), (375, 300), (390, 312), (393, 314), (402, 320), (430, 320), (844, 320)] {
            #expect(InkBotDrawerController.phoneWidth(CGFloat(container)) == CGFloat(expected))
        }
    }

    @Test func drawerAndSchedulesShareUnreadUntilGatewayChanges() async throws {
        let pages = DrawerInboxFixture()
        let client = pages.client
        client.onCall { _, _ in ["items": [["session_id": "run", "preview": "Report", "unread": true]]] }
        let store = JobsStore(client: client, account: client.account, directory: nil)
        let key = "tests.inbox.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let scope = PagesScope(account: client.account, key: key)
        let jobs = JobsViewController(store: store, scope: scope,
                                      services: pages) { _ in UIViewController() }
        let host = UIViewController()
        let nav = UINavigationController(rootViewController: host)
        let button = DrawerInboxRow {
            AIInbox.shared(for: pages)?.open(from: host) { _ in UIViewController() }
        }
        button.bind(AIInbox.shared(for: pages))
        let services = FakeAppServices()
        let header = InkBotHeader(host: host, services: services, scrollView: nil, title: "Sessions",
                                   search: {}, add: nil, secondary: nil)
        header.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
        header.layoutIfNeeded()
        let menuView = header.subviews.first { $0.accessibilityIdentifier == "inkbot.navigation" }
        let menu = try #require(menuView)
        #expect(menu.bounds.width == 44)
        #expect(!header.subviews.contains { $0 is DrawerInboxRow })
        #expect(button.accessibilityIdentifier == "inkbot.drawer.inbox")
        let monitor = DrawerInboxMonitor()
        monitor.attach(header.inboxDot)
        monitor.start(pages)
        defer { monitor.stop() }
        let inbox = try #require(jobs.notificationInbox)
        #expect(button.inbox === inbox)
        #expect(monitor.inbox === inbox)
        await inbox.refresh()
        for _ in 0..<20 where button.badge.isHidden { await Task.yield() }
        #expect(jobs.inboxUnreadCount == 1)
        scope.set("other")
        #expect(jobs.inboxUnreadCount == 0)
        scope.set("default")
        #expect(jobs.inboxUnreadCount == 1)
        #expect(button.badge.text == "1")
        #expect(button.badge.backgroundColor == InkBotPalette.actionRed)
        for _ in 0..<50 where header.inboxDot.isHidden { await Task.yield() }
        #expect(!header.inboxDot.isHidden)
        #expect(header.inboxDot.backgroundColor == InkBotPalette.red)
        #expect(menu.accessibilityValue == String(localized: "\(1) unread"))
        let item = try #require(inbox.items.first)
        await inbox.setRead(item, read: true)
        for _ in 0..<50 where !header.inboxDot.isHidden || !button.badge.isHidden { await Task.yield() }
        #expect(header.inboxDot.isHidden)
        #expect(button.badge.isHidden)
        #expect(menu.accessibilityValue == nil)
        inbox.toggleAction(item)
        for _ in 0..<50 where header.inboxDot.isHidden { await Task.yield() }
        #expect(!header.inboxDot.isHidden)
        #expect(!header.inboxDot.isUserInteractionEnabled)
        #expect(!header.inboxDot.isAccessibilityElement)
        #expect(menu.accessibilityValue == String(localized: "Needs Action"))
        inbox.toggleAction(item)
        for _ in 0..<50 where !header.inboxDot.isHidden { await Task.yield() }
        #expect(header.inboxDot.isHidden)
        #expect(menu.accessibilityValue == nil)
        button.sendActions(for: .primaryActionTriggered)
        #expect(nav.topViewController is CronInboxViewController)
        pages.client = FakeGatewayClient()
        button.bind(AIInbox.shared(for: pages))
        monitor.update()
        #expect(monitor.inbox === button.inbox)
        #expect(!inbox.isCurrent)
        #expect(jobs.notificationInbox == nil)
        #expect(button.badge.isHidden)
        button.bind(nil)
        #expect(button.isHidden)
    }

    @Test func pinnedDrawerFiltersAndReturnsToOriginalStack() throws {
        let pages = DrawerInboxFixture()
        let tabs = MainTabController(services: TabRecordingServices()) { _ in UIViewController() }
        tabs.loadViewIfNeeded()
        tabs.drawerInbox.start(pages)
        defer { tabs.drawerInbox.stop() }
        let navigation = try #require(tabs.selectedViewController as? UINavigationController)
        let original = try #require(navigation.topViewController)
        let drawer = InkBotDrawerController(tabs: tabs, pinned: true) {}
        drawer.loadViewIfNeeded()
        let table = try #require(drawer.view.subviews.compactMap { view in
            view.subviews.compactMap { $0 as? UITableView }.first
        }.first)
        let row = try #require(table.tableHeaderView as? DrawerInboxRow)
        #expect(row.bounds.height >= 44)
        #expect(row.inbox === tabs.drawerInbox.inbox)
        drawer.search.text = "no-such-drawer-item"
        drawer.refresh()
        #expect(table.tableHeaderView == nil)
        drawer.search.text = String(localized: "Inbox")
        drawer.refresh()
        #expect(table.tableHeaderView === row)
        row.sendActions(for: .primaryActionTriggered)
        let center = try #require(navigation.topViewController as? CronInboxViewController)
        #expect(center.rootView.inbox === row.inbox)
        #expect(center.rootView.profile == nil)
        row.sendActions(for: .primaryActionTriggered)
        #expect(navigation.topViewController === center)
        navigation.popViewController(animated: false)
        #expect(tabs.selectedViewController === navigation)
        #expect(navigation.topViewController === original)
        pages.client = FakeGatewayClient()
        row.sendActions(for: .primaryActionTriggered)
        #expect(navigation.topViewController === original)
        tabs.drawerInbox.stop()
        drawer.refresh()
        #expect(table.tableHeaderView == nil)
    }

    @Test func phoneStagesToolBeforeRevealingTheNavigationStack() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let tabs = MainTabController(services: TabRecordingServices()) { _ in UIViewController() }
        window.rootViewController = tabs
        window.isHidden = false
        defer {
            tabs.inkBotDrawer.close(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        let navigation = try #require(tabs.selectedViewController as? UINavigationController)
        let original = try #require(navigation.topViewController)
        let count = navigation.viewControllers.count
        let drawer = tabs.inkBotDrawer
        drawer.toggle()
        for _ in 0..<200 where !drawer.isOpen { try await Task.sleep(for: .milliseconds(20)) }
        try #require(drawer.isOpen)
        let panel = try #require(tabs.children.first { $0 is InkBotDrawerController })

        // Check in the selection's main-actor turn. A second push scheduled
        // from a close completion would still have the original page on top.
        drawer.perform(returnToTools: true) {
            #expect(panel.viewIfLoaded?.window === window)
            InkBotDrawerTools.showAll(in: tabs)
            // Reasserting the destination tab must not be read as a tab retap
            // and pop the route we just staged under the drawer.
            let destination = navigation.topViewController
            tabs.pick(navigation, animated: false)
            InkBotDrawerTools.showAll(in: tabs)
            #expect(navigation.topViewController === destination)
        }
        let tool = try #require(navigation.topViewController as? UITableViewController)
        #expect(tool.tableView.accessibilityIdentifier == "inkbot.tools.list")
        #expect(navigation.viewControllers.count == count + 1)
        #expect(navigation.transitionCoordinator?.isAnimated != true)
        #expect(!drawer.isOpen)
        drawer.perform(returnToTools: false) {
            Issue.record("A second selection fired while the tool was being revealed")
        }

        for _ in 0..<200 where panel.parent != nil { try await Task.sleep(for: .milliseconds(20)) }
        try #require(panel.parent == nil)
        #expect(navigation.topViewController === tool)
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController === original)
        #expect(!tabs.children.contains { $0 is InkBotDrawerController })
    }

    @Test func phoneWorkspaceKeepsSearchAndCountSeparateAtLargeSizes() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let pages = DrawerInboxFixture()
        let tabs = MainTabController(services: TabRecordingServices()) { _ in UIViewController() }
        tabs.loadViewIfNeeded()
        tabs.drawerInbox.start(pages)
        defer { tabs.drawerInbox.stop() }
        let drawer = InkBotDrawerController(tabs: tabs, pinned: false) {}
        drawer.loadViewIfNeeded()
        let panel = try #require(drawer.view.subviews.first { $0.subviews.contains { $0 is UITableView } })
        let list = try #require(panel.subviews.compactMap { $0 as? UITableView }.first)
        let footer = try #require(panel.subviews.compactMap { $0 as? UIStackView }.first)
        let header = try #require(list.tableHeaderView)
        let inbox = try #require(header.subviews.compactMap { $0 as? DrawerInboxRow }.first)
        let search = try #require(header.subviews.first { $0.accessibilityIdentifier == "inkbot.drawer.search" })
        #expect(drawer.search.superview == nil)
        #expect(footer.arrangedSubviews.contains { $0.accessibilityIdentifier == "inkbot.drawer.settings" })
        #expect(!footer.arrangedSubviews.contains { $0.accessibilityIdentifier == "inkbot.drawer.compose" })
        inbox.display(unread: 101)
        for (w, h): (CGFloat, CGFloat) in [(320, 568), (390, 844), (844, 390)] {
            drawer.view.frame = CGRect(x: 0, y: 0, width: w, height: h)
            drawer.view.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            drawer.view.updateTraitsIfNeeded()
            drawer.move(to: 1)
            drawer.view.setNeedsLayout()
            drawer.view.layoutIfNeeded()
            inbox.layoutIfNeeded()
            #expect(drawer.heading.frame.height >= 44)
            #expect(list.frame.minY >= drawer.heading.frame.maxY)
            #expect(list.frame.maxY <= footer.frame.minY)
            #expect(footer.frame.maxY <= drawer.view.bounds.maxY)
            #expect(search.frame.height >= 44)
            #expect(search.frame.maxY <= inbox.frame.minY)
            #expect(inbox.frame.maxY <= header.bounds.height)
            #expect(inbox.badge.text == "99+")
            #expect(!inbox.caption.frame.intersects(inbox.badge.frame))
        }
        tabs.drawerInbox.stop()
        drawer.refresh()
        #expect(inbox.isHidden)
        #expect(list.tableHeaderView?.bounds.height == search.frame.maxY + InkBotSpacing.itemGap)
    }

    @Test func unreadTakesPriorityWithoutClearingUpdateReminder() {
        let menu = UIButton()
        let dot = DrawerInboxDot(button: menu)
        dot.display(unread: 125, needsAction: false, hasUpdate: true)
        #expect(dot.backgroundColor == InkBotPalette.red)
        #expect(menu.accessibilityValue?.contains("125") == true)
        dot.display(unread: 0, needsAction: false, hasUpdate: true)
        #expect(!dot.isHidden && dot.backgroundColor == InkBotPalette.tint)
        dot.display(unread: 0, needsAction: false, hasUpdate: false)
        #expect(dot.isHidden && menu.accessibilityValue == nil)
    }

    @Test func clearingUnreadKeepsInboxAvailable() {
        let button = DrawerInboxRow(unread: 8) {}
        for count in [0, -1] {
            button.display(unread: count)
            #expect(button.badge.isHidden)
            #expect(button.badge.text == nil)
            #expect(button.accessibilityValue == nil)
            #expect(button.accessibilityLabel == String(localized: "Inbox"))
            #expect(button.isEnabled && !button.isHidden)
        }
    }

    @Test func onlyTheVisibleCountIsCapped() {
        let button = DrawerInboxRow {}
        #expect(button.badge.isHidden)
        #expect(button.isAccessibilityElement)
        #expect(button.accessibilityTraits.contains(.button))
        #expect(!button.badge.isAccessibilityElement)
        for (count, text) in [(1, "1"), (99, "99"), (100, "99+"), (Int.max, "99+"), (2, "2")] {
            button.display(unread: count)
            #expect(!button.badge.isHidden)
            #expect(button.badge.text == text)
            #expect(button.accessibilityValue == String(localized: "\(count) unread"))
        }
    }

    @Test func refreshDoesNotDuplicateOpenAction() {
        var opens = 0
        let button = DrawerInboxRow { opens += 1 }
        for count in [0, 42, 42, 0] { button.display(unread: count) }
        #expect(opens == 0)
        button.sendActions(for: .primaryActionTriggered)
        #expect(opens == 1)
    }

    @Test func largeBadgeFitsNarrowDrawerInBothDirections() {
        let button = DrawerInboxRow(unread: 100) {}
        button.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        button.frame = CGRect(x: 0, y: 0, width: 252, height: 44)
        for direction in [UISemanticContentAttribute.forceLeftToRight, .forceRightToLeft] {
            button.semanticContentAttribute = direction
            button.setNeedsLayout()
            button.layoutIfNeeded()
            let badge = button.badge
            #expect(button.bounds.contains(badge.frame))
            #expect(button.caption.bounds.width > 0)
            #expect(!button.caption.frame.intersects(badge.frame))
            #expect(badge.bounds.width >= badge.intrinsicContentSize.width)
            #expect(badge.bounds.height >= badge.intrinsicContentSize.height)
            if direction == .forceLeftToRight {
                #expect(badge.frame.maxX == button.bounds.maxX - 20)
            } else {
                #expect(badge.frame.minX == button.bounds.minX + 20)
            }
        }
        button.display(unread: 0)
        button.layoutIfNeeded()
        #expect(button.caption.bounds.width > 0)
    }
}
