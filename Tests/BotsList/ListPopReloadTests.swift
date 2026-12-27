// [perf] A pop back to Bots or Sessions reloads the list once the slide has landed, not in the pop's first frame, and
// changes that arrive mid-slide fold into that one reload (App/Bots/BotsViewController.swift, `reloadWhenTransitionEnds`).

import Testing
import UIKit
@testable import InkBot

@MainActor
@Suite(.serialized)
struct ListPopReloadTests {
    private final class Page: UIViewController {}

    private func bot(_ id: String) -> Bot {
        Bot(id: id, name: id.capitalized, role: nil, preview: nil, lastActive: nil, isWorking: false, unread: false,
            pinned: false, pinOrder: nil, sectionName: nil, hidden: false, canonicalSessionId: nil, head: nil)
    }

    private func session(_ id: String) -> SessionSummary {
        SessionSummary(id: id, profile: "default", title: "Chat \(id)", preview: nil, lastActive: Date(),
                       source: "desktop", unread: false, isRunning: false)
    }

    private func rows(_ view: UICollectionView) -> Int {
        (0..<view.numberOfSections).reduce(0) { $0 + view.numberOfItems(inSection: $1) }
    }

    /// Hosts `list` in a navigation controller in a window with a page pushed over it.
    private func host(_ list: UIViewController) throws -> (UIWindow, UINavigationController) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let navigation = UINavigationController(rootViewController: list)
        window.rootViewController = navigation
        window.isHidden = false
        window.layoutIfNeeded()
        list.loadViewIfNeeded()
        navigation.pushViewController(Page(), animated: false)
        window.layoutIfNeeded()
        return (window, navigation)
    }

    /// Waits for the pop to start, checks `during` while it runs, then waits for it to end.
    private func pop(_ navigation: UINavigationController, during: () -> Void) async throws {
        navigation.popViewController(animated: true)
        for _ in 0..<50 where navigation.transitionCoordinator == nil { try await Task.sleep(for: .milliseconds(5)) }
        try #require(navigation.transitionCoordinator != nil, "the pop is still sliding")
        during()
        for _ in 0..<200 where navigation.transitionCoordinator != nil || navigation.viewControllers.count != 1 {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(navigation.transitionCoordinator == nil && navigation.viewControllers.count == 1)
        try await Task.sleep(for: .milliseconds(50))
    }

    @Test func phoneAgentPickKeepsFilteredResultsAcrossRosterRefresh() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let services = TabRecordingServices()
        services.bots = [bot("ivy"), bot("otto")]
        let list = BotsViewController(services: services) { _ in Page() }
        let (window, navigation) = try host(list)
        defer { window.isHidden = true }
        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        let search = try #require(list.bar.searchController)
        list.navigationItem.searchController = search
        search.searchBar.text = "ivy"
        list.updateSearchResults(for: search)
        let filtered = rows(list.collectionView)
        #expect(filtered == 1)
        list.open("ivy", animated: false)
        #expect(navigation.topViewController is Page)
        services.bots.append(bot("grace"))
        services.onBotsChange?()
        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        #expect(list.navigationItem.searchController === search)
        #expect(list.bar.query == "ivy")
        #expect(!search.searchBar.searchTextField.isFirstResponder)
        #expect(rows(list.collectionView) == filtered)
        search.searchBar.text = ""
        list.updateSearchResults(for: search)
        #expect(rows(list.collectionView) == 3)
    }

    @Test func phoneAgentPickFromAnotherTabReplacesOldDetailInOneStep() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let services = TabRecordingServices()
        services.bots = [bot("ivy")]
        let list = BotsViewController(services: services) { _ in Page() }
        let navigation = UINavigationController(rootViewController: list)
        let old = Page()
        navigation.pushViewController(old, animated: false)
        let tabs = UITabBarController()
        tabs.viewControllers = [Page(), navigation]
        tabs.selectedIndex = 0
        list.open("ivy")
        #expect(tabs.selectedViewController === navigation)
        #expect(navigation.topViewController is Page)
        #expect(navigation.topViewController !== old)
        #expect(navigation.viewControllers.count == 2)
        #expect(navigation.transitionCoordinator?.isAnimated != true)
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController === list)
    }

    @Test func phoneSessionReturnPreservesTheVisibleRowsWhenNewChatsArriveAbove() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let services = TabRecordingServices()
        services.sessions = (0..<60).map { session("sample-\($0)") }
        let list = SessionsViewController(services: services) { _ in Page() }
        let (window, navigation) = try host(list)
        defer { window.isHidden = true }
        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        let view = try #require(list.collectionView)
        let key = SessionsViewController.key(services.sessions[30])
        let before = try #require(list.dataSource.indexPath(for: key))
        view.scrollToItem(at: before, at: .centeredVertically, animated: false)
        view.layoutIfNeeded()
        func position(_ path: IndexPath) throws -> CGFloat {
            let frame = try #require(view.layoutAttributesForItem(at: path)?.frame)
            return frame.minY - view.contentOffset.y - view.adjustedContentInset.top
        }
        let y = try position(before)
        navigation.pushViewController(Page(), animated: false)
        // UIKit installs even a nonanimated push on the next layout pass.
        // Let the list leave the window before simulating the incoming chat.
        window.layoutIfNeeded()
        services.sessions.insert(session("newest"), at: 0)
        services.onSessionsChange?()
        #expect(list.needsReload)
        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        #expect(!list.needsReload)
        let after = try #require(list.dataSource.indexPath(for: key))
        #expect(after != before)
        let restored = try position(after)
        #expect(abs(restored - y) <= 1)
    }

    @Test func pickingChatTwiceDuringPhonePushOpensOnePage() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone, !InkBotMotion.reduced else { return }
        let services = TabRecordingServices()
        services.bots = [bot("default")]
        let list = BotsViewController(services: services) { _ in Page() }
        let (window, navigation) = try host(list)
        defer { window.isHidden = true }
        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        list.open("default")
        let first = try #require(navigation.topViewController as? Page)
        list.open("default")
        #expect(navigation.topViewController === first)
        #expect(navigation.viewControllers.count == 2)
        for _ in 0..<150 where navigation.transitionCoordinator != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        navigation.popViewController(animated: false)
        list.open("default", animated: false)
        #expect(navigation.topViewController !== first)
        #expect(navigation.viewControllers.count == 2)
    }

    @Test func newChatReplacesExistingPhoneChatWithoutExposingTheList() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let services = TabRecordingServices()
        let tabs = MainTabController(services: services) { _ in Page() }
        window.rootViewController = tabs
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        let list = tabs.sessionsViewController
        let nav = try #require(list.navigationController)
        let old = Page()
        nav.pushViewController(old, animated: false)
        list.openChat(model: services.chat(for: session("sample")), fresh: true)
        #expect(nav.topViewController is Page)
        #expect(nav.topViewController !== old)
        #expect(nav.transitionCoordinator?.isAnimated != true)
        #expect(nav.viewControllers.count == 2)
        nav.popViewController(animated: false)
        #expect(nav.topViewController === list)
    }

    @Test func botsReloadsAfterThePopLandsAndFoldsMidSlideChanges() async throws {
        let services = TabRecordingServices()
        services.bots = [bot("default"), bot("ada")]
        let list = BotsViewController(services: services) { _ in UIViewController() }
        let (window, navigation) = try host(list)
        defer { window.isHidden = true }
        let before = rows(list.collectionView)
        #expect(before > 0)

        // Off screen: the change waits.
        services.bots.append(bot("grace"))
        services.onBotsChange?()
        #expect(list.needsReload)

        try await pop(navigation) {
            #expect(self.rows(list.collectionView) == before, "the pop's first frames keep the old rows")
            // A stream event mid-slide is held for the end, not reloaded on the next turn.
            services.bots.append(self.bot("linus"))
            services.onBotsChange?()
            #expect(list.needsReload)
        }
        #expect(!list.needsReload)
        #expect(rows(list.collectionView) == before + 2, "both changes landed in the one reload after the pop")
    }

    @Test func sessionsReloadsAfterThePopLands() async throws {
        let services = TabRecordingServices()
        services.sessions = [session("20261020_120000_aa000001")]
        let list = SessionsViewController(services: services, makeChat: { _ in UIViewController() })
        let (window, navigation) = try host(list)
        defer { window.isHidden = true }
        let before = rows(list.collectionView)
        #expect(before == 1)

        services.sessions.append(session("20261020_120000_aa000002"))
        services.onSessionsChange?()
        #expect(list.needsReload)

        try await pop(navigation) {
            #expect(self.rows(list.collectionView) == before, "the pop's first frames keep the old rows")
        }
        #expect(!list.needsReload)
        #expect(rows(list.collectionView) == 2)
    }

    /// The first showing of an empty list reloads in place: nothing waits for a transition.
    @Test func anUnanimatedReturnReloadsInPlace() throws {
        let services = TabRecordingServices()
        services.bots = [bot("default")]
        let list = BotsViewController(services: services) { _ in UIViewController() }
        let (window, navigation) = try host(list)
        defer { window.isHidden = true }
        services.bots.append(bot("ada"))
        services.onBotsChange?()
        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        #expect(!list.needsReload)
    }
}
