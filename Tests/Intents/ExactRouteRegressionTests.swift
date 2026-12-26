import Foundation
import Testing
import UIKit
@testable import InkBot

@MainActor struct ExactRouteRegressionTests {
    @Test func routedChatReplacesOnlyTheTargetDetailAndBackReturnsToItsList() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let tabs = MainTabController(services: TabRecordingServices()) { ChatViewController(session: $0) }
        tabs.loadViewIfNeeded()
        tabs.select(.sessions)
        let source = try #require(tabs.listStack(.sessions))
        let target = try #require(tabs.listStack(.bots))
        let list = try #require(target.viewControllers.first)
        let original = UIViewController()
        source.pushViewController(original, animated: false)
        target.pushViewController(UIViewController(), animated: false)
        let chat = ChatViewController(session: UnavailableChat(title: "Notes", profile: "ivy", head: nil))
        #expect(tabs.placeRoutedChat(chat, bot: true))
        #expect(tabs.selectedViewController === target)
        #expect(source.topViewController === original)
        #expect(target.topViewController === chat)
        #expect(target.viewControllers.count == 2)
        #expect(target.transitionCoordinator?.isAnimated != true)
        target.popViewController(animated: false)
        #expect(target.topViewController === list)
    }

    @Test func phoneDrawerIsKeptForRejectedRoutesAndClearedForAcceptedOnes() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let tabs = MainTabController(services: TabRecordingServices()) { ChatViewController(session: $0) }
        window.rootViewController = tabs
        window.isHidden = false
        defer {
            tabs.inkBotDrawer.close(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        let stack = try #require(tabs.selectedViewController as? UINavigationController)
        let list = try #require(stack.topViewController)
        let drawer = tabs.inkBotDrawer
        drawer.toggle()
        let overlay = try #require(tabs.children.first { $0 is InkBotDrawerController })
        let rejected = await tabs.clearForRoute(valid: { false })
        #expect(!rejected)
        #expect(overlay.parent === tabs)
        let cleared = await tabs.clearForRoute()
        #expect(cleared)
        #expect(overlay.parent == nil)
        #expect(stack.topViewController === list)

        drawer.toggle()
        for _ in 0..<200 where !drawer.isOpen { try await Task.sleep(for: .milliseconds(20)) }
        try #require(drawer.isOpen)
        KeyCommands.openQuickSearch(in: tabs)
        let search = try #require(stack.topViewController)
        #expect(search !== list)
        #expect(search.navigationItem.titleView is UISearchBar)
        #expect(stack.transitionCoordinator?.isAnimated != true)
        for _ in 0..<200 where tabs.children.contains(where: { $0 is InkBotDrawerController }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!tabs.children.contains { $0 is InkBotDrawerController })
        stack.popViewController(animated: false)
        #expect(stack.topViewController === list)
    }

    @Test func homeSearchHonorsKeptSheet() async {
        let rig = IntentsRig()
        ShortcutPolicy.activate(url: IntentsFixture.url, username: IntentsFixture.username, rig.defaults)
        rig.host.keepSheet = true
        await rig.runtime.route("search", id: "", epoch: ShortcutPolicy.epoch(rig.defaults))
        #expect(rig.host.searches == 0)
        #expect(rig.host.notices.isEmpty)
        #expect(rig.events == ["search", "kept search"])
    }

    @Test func talkReturnRequiresOriginalLiveChatAndClient() {
        let client = FakeGatewayClient()
        func voiceChat() -> LiveChatSession {
            let chat = LiveChatSession(client: client, account: client.account, profile: "ivy", storedSessionId: "s1",
                                       title: "", head: nil, cache: makeTempCache(), resolveSessionId: nil)
            chat.menus.isBotChat = true
            return chat
        }
        let live = voiceChat()
        let target = TalkController.PillTarget(chat: live, storedSessionId: "s1", profile: "ivy")
        #expect(TalkWiring.canReturn(to: live, target: target, client: client))
        #expect(!TalkWiring.canReturn(to: voiceChat(), target: target, client: client))
        #expect(!TalkWiring.canReturn(to: live, target: nil, client: client))
        #expect(!TalkWiring.canReturn(to: live, target: target, client: FakeGatewayClient()))
        live.chatGone = true
        #expect(!TalkWiring.canReturn(to: live, target: target, client: client))
    }

    @Test func quickTileResolvesExactProfileOrUnambiguousLegacyChat() {
        let ivy = SessionSummary(id: "s1", profile: "ivy", title: "Trip", preview: nil, lastActive: nil,
                                 source: nil, unread: false, isRunning: false)
        var other = ivy
        other.profile = "other"
        #expect(QuickActionsRouter.chatSession(profile: "ivy", sessionId: "s1", in: [other, ivy]) == ivy)
        #expect(QuickActionsRouter.chatSession(profile: "ivy", sessionId: "s1", in: [other]) == nil)
        #expect(QuickActionsRouter.chatSession(profile: "ivy", sessionId: "s2", in: [ivy]) == nil)
        #expect(QuickActionsRouter.chatSession(profile: "", sessionId: "s1", in: [other, ivy]) == nil)
        #expect(QuickActionsRouter.chatSession(profile: "", sessionId: "s1", in: [ivy]) == ivy)
    }

    @Test func missingTaskOrReassignedOwnerCannotAuthorizeDismissal() {
        let tasks = [TodoTask(id: "task1", title: "Trip", who: "bot", bot: "ivy")]
        #expect(!AlertRouteTicket.contains("task2", profile: "ivy", tasks: tasks, goals: []))
        #expect(!AlertRouteTicket.contains("task1", profile: "other", tasks: tasks, goals: []))
        #expect(AlertRouteTicket.contains("task1", profile: "ivy", tasks: tasks, goals: []))
    }

    @Test func cachedDirectoryRejectsWrongProfileStoredIDAndReplacementClient() {
        let hub = NotificationHub(), first = FakeGatewayClient(), second = FakeGatewayClient()
        hub.bindDirectory(to: first)
        hub.label(runtime: "runtime", entry: .init(who: NotificationWho(sender: "Ivy", chat: "", group: "", bot: true),
                                                  stored: "s1", profile: "ivy", badge: "s1"))
        #expect(hub.entry("runtime", profile: "ivy", stored: "s1") != nil)
        #expect(hub.entry("runtime", profile: "ivy", stored: "s2") == nil)
        #expect(hub.entry("s1", profile: "other", stored: "s1") == nil)
        hub.bindDirectory(to: second)
        #expect(hub.entry("s1", profile: "ivy", stored: "s1") == nil)
    }

    @Test func scopedShortcutSurvivesPagingOut() async {
        let rig = IntentsRig()
        ShortcutPolicy.activate(url: IntentsFixture.url, username: IntentsFixture.username, rig.defaults)
        let epoch = ShortcutPolicy.epoch(rig.defaults) ?? ""
        let target = ShortcutTarget(id: "session:s1", name: "Trip", kind: "session", sessionId: "s1",
                                    botKey: VoiceBotCatalog.key(profile: "ivy"))
        let safe = ShortcutPolicy.catalog([target], epoch: epoch, validSession: NotificationRules.valid)
        rig.defaults.set(ShortcutPolicy.encoded(safe, rig.defaults), forKey: ShortcutPolicy.catalogKey)
        rig.host.sessions = [:]
        await rig.runtime.route("open", id: epoch + ":session:s1", epoch: epoch)
        #expect(rig.host.sessionOpens == ["s1"])
    }

    @Test func pagedOutChatNeedsAnAuthorizedExactRead() async {
        let client = FakeGatewayClient()
        let key = RouteSession(client: client, profile: "ivy", stored: "s1")
        client.onRest { _, _ in throw HTTPError(status: 404, body: "deleted") }
        #expect(await key.verify(timeout: 1) == .gone)
        client.onRest { _, _ in Data(#"{"session_id":"s1","profile":"other","messages":[]}"#.utf8) }
        #expect(await key.verify(timeout: 1) == .gone)
        client.onRest { _, _ in Data(#"{"session_id":"s2","profile":"ivy","messages":[]}"#.utf8) }
        #expect(await key.verify(timeout: 1) == .gone)
        client.onRest { _, _ in Data(#"{"session_id":"s1","profile":"ivy","messages":[]}"#.utf8) }
        #expect(await key.verify(timeout: 1) == .opened)
        #expect(client.restLog.last?.path == "/api/sessions/s1/messages")
        #expect(client.restLog.last?.query.contains(URLQueryItem(name: "profile", value: "ivy")) == true)
        #expect(client.calls.isEmpty)
    }

    @Test func sameStoredIDOnAnotherClientOrProfileIsNotTheVisibleChat() {
        let client = FakeGatewayClient()
        let chat = LiveChatSession(client: client, account: client.account, profile: "ivy", storedSessionId: "s1",
                                   title: "", head: nil, cache: makeTempCache(), resolveSessionId: nil)
        #expect(!RouteSession(client: FakeGatewayClient(), profile: "ivy", stored: "s1").matches(chat))
        #expect(!RouteSession(client: client, profile: "other", stored: "s1").matches(chat))
        #expect(RouteSession(client: client, profile: "ivy", stored: "s1").matches(chat))
    }

    @Test func lateDeletionWithoutAVisitReachesObserverAndPreservesRestoreCallback() {
        let client = FakeGatewayClient()
        let chat = LiveChatSession(client: client, account: client.account, profile: "ivy", storedSessionId: "s1",
                                   title: "", head: nil, cache: makeTempCache(), resolveSessionId: nil)
        var restore = 0, results: [IntentsSessionOpen] = []
        chat.onOpenStateChange = { restore += 1 }
        IntentOpenWatch.install(on: chat) { results.append($0) }
        chat.onOpenStateChange?()
        #expect(results.isEmpty)
        chat.chatGone = true
        chat.openFinished = true
        chat.onOpenStateChange?()
        chat.onOpenStateChange?()
        #expect(results == [.gone])
        #expect(restore == 3)
    }

    @Test func readinessLostWhileWaitingForTheListNeverPresents() async {
        let rig = IntentsRig()
        ShortcutPolicy.activate(url: IntentsFixture.url, username: IntentsFixture.username, rig.defaults)
        let epoch = ShortcutPolicy.epoch(rig.defaults) ?? ""
        let target = ShortcutTarget(id: epoch + ":session:s1", name: "Trip", kind: "session", sessionId: "s1")
        rig.host.sessions = [:]
        rig.host.onSleep = { [weak host = rig.host] in host?.isReady = false; host?.sessions = ["s1": "ivy"] }
        await rig.runtime.route("open", id: target.id, epoch: epoch, fallback: target)
        #expect(rig.host.sessionOpens.isEmpty)
    }

    @Test func rosterAndPresentationShareOneBudget() async {
        let rig = IntentsRig()
        ShortcutPolicy.activate(url: IntentsFixture.url, username: IntentsFixture.username, rig.defaults)
        let epoch = ShortcutPolicy.epoch(rig.defaults) ?? ""
        let key = VoiceBotCatalog.key(profile: "ivy")
        let target = ShortcutTarget(id: epoch + ":bot:" + key, name: "Ivy", kind: "bot", botKey: key)
        rig.host.roster = []
        rig.host.onSleep = { [weak host = rig.host] in
            if let host, host.clock >= 1_009_900 { host.roster = [IntentsFixture.bot("ivy")] }
        }
        rig.host.openDelay = 200
        await rig.runtime.route("memo", id: target.id, epoch: epoch, fallback: target)
        #expect(rig.host.memos.isEmpty)
        #expect(!rig.events.contains("routed memo"))
    }
}
