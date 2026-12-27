// The signed-in root: the system's iOS 26 glass tab bar with Bots and Sessions, each in its own navigation stack, in the
// order Settings › Tabs sets ([taborder]); a tab hidden there stays built, out of the bar ([customtabs]).

import UIKit

final class MainTabController: UITabBarController, UITabBarControllerDelegate {
    /// [capabilities] the ServerIssues watch behind the More tab badge.
    private var issueObserver: NSObjectProtocol?
    private var reminderObserver: NSObjectProtocol?   // [addon-reminder]
    let services: any AppServices
    let inkBotDrawer = InkBotDrawerPresentation()
    let drawerInbox = DrawerInboxMonitor()
    // A window keeps the same identity height as the user switches primary lists.
    var inkBotHeaderCollapsed = false
    // [m2/settings] Rebuilt for a gateway switch (`installTabs`): every per-account tab owner is made again for the new
    // account, the tab controller (and a Settings sheet over it) stays.
    private(set) var botsViewController: BotsViewController
    private(set) var sessionsViewController: SessionsViewController
    let makeChat: (any ChatSessionModel) -> UIViewController
    // [m2/pages] Tabs 2–4 (Jobs, Kanban or Artifacts, More): App/Pages/PagesTabs.swift. Made again on a gateway switch.
    private(set) var pages: PagesTabs?
    /// [notifications] The last Back count (UI tests read it from the chat's back button; this is for unit checks).
    private(set) var backCountForTests = 0
    /// [restore] The cold launch's reopen of the last chat has run: from now on the screen on show is remembered
    /// (MainTabController+LaunchChat.swift). What it still waits for, if anything.
    var launchChatSettled = false
    var launchChatWatch: LaunchChatWatch?
    /// [start-page] The start page the launch put up, while nothing else has been on show since: it is not written
    /// over the chat remembered for the next launch (opening the app and quitting forgets nothing).
    weak var launchStartScreen: ChatViewController?
    /// [desktoplook] The docked tab bar of the Desktop Look (App/Theme/DesktopTabBar.swift); not in the view tree with
    /// the look off. [mac] On the Mac it stands in for the system bar in the iOS look too, as a glass capsule.
    private(set) lazy var desktopTabBar = DesktopTabBar(host: self)

    // One registration follows the visible list across tab and theme changes.
    // Let UIKit sample the entire lower edge, including the space outside the glass.
    private let bottomEdge = UIScrollEdgeElementContainerInteraction()

    func updateBottomEdge(for scroll: UIScrollView) {
        let bar: UIView
        if let style = DesktopTabBar.wanted, style != .sidebar {
            bar = desktopTabBar
        } else if !isTabBarHidden && (traitCollection.userInterfaceIdiom == .phone ||
                                      traitCollection.horizontalSizeClass == .compact) {
            bar = tabBar
        } else {
            clearBottomEdge(for: scroll)
            return
        }
        guard bottomEdge.view !== bar || bottomEdge.scrollView !== scroll else { return }
        bottomEdge.view?.removeInteraction(bottomEdge)
        bottomEdge.edge = .bottom
        bottomEdge.scrollView = scroll
        bar.addInteraction(bottomEdge)
    }

    func clearBottomEdge(for scroll: UIScrollView) {
        guard bottomEdge.scrollView === scroll else { return }
        bottomEdge.view?.removeInteraction(bottomEdge)
        bottomEdge.scrollView = nil
    }

    /// [customtabs] Every tab built, shown or not: the bar shows the ones Settings › Tabs keeps, in its order.
    private(set) var builtTabs: [UIViewController] = []
    /// Cached OpenClaw Side Chat (/btw) models per session key, opened as a sheet from chat.
    private var openClawSideChatModels: [String: OpenClawSideChatModel] = [:]
    private var sideChatOrder: [String] = []
    private var sideChatAccount: String?

    override func setViewControllers(_ viewControllers: [UIViewController]?, animated: Bool) {
        // [taborder] Every set goes in the owner's order for this gateway (Settings › Tabs), whoever builds the list.
        builtTabs = viewControllers ?? []
        #if targetEnvironment(macCatalyst)
        SidebarLayout.migrateIfNeeded(for: services.account?.id, in: .standard,
                                      botsHaveRow: services.account?.isOpenClaw == true || !MacSidebar.botsInSidebar)
        #endif
        let order = TabOrder.displayed(TabOrder.tabs(for: services.account?.id), openClaw: services.account?.isOpenClaw == true)
        let shown = TabOrder.arranged(builtTabs, tabs: order) { $0.tabBarItem.tag }
        lendHiddenLists(shown: shown)
        #if targetEnvironment(macCatalyst)
        // [mac-layout] The sidebar's Tools (More's working pages) aren't in Settings › Tabs: they follow the places,
        // before More.
        let tools = builtTabs.filter { tool in pages?.isTool(tool) == true && !shown.contains { $0 === tool } }
        // [sidebar-one-list] The places keep Settings › Tabs' order, main places and added pages mixed as saved (no
        // longer the main places first and the pages under a line); ⌘1…⌘9 and Open Quickly follow this order too.
        var placing = shown
        placing.insert(contentsOf: tools, at: placing.firstIndex { $0.tabBarItem.tag == InkBotTab.more.rawValue } ?? placing.count)
        placed = viewControllers == nil ? [] : placing
        super.setViewControllers(viewControllers == nil ? nil : slots(keeping: [selectedViewController]), animated: animated)
        #else
        // The legacy registry remains available for deep links. Its list never occupies a mobile tab.
        super.setViewControllers(viewControllers == nil ? nil : shown.filter { $0.tabBarItem.tag != InkBotTab.more.rawValue }, animated: animated)
        #endif
        #if targetEnvironment(macCatalyst)
        if isViewLoaded {
            if !isTabBarHidden { setTabBarHidden(true, animated: false) }
            if split?.isViewLoaded == true { split?.macSidebar.rebuild() }   // [mac]
        }
        #else
        if isViewLoaded { desktopTabBar.sync() }       // [desktoplook] the tabs changed (Kanban / Artifacts, a switch)
        #endif
    }

    /// [badges] The iPhone bar's count badges, over its glass (`fitBadgesInSelection`).
    private(set) var badgeOverlay: TabBadgeOverlay?
    private var barBadgesShown = true

    init(services: any AppServices, makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
        self.services = services
        self.makeChat = makeChat
        botsViewController = BotsViewController(services: services, makeChat: makeChat)
        sessionsViewController = SessionsViewController(services: services, makeChat: makeChat)
        super.init(nibName: nil, bundle: nil)
        services.onConnectionChange = { [weak self] in self?.connectionDidChange() }
        #if DEBUG
        // [customtabs] `-InkBotDebugResetTabs YES`: UI tests start from the default tabs (not the argument's own key, which
        // would hold the tabs for the whole run).
        if UserDefaults.standard.bool(forKey: "InkBotDebugResetTabs") {
            TabOrder.resetAll()
            SidebarLayout.resetAll()
        }
        #endif
        installTabs(fresh: false)
        restoreLaunchChat()          // [restore] the last chat, over the list it was opened from
        // The full bar always (owner, 2026-10-07): shrunk on scroll it read as one odd circle.
        tabBarMinimizeBehavior = .never
        fitBadgesInSelection()
        delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(tabOrderChanged), name: TabOrder.didChange, object: nil)   // [taborder]
        #if targetEnvironment(macCatalyst)
        MacWindow.tabLabels(tabBar)   // [mac]
        NotificationCenter.default.addObserver(self, selector: #selector(botsInSidebarChanged), name: MacSidebar.botsInSidebarChanged, object: nil)
        #endif
    }

    /// The iPhone bar's count badges sit inside the selected tab's grey pill (owner 2026-10-30 on 492: "the red circle
    /// sits outside the background select shadow thing"): moved 3 pt in and 4 pt down from iOS's place they clear its
    /// curve, one or two digits. And they stay in front while the glass selection slides (owner on 500: "the red
    /// notification goes behind the icon for a second"): iOS fades its own badges under the moving glass and lets the
    /// magnified icon show through, so the app draws them (`TabBadgeOverlay`) over the bar and the bar's own go clear.
    /// The iPad's and Mac's bars are left alone.
    private func fitBadgesInSelection() {
        guard traitCollection.userInterfaceIdiom == .phone else { return }
        let overlay = TabBadgeOverlay(bar: tabBar)
        overlay.onChange = { [weak self] drawn in self?.showBarBadges(!drawn) }
        tabBar.addSubview(overlay)
        badgeOverlay = overlay
    }

    /// The bar's own badges, drawn or clear (the overlay draws them). Their values stay set either way: VoiceOver reads
    /// them there and the Desktop Look bar copies them.
    private func showBarBadges(_ shown: Bool) {
        barBadgesShown = shown
        for item in tabBar.items ?? [] {
            if let conversation = item as? ConversationTabBarItem, conversation.showsUnreadBadge {
                setConversationBadge(unread: true, pending: false, on: item)
            } else if item.badgeColor != nil {
                setPendingBadge(true, on: item)
            }
        }
        applyTabBarAppearance()
    }

    /// Styles the system `UITabBar` for custom themes in the iOS look so selected and unselected icons/labels read with
    /// the skin's own `tabSelected` / `tabIdle` colours instead of leaving unselected items in UIKit's unthemed default.
    private func applyTabBarAppearance() {
        let traits = tabBar.traitCollection
        let appearance = tabBar.standardAppearance.copy()
        let selectedColor = InkBotPalette.tabSelected.resolvedColor(with: traits)
        let idleColor = InkBotPalette.tabIdle.resolvedColor(with: traits)
        tabBar.tintColor = selectedColor
        tabBar.unselectedItemTintColor = idleColor
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.iconColor = idleColor
            layout.selected.iconColor = selectedColor
            var normalTitle = layout.normal.titleTextAttributes
            normalTitle[.foregroundColor] = idleColor
            layout.normal.titleTextAttributes = normalTitle
            var selectedTitle = layout.selected.titleTextAttributes
            selectedTitle[.foregroundColor] = selectedColor
            layout.selected.titleTextAttributes = selectedTitle
        }
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            for state in [layout.normal, layout.selected] {
                state.badgeBackgroundColor = barBadgesShown ? InkBotPalette.tintFill : .clear
                state.badgeTextAttributes = [.foregroundColor: barBadgesShown ? InkBotPalette.onTintFill : UIColor.clear]
                state.badgePositionAdjustment = TabBadgeOverlay.shift
            }
        }
        tabBar.standardAppearance = appearance
        // nil uses UIKit's default at the scroll edge, which draws a second badge behind our overlay.
        tabBar.scrollEdgeAppearance = appearance
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        badgeOverlay?.refresh()
    }

    /// [jobs-badge] A tab's badge set from elsewhere (the Jobs tab's count, `PagesTabs`): the iPhone's drawn badges
    /// follow. The Mac sidebar and the Desktop Look bar watch `badgeValue` themselves.
    func badgeChanged() { badgeOverlay?.refresh() }

    /// The tabs for the signed-in account. `fresh`: a gateway switch — the list screens are made again (an open chat, a
    /// search, collapsed sections and anything else held for the old account go with them) and the selected tab stays.
    func installTabs(fresh: Bool) {
        if fresh {
            inkBotDrawer.close(animated: false)
            drawerInbox.update(force: true)
        }
        if fresh || sideChatAccount != services.account?.id {
            openClawSideChatModels.removeAll()
            sideChatOrder.removeAll()
            sideChatAccount = services.account?.id
        }
        let selectedTag = fresh ? selectedViewController?.tabBarItem.tag : nil
        #if targetEnvironment(macCatalyst)
        // [mac] Mac polish #6: Settings saved as a sidebar place (Add to Sidebar offered it) is dropped for this gateway:
        // on the Mac it is a window of its own.
        let settingsPlace = TabChoice.page(PagesTabs.settingsRowID)
        let currentOrder = TabOrder.tabs(for: services.account?.id)
        if currentOrder.contains(settingsPlace) {
            _ = TabOrder.set(currentOrder.filter { $0 != settingsPlace }, for: services.account?.id)
        }
        #endif
        // A switch made from More › Settings › Gateway lands back on that page (MEM gateway-switcher: "a switch must land
        // on the page it was made from"); the Settings pages read the new gateway when they show.
        let carried = fresh && (pages?.isMore(selectedViewController) ?? false) ? pages?.carriedMoreStack ?? [] : []
        if fresh {
            launchChatWatch = nil        // [restore] a reopened chat belonged to the old gateway
            botsViewController = BotsViewController(services: services, makeChat: makeChat)
            sessionsViewController = SessionsViewController(services: services, makeChat: makeChat)
        }
        // Set before `viewControllers`: assigning them loads this controller's view. A roster change also refreshes
        // the Sessions rows, which show their owner's name and head (`BotsViewController` holds `onBotsChange`).
        // Coalesce chrome/sidebar/workspace-bar updates to once per run-loop turn so back-to-back bot+session updates
        // (e.g. pressing Send or a 250 ms step tick) never rebuild Mac chrome twice synchronously.
        botsViewController.onDataChange = { [weak self] in
            self?.scheduleChromeRefresh(bots: true, sessionsProjects: false)
            self?.sessionsViewController.setNeedsReload(animated: false)
        }
        sessionsViewController.onDataChange = { [weak self] in
            guard let self else { return }
            self.botsViewController.setNeedsReload(animated: false)   // [chats-under] the chats under the bots
            #if targetEnvironment(macCatalyst)
            let needsBots = self.botsViewController.listsChatsUnderBots || (self.split?.isViewLoaded == true && self.split?.macSidebar.hasChatRows == true)
            #else
            let needsBots = false
            #endif
            self.scheduleChromeRefresh(bots: needsBots, sessionsProjects: true)
        }
        #if targetEnvironment(macCatalyst)
        botsViewController.onRoomsChange = { [weak self] in
            if self?.split?.isViewLoaded == true { self?.split?.macSidebar.botsChanged() }   // [bots-rail] its rooms
        }
        // Mac polish #32: a bot's question or tip points at its sidebar row (the list is folded out of sight).
        botsViewController.sidebarRow = { [weak self] id in
            self?.split.flatMap { $0.isViewLoaded ? $0.macSidebar.row(forBot: id) : nil }
        }
        #endif
        let bots = Self.navigation(botsViewController)
        bots.tabBarItem = ConversationTabBarItem(title: String(localized: "Bots"), image: TabIcons.bot, tag: 0)
        TabIcons.stylePrimary(bots.tabBarItem, .bots)
        bots.tabBarItem.accessibilityIdentifier = "tab-bots"
        let sessions = Self.navigation(sessionsViewController)
        sessions.tabBarItem = ConversationTabBarItem(title: String(localized: "Sessions"), image: TabIcons.barSymbol("bubble.left.and.bubble.right"), tag: 1)
        TabIcons.stylePrimary(sessions.tabBarItem, .sessions)
        sessions.tabBarItem.accessibilityIdentifier = "tab-sessions"
        // [m2/pages] Jobs, Kanban/Artifacts and More follow Bots and Sessions; cold launch reopens the last tab. A gateway
        // switch makes them again for the new account (the old PagesTabs cancels its work when released).
        pages = PagesTabs(services: services, makeChat: makeChat, host: self)
        let primaryTabs: [UIViewController] = [sessions, bots]
        setViewControllers(primaryTabs + (pages?.tabs ?? []), animated: false)
        if !fresh { pages?.restoreSelection() }
        if fresh {
            pages?.skipRestore()
            pages?.adoptMoreStack(carried)
            // Keep the tab by what it is (each gateway can have its own tab bar layout, and on the Mac the tab
            // controller's five children are not the sidebar's order).
            restoreVisibleTab(selectedTag)
            updateBadges()
            split?.tabsRebuilt()         // [m9/ipad] the right pane's chat belonged to the old gateway
        }
    }

    /// [all-gateways] Rebuilds only the gateway-scoped tool tabs (`PagesTabs`: Jobs, Kanban/Artifacts, More)
    /// for the newly focused Hermes gateway while keeping `botsViewController`, `sessionsViewController`, the
    /// open chat, and `MacWorkspaceBar` completely intact.
    func refreshToolTabsForFocusedGateway() {
        guard !builtTabs.isEmpty else { return }
        let selectedTag = selectedViewController?.tabBarItem.tag
        let lists = builtTabs.filter { $0.tabBarItem.tag == InkBotTab.bots.rawValue || $0.tabBarItem.tag == InkBotTab.sessions.rawValue }
        guard !lists.isEmpty else { return }
        pages = PagesTabs(services: services, makeChat: makeChat, host: self)
        pages?.skipRestore()
        setViewControllers(lists + (pages?.tabs ?? []), animated: false)
        updateBadges()   // The focused gateway can have a different set of pinned tabs.
        restoreVisibleTab(selectedTag)
    }

    private func restoreVisibleTab(_ tag: Int?) {
        if let target = tag.flatMap({ placedTab(tagged: $0) }) ?? controller(for: .sessions) ?? controller(for: .bots) ?? placedTabs.first {
            show(target)
        }
    }

    // MARK: The Mac's places ([mac-sidebar])

    #if targetEnvironment(macCatalyst)
    /// [mac-sidebar] Every tab the sidebar lists, in its order, More last. The Mac's sidebar holds as many as the owner
    /// adds (owner 2026-10-31), but a UITabBarController with more than five children hands the sixth on to a More stack
    /// of its own (`moreNavigationController`: a page opened there showed "‹ More" over the system's list, measured
    /// with nine rows). So the tab controller holds five of them at a time (`slots`) and the sidebar swaps the one
    /// clicked in; the others keep their stacks, out of the view tree, as a tab not on show is anyway.
    private var placed: [UIViewController] = []
    /// What UIKit shows before it adds its own More.
    static let slotLimit = 5

    /// The children for the tab controller: every place while they fit, else `wanted` first (the one about to show,
    /// the one on show), then the lists (Bots and Sessions, where chats open) and More, then the ones held now; in the
    /// sidebar's order.
    private func slots(keeping wanted: [UIViewController?]) -> [UIViewController] {
        guard placed.count > Self.slotLimit else { return placed }
        var keep: [UIViewController] = []
        func add(_ controller: UIViewController?) {
            guard let controller, keep.count < Self.slotLimit, placed.contains(where: { $0 === controller }),
                  !keep.contains(where: { $0 === controller }) else { return }
            keep.append(controller)
        }
        wanted.forEach(add)
        placed.filter { TabChoice(tag: $0.tabBarItem.tag)?.isList ?? false }.forEach(add)
        placed.filter { $0.tabBarItem.tag == InkBotTab.more.rawValue }.forEach(add)
        (super.viewControllers ?? []).forEach(add)
        placed.forEach(add)
        return placed.filter { controller in keep.contains { $0 === controller } }
    }

    /// Any tab given for selection is first made one of the tab controller's children (a stack from elsewhere, such as
    /// the right pane's origin going back, can be any place in the sidebar).
    override var selectedViewController: UIViewController? {
        get { super.selectedViewController }
        set {
            let changed = newValue !== super.selectedViewController
            if let newValue { slotIndex(for: newValue) }
            if let newValue, changed { split?.tabWillShow(newValue) }   // [mac] a tester's freeze
            super.selectedViewController = newValue
            if changed { reportShownTab() }
        }
    }
    #else
    override var selectedViewController: UIViewController? {
        get { super.selectedViewController }
        set {
            let changed = newValue !== super.selectedViewController
            super.selectedViewController = newValue
            if changed { reportShownTab() }
        }
    }
    #endif

    /// Every tab the bar (or the Mac's sidebar) lists, in its order, More last. On the iPhone and iPad the tab
    /// controller's own children.
    var placedTabs: [UIViewController] {
        #if targetEnvironment(macCatalyst)
        placed
        #else
        viewControllers ?? []
        #endif
    }

    /// The place `controller` has among the tab controller's children, for `selectedIndex`. [mac-sidebar] On the Mac a
    /// sidebar place the tab controller doesn't hold now is swapped in first.
    @discardableResult func slotIndex(for controller: UIViewController) -> Int? {
        if let index = viewControllers?.firstIndex(where: { $0 === controller }) { return index }
        #if targetEnvironment(macCatalyst)
        guard placed.contains(where: { $0 === controller }) else { return nil }
        let current = super.selectedViewController
        super.setViewControllers(slots(keeping: [controller, current]), animated: false)
        if let current, super.selectedViewController !== current, let back = viewControllers?.firstIndex(where: { $0 === current }) {
            super.selectedIndex = back
        }
        return viewControllers?.firstIndex(where: { $0 === controller })
        #else
        return nil
        #endif
    }

    /// Shows `controller`, one of `placedTabs` (set even when already shown, as `selectedIndex = n` was).
    func show(_ controller: UIViewController) {
        guard let index = slotIndex(for: controller) else { return }
        selectedIndex = index
    }

    /// A place picked on a bar of the app's own (the Mac's sidebar), as the system bar picks a tab: a second pick of the
    /// one on show goes back to its root.
    func pick(_ target: UIViewController, animated: Bool = true) {
        if selectedViewController === target {
            // A drawer destination is an explicit route, never a second tap on a tab.
            guard !inkBotDrawer.routing, !isReturningOnPhone else { return }
            Haptics.play(.selection)
            // [tabretap] At the root already: back to the top of the page.
            if !TabRetap.scrollToTop(target, animated: animated) {
                _ = (target as? UINavigationController)?.popToRootViewController(animated: animated)
            }
            return
        }
        guard delegate?.tabBarController?(self, shouldSelect: target) ?? true, let index = slotIndex(for: target) else { return }
        // On a visible system bar our delegate has already acknowledged this tap.
        if !inkBotDrawer.routing, delegate !== self || !Self.systemBarTicks(barHidden: isTabBarHidden, ownBar: DesktopTabBar.wanted != nil) {
            Haptics.play(.selection)
        }
        selectedIndex = index
        delegate?.tabBarController?(self, didSelect: target)
    }

    /// Settings on show (⌘, and the Mac sidebar's Sidebar Settings…): its own tab when Settings › Tabs gave it one (More
    /// then has no Settings row to open), otherwise More's Settings row.
    func showSettings() {
        #if !targetEnvironment(macCatalyst)
        let presenter: UIViewController = split ?? self
        guard presenter.presentedViewController == nil else { return }
        if let finish = inkBotDrawer.prepareForSheet() {
            SettingsScreens.presentSettings(from: presenter, services: services) { _ in finish() }
        } else {
            SettingsScreens.presentSettings(from: presenter, services: services)
        }
        #else
        if let tab = placedTab(tagged: TabChoice.page("settings").tag) {
            if let split { split.switchPlace(to: tab) { show(tab) } } else { show(tab) }
            _ = (tab as? UINavigationController)?.popToRootViewController(animated: false)
            return
        }
        guard let more = pages?.more, let stack = more.navigationController, let index = slotIndex(for: stack) else { return }
        selectedIndex = index
        stack.popToRootViewController(animated: false)
        more.loadViewIfNeeded()
        more.open(rowId: "settings")
        #endif
    }

    /// The place tagged `tag` (a tab's `tabBarItem.tag`), if listed.
    func placedTab(tagged tag: Int) -> UIViewController? {
        placedTabs.first { $0.tabBarItem.tag == tag }
    }

    // MARK: Tabs by what they are ([taborder]: Settings › Tabs moves them, so a place says nothing)

    /// The tab's stack, wherever it sits; nil while it isn't in the bar.
    func controller(for tab: InkBotTab) -> UIViewController? {
        placedTab(tagged: tab.rawValue)
    }

    /// Where `tab` sits among the tab controller's children now (on the Mac swapped in first).
    func index(of tab: InkBotTab) -> Int? {
        controller(for: tab).flatMap(slotIndex(for:))
    }

    /// Shows `tab`, wherever it sits (set even when already shown, as `selectedIndex = n` was). [customtabs] A hidden
    /// Bots or Sessions shows the other list instead: what was going to open there opens on it.
    func select(_ tab: InkBotTab) {
        guard let index = index(of: tab) ?? tab.otherList.flatMap(index(of:)) else { return }
        selectedIndex = index
    }

    /// [customtabs] The stack a chat opened for `tab` lands on: the list's own, or while it is hidden the other list's.
    func listStack(_ tab: InkBotTab) -> UINavigationController? {
        (controller(for: tab) ?? tab.otherList.flatMap(controller(for:))) as? UINavigationController
    }

    /// [customtabs] A hidden Bots or Sessions stack hands what is pushed on it (a notification's chat, Siri, Talk, New
    /// Bot…) to the other list's stack, which shows; a chat left open on it closes as it hides.
    private func lendHiddenLists(shown: [UIViewController]) {
        for tab in [InkBotTab.bots, .sessions] {
            guard let stack = builtTabs.first(where: { $0.tabBarItem.tag == tab.rawValue }) as? PaneNavigationController else { continue }
            guard !shown.contains(where: { $0 === stack }) else { stack.standIn = nil; continue }
            if stack.standIn == nil, stack.viewControllers.count > 1 { stack.popToRootViewController(animated: false) }
            stack.standIn = tab.otherList.flatMap { other in shown.first { $0.tabBarItem.tag == other.rawValue } } as? UINavigationController
        }
    }

    /// The tab on show.
    var shownTab: InkBotTab? {
        selectedViewController.flatMap { InkBotTab(rawValue: $0.tabBarItem.tag) }
    }

    /// Settings › Tabs changed: the stacks again, in the new order and with the page tabs now chosen, the tab on show
    /// kept if still visible.
    @objc private func tabOrderChanged(_ note: Notification) {
        if let accountId = note.object as? String, accountId != services.account?.id { return }
        guard !builtTabs.isEmpty else { return }
        let shown = selectedViewController
        let before = placedTabs
        let lists = builtTabs.filter { $0.tabBarItem.tag == InkBotTab.bots.rawValue || $0.tabBarItem.tag == InkBotTab.sessions.rawValue }
        pages?.tabsChanged()
        setViewControllers(lists + (pages?.tabs ?? []), animated: false)
        updateBadges()   // Transfer attention to or from Bots immediately when Sessions is toggled.
        if let shown, let index = viewControllers?.firstIndex(of: shown) { selectedIndex = index; return }
        #if targetEnvironment(macCatalyst)
        // [mac] Mac polish (after #29): the Mac sidebar has no More row, so a place removed while on show (Remove from
        // Sidebar) leaves its spot to the place above it, else Bots, not to a More list nobody can reach or see marked.
        let now = placedTabs
        let above = before.prefix { $0 !== shown }.reversed().first { old in
            old.tabBarItem.tag != InkBotTab.more.rawValue && now.contains { $0 === old }
        }
        let target = above ?? viewControllers?[index(of: .bots) ?? 0]
        if let target {
            if let split { split.switchPlace(to: target) { self.show(target) } } else { show(target) }
        } else {
            selectedIndex = index(of: .bots) ?? 0
        }
        #else
        restoreVisibleTab(shown?.tabBarItem.tag)
        #endif
    }

    /// UIKit removes the outgoing page from the stack at the *start* of a pop.
    /// Until it settles, a second gesture must not treat the underlying list as the visible root.
    var isReturningOnPhone: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let stack = selectedViewController as? UINavigationController,
              let transition = stack.transitionCoordinator,
              let source = transition.viewController(forKey: .from) else { return false }
        return source.isMovingFromParent || (transition.isInteractive &&
            (source.navigationController === stack || transition.viewController(forKey: .to)?.navigationController === stack))
    }

    /// [tabretap] The system bar's second tap of the tab on show: at its root page, the page scrolls to the top (a
    /// pushed page still goes back to the root first, which the system does).
    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        guard !isReturningOnPhone else { return false }
        cancelPendingChatRestore()
        SpringRowPan.dismissAll(animated: false)
        // [tab-haptic] Owner 2026-11-11: "I want taptic feedback when you tap on a menu button in the nav bar in the
        // bottom of the screen." A tick on every tap of the system bar, a second tap of the tab on show too. The app's
        // own bars (the Desktop Look's, the Mac's sidebar) ask here with the system bar hidden and play their own.
        if !inkBotDrawer.routing, Self.systemBarTicks(barHidden: isTabBarHidden, ownBar: DesktopTabBar.wanted != nil) { Haptics.play(.selection) }
        if !inkBotDrawer.routing, viewController === selectedViewController { TabRetap.scrollToTop(viewController) }
        return true
    }

    /// Whether a tap reaching `shouldSelect` came from the system bar (the only bar that plays no tick of its own).
    nonisolated static func systemBarTicks(barHidden: Bool, ownBar: Bool) -> Bool { !barHidden && !ownBar }

    /// The Sessions list refreshes on its on-screen cadence only while its tab shows (spec 03 §7.7).
    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        playTabMotion(viewController.tabBarItem)
        reportShownTab()
    }

    /// [tabmotion] A tab tapped in the system bar (a second tap of the shown tab too): its icon moves (`TabMotion`).
    /// The app's own bars play theirs; their picks come through here with the system bar hidden.
    private func playTabMotion(_ item: UITabBarItem?) {
        guard !isTabBarHidden, DesktopTabBar.wanted == nil, let item, let index = tabBar.items?.firstIndex(of: item) else { return }
        TabMotion.playSelection(in: tabBar, at: index, item: item)
    }

    #if DEBUG
    /// `-InkBotDebugTabMotion YES`: each tab's motion in turn, one every 1.5 s, in whichever bar shows (screen recordings).
    private func debugTabMotion(step: Int = 0) {
        guard UserDefaults.standard.bool(forKey: "InkBotDebugTabMotion"), let items = viewControllers?.map(\.tabBarItem) else { return }
        let index = step % max(items.count, 1)
        // `-InkBotDebugTabMotionSelect YES`: each tab is selected first, as a tap does (the bar's selection moving with it).
        if UserDefaults.standard.bool(forKey: "InkBotDebugTabMotionSelect") { selectedIndex = index }
        if DesktopTabBar.wanted == nil { playTabMotion(items[index]) } else { desktopTabBar.playMotion(at: index) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.debugTabMotion(step: step + 1) }
    }
    private var debugTabMotionStarted = false
    #endif

    override var selectedIndex: Int {
        willSet {
            if newValue != selectedIndex {
                cancelPendingChatRestore()
                SpringRowPan.dismissAll(animated: false)
            }
            #if targetEnvironment(macCatalyst)
            // [mac] A tester (2026-11-14): a chat left over the incoming tab's list comes off it before the switch
            // puts that list in the window (`RootSplitController.tabWillShow`).
            if newValue != selectedIndex, let tabs = viewControllers, tabs.indices.contains(newValue) { split?.tabWillShow(tabs[newValue]) }
            #endif
        }
        didSet { reportShownTab() }
    }

    private func reportShownTab() {
        AppLog.note("screen", "tab \(selectedIndex): \(selectedViewController.map { ($0 as? UINavigationController)?.viewControllers.first ?? $0 }.map { String(describing: type(of: $0)) } ?? "none")")
        services.setSessionsListShown(shownTab == .sessions)
        #if targetEnvironment(macCatalyst)
        services.setBotsListShown(shownTab == .bots || MacSidebar.botsInSidebar)
        #else
        services.setBotsListShown(shownTab == .bots)
        if split?.isViewLoaded == true { split?.inkBotTabDidChange() }
        #endif
        PresenceHooks.askTabShown?(showsAskTab)   // [presence] UX study #135
        pages?.noteSelected(selectedViewController?.tabBarItem.tag)     // [m2/pages] tab restore + a deferred Kanban/Artifacts swap
        noteLaunchScreen()                   // [restore]
        #if !targetEnvironment(macCatalyst)
        if isViewLoaded, DesktopTabBar.wanted != nil { desktopTabBar.selectionChanged() }   // [desktoplook]
        #endif
        if split != nil { paneSelectionChanged() }   // [m9/ipad] the list now on show marks the open chat's row
        #if targetEnvironment(macCatalyst)
        if split?.isViewLoaded == true {   // [mac]
            split?.macSidebar.selectionChanged()
            split?.macWorkspaceBar.sync()
            split?.listFoldMayHaveChanged()   // [bots-rail] Bots folds into the rail; another tab's list comes back
        }
        // [mac] Stress test 2026-10-28 #17: a tab's own list never passed through a push's `didShow`, so only pushed
        // pages lit the row under the pointer. The list on show takes the same hover now (installed once per list).
        if let root = (selectedViewController as? UINavigationController)?.viewControllers.first {
            DispatchQueue.main.async { PointerEffects.install(in: root) }
        }
        #endif
    }

    #if targetEnvironment(macCatalyst)
    @objc private func botsInSidebarChanged() {
        services.setBotsListShown(shownTab == .bots || MacSidebar.botsInSidebar)
    }
    #endif

    /// [presence] Sessions or More is on show: nothing there opens the browser plugin's list, so the presence centre
    /// listens for a bot's browser ask itself (UX study #135).
    var showsAskTab: Bool { shownTab == .sessions || pages?.isMore(selectedViewController) == true }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func navigation(_ root: UIViewController) -> UINavigationController {
        let navigation = PaneNavigationController(rootViewController: root)   // [m9/ipad] routes opens to the right pane
        navigation.navigationBar.prefersLargeTitles = true
        navigation.delegate = PushedPageTitles.shared
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        inkBotDrawer.install(on: self)
        drawerInbox.sourceChanged = { [weak self] in self?.inkBotDrawer.refresh() }
        view.backgroundColor = InkBotPalette.panePage
        applyTabBarAppearance()
        NotificationCenter.default.addObserver(self, selector: #selector(themeDidChange), name: Theme.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleOpenClawSideChat(_:)), name: .inkBotOpenClawOpenSideChat, object: nil)
        // The controller sees an appearance change before the bar inherits it. Resolve the tints when the bar updates.
        tabBar.registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitAccessibilityContrast.self]) { [weak self] (_: UITabBar, _) in
            self?.applyTabBarAppearance()
        }
        #if targetEnvironment(macCatalyst)
        if !isTabBarHidden { setTabBarHidden(true, animated: false) }
        #else
        desktopTabBar.sync()                 // [desktoplook] shows only with the look on; follows Theme.didChange itself
        #endif
        // The list controllers subscribe at initialization. Only visible tabs need views.
        updateBadges()
    }

    @objc private func themeDidChange() {
        applyTabBarAppearance()
    }

    @objc private func handleOpenClawSideChat(_ note: Notification) {
        guard let account = services.account, account.isOpenClaw,
              let client = (services as? PagesServices)?.gateway,
              client.account.id == account.id,
              let source = note.object as? any GatewayClient, source === client,
              let info = note.userInfo,
              let key = info["sessionKey"] as? String else { return }
        var presenter: UIViewController = split ?? self
        while let next = presenter.presentedViewController { presenter = next }
        guard presenter.viewIfLoaded?.window?.isKeyWindow == true else { return }
        let title = (info["title"] as? String) ?? String(localized: "Chat")
        let model: OpenClawSideChatModel
        if let existing = openClawSideChatModels[key], existing.client === client {
            model = existing
            model.sessionTitle = title
        } else {
            model = OpenClawSideChatModel(client: client, sessionKey: key, sessionTitle: title)
            openClawSideChatModels[key] = model
        }
        sideChatOrder.removeAll { $0 == key }
        sideChatOrder.append(key)
        // Keep the active sheet, in-flight operations and unsent edits even under pressure.
        while sideChatOrder.count > 8, let victim = sideChatOrder.first(where: { id in
            guard id != key, let old = openClawSideChatModels[id] else { return false }
            return old.draft.isEmpty && old.stagedQuote == nil && !old.sending && !old.loadingHistory
        }) {
            openClawSideChatModels[victim] = nil
            sideChatOrder.removeAll { $0 == victim }
        }
        if let quote = info["quote"] as? String, !quote.isEmpty { model.stageSelection(quote) }
        let question = info["question"] as? String
        Task { await model.open(question: question) }
        if let visible = presenter as? OpenClawSideChatViewController, visible.model === model { return }
        let vc = OpenClawSideChatViewController(model: model) { [weak presenter] in
            presenter?.dismiss(animated: true)
        }
        vc.modalPresentationStyle = .pageSheet
        vc.sheetPresentationController?.detents = [.large()]
        vc.sheetPresentationController?.prefersGrabberVisible = true
        presenter.present(vc, animated: true)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        updateBadges()
        reportShownTab()
    }

    /// UIKit visibility markers for the selected list only. The first network answer can land on
    /// either side of appearance, including an unchanged roster that needs no new snapshot.
    func noteVisibleLaunchList() {
        guard viewIfLoaded?.window != nil, let model = services as? AppModel else { return }
        let populated: Bool
        let fresh: Bool
        switch shownTab {
        case .bots:
            guard botsViewController.viewIfLoaded?.window != nil else { return }
            populated = !model.bots.isEmpty
            fresh = model.launchBotsFresh
        case .sessions:
            guard sessionsViewController.viewIfLoaded?.window != nil else { return }
            populated = model.sessionStore?.holdsRows == true
            fresh = model.launchSessionsFresh
        default: return
        }
        if populated { StartupTimings.shared.markOnce("launch.populatedTabsVisible") }
        if fresh { StartupTimings.shared.markOnce("launch.freshListVisible") }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        drawerInbox.stop()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !DeviceWord.isMac, let pages = services as? any PagesServices { drawerInbox.start(pages) }
        StartupTimings.shared.markOnce("launch.tabsVisible")
        noteVisibleLaunchList()
        if view.isUserInteractionEnabled, view.window?.isKeyWindow == true {
            StartupTimings.shared.markOnce("launch.tabsInteractive")
        }
        #if DEBUG
        guard !debugTabMotionStarted else { return }
        debugTabMotionStarted = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.debugTabMotion() }
        #endif
    }

    /// `services.onConnectionChange` lands here. The Bots list's skeleton, offline empty state and "Offline" /
    /// "Reconnecting…" subtitle follow it.
    func connectionDidChange() {
        botsViewController.setNeedsReload(animated: true)
        pages?.connectionChanged()
        drawerInbox.update()
        InkBotHeader.refresh(in: services)
        inkBotDrawer.refresh()
        #if targetEnvironment(macCatalyst)
        NotificationCenter.default.post(name: MacSidebar.connectionChanged, object: nil)   // [sidebar-tidy] the foot's gateway dot
        #endif
    }

    private var chromeRefreshScheduled = false
    private var chromeRefreshNeedsBots = false
    private var chromeRefreshNeedsProjects = false

    private func scheduleChromeRefresh(bots: Bool, sessionsProjects: Bool) {
        if bots { chromeRefreshNeedsBots = true }
        if sessionsProjects { chromeRefreshNeedsProjects = true }
        guard !chromeRefreshScheduled else { return }
        chromeRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.chromeRefreshScheduled = false
            let runBots = self.chromeRefreshNeedsBots
            let runProjects = self.chromeRefreshNeedsProjects
            self.chromeRefreshNeedsBots = false
            self.chromeRefreshNeedsProjects = false
            self.updateBadges()
            if runBots {
                self.drawerInbox.update()
                InkBotHeader.refresh(in: self.services)
            } else if runProjects && !DeviceWord.isMac {
                // A session prompt or failure may change before the roster catches up.
                InkBotHeader.refresh(in: self.services, listsOnly: true)
            }
            self.inkBotDrawer.refresh()
            #if targetEnvironment(macCatalyst)
            if let split = self.split, split.isViewLoaded {
                if runBots { split.macSidebar.botsChanged() }
                if runProjects { split.macSidebar.sessionsProjectsChanged() }
                split.macWorkspaceBar.sync()
            }
            #endif
        }
    }

    /// A non-nil item override marks a pending response for the custom bars and sidebar. Hide both the
    /// override and its digits when the overlay is drawing, so UIKit cannot show a second badge beneath it.
    private func setPendingBadge(_ pending: Bool, on item: UITabBarItem) {
        let fill: UIColor? = pending ? (barBadgesShown ? InkBotPalette.orange : .clear) : nil
        guard item.badgeColor != fill else { return }
        item.badgeColor = fill
        let ink = barBadgesShown ? TabBadgeStyle.pendingInk : UIColor.clear
        for state in [UIControl.State.normal, .selected] {
            item.setBadgeTextAttributes(pending ? [.foregroundColor: ink] : nil, for: state)
        }
    }

    private func setConversationBadge(unread: Bool, pending: Bool, on item: UITabBarItem) {
        (item as? ConversationTabBarItem)?.showsUnreadBadge = unread
        guard unread else {
            setPendingBadge(pending, on: item)
            return
        }
        item.badgeColor = barBadgesShown ? InkBotPalette.red : .clear
        for state in [UIControl.State.normal, .selected] {
            item.setBadgeTextAttributes([.foregroundColor: barBadgesShown ? UIColor.white : UIColor.clear], for: state)
        }
    }

    /// Phone tab numbers are unread messages, while Back and the existing desktop behavior count conversations.
    /// Unknown counts stay non-numeric; an approval alone never makes an unread badge.
    func updateBadges() {
        let sessionsItem = controller(for: .sessions)?.tabBarItem
        let combined = sessionsItem == nil ? BotsViewController.drawerApp(services) : nil
        let listedBots = (combined?.bots ?? services.bots).filter { !$0.hidden && $0.unread }
        let listedSessions = (combined.map { BotsViewController.drawerChats($0) } ?? services.sessions)
            .filter { SessionList.isVisible($0) && !$0.archived }
        let unreadSessions = listedSessions.filter(\.unread)
        var bots = listedBots.count
        var sessions = unreadSessions.count
        var needsYou = combined.map { BotList.drawerBadge(bots: $0.bots, chats: listedSessions).waiting }
            ?? SessionList.needsYouCount(listedSessions)
        let botEntries = listedBots.map {
            UnreadTabTally.Entry(key: SessionStore.writeKey(id: $0.canonicalSessionId ?? "bot:" + $0.id, profile: $0.id),
                                 count: $0.unreadMessageCount)
        }
        let sessionEntries = unreadSessions.map {
            UnreadTabTally.Entry(key: SessionStore.writeKey(id: $0.id, profile: $0.profile), count: $0.unreadMessageCount)
        }
        var botBadge = DeviceWord.isMac ? BadgeMath.backTitle(combined == nil ? bots : bots + sessions)
            : UnreadTabTally.badge(combined == nil ? botEntries : botEntries + sessionEntries)
        var sessionBadge = DeviceWord.isMac ? BadgeMath.backTitle(sessions) : UnreadTabTally.badge(sessionEntries)
        #if DEBUG
        // `-InkBotDebugTabBadges "<bots>,<sessions>"`: fixed counts for screenshots of the badges in the bars.
        if let forced = UserDefaults.standard.string(forKey: "InkBotDebugTabBadges")?.split(separator: ",").compactMap({ Int($0) }), forced.count == 2 {
            (bots, sessions, needsYou) = (forced[0], forced[1], 0)
            botBadge = BadgeMath.backTitle(combined == nil ? bots : bots + sessions)
            sessionBadge = BadgeMath.backTitle(sessions)
        }
        #endif
        if let botsItem = controller(for: .bots)?.tabBarItem {
            let pending = combined != nil && botBadge == nil && needsYou > 0
            updateConversationBadge(botBadge, waiting: pending ? needsYou : 0, on: botsItem)
        }
        if let sessionsItem { updateConversationBadge(sessionBadge, waiting: needsYou, on: sessionsItem) }
        setBackCount(bots + sessions)
        updateIssueBadge()
    }

    private func updateConversationBadge(_ unread: String?, waiting: Int, on item: UITabBarItem) {
        let badge = unread ?? BadgeMath.backTitle(waiting)
        if item.badgeValue != badge { item.badgeValue = badge }
        setConversationBadge(unread: unread != nil, pending: unread == nil && waiting > 0, on: item)
        if !DeviceWord.isMac, let unread {
            item.accessibilityValue = unread == UnreadTabTally.dot
                ? String(localized: "Unread") : String(localized: "\(unread) unread messages")
        } else { item.accessibilityValue = nil }
    }

    /// [capabilities] The More tab's badge is the number of connectors that need the owner (3x §8.4); its accessibility
    /// value says which. The app-icon badge is not touched (it means unread chats).
    func updateIssueBadge() {
        ServerIssues.shared.use(account: services.account?.id ?? "")
        AddOnReminder.shared.use(account: services.account?.id ?? "")
        PluginUpdateReminder.shared.use(account: services.account?.id ?? "")   // [plugin-updates]
        if reminderObserver == nil {
            reminderObserver = NotificationCenter.default.addObserver(forName: AddOnReminder.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.showIssueCount() }
            }
        }
        if issueObserver == nil {
            // Only re-reads the count: switching the account from here again let two live roots on different
            // accounts hand ServerIssues back and forth, each switch posting the change the other answered, until
            // the stack ran out (UI hunt 2026-10-15, the Talk suite after a run that left several gateways saved).
            issueObserver = NotificationCenter.default.addObserver(forName: ServerIssues.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.showIssueCount() }
            }
        }
        showIssueCount()
    }

    private func showIssueCount() {
        let issues = ServerIssues.shared, reminder = AddOnReminder.shared
        // [plugin-updates] Plugins with an update count beside the add-on's: one each.
        let plugins = PluginUpdateReminder.shared
        let reminders = (reminder.badged ? 1 : 0) + plugins.count
        let spoken = [reminder.spoken, plugins.spoken].compactMap { $0 }.joined(separator: ", ").nilIfEmpty
        // [addon-reminder] The add-on reminder counts on the tab that holds Settings: Settings' own tab when Settings ›
        // Tabs made it one, otherwise More (beside the connectors that need the owner).
        let settingsTab = placedTab(tagged: TabChoice.page("settings").tag)
        let reminderBadge = reminders > 0 ? String(reminders) : nil
        if settingsTab?.tabBarItem.badgeValue != reminderBadge { settingsTab?.tabBarItem.badgeValue = reminderBadge }
        if settingsTab?.tabBarItem.accessibilityValue != spoken { settingsTab?.tabBarItem.accessibilityValue = spoken }
        guard let more = placedTabs.first(where: { ($0 as? UINavigationController)?.viewControllers.first is MoreViewController }) else {
            badgeOverlay?.refresh(); return
        }
        #if targetEnvironment(macCatalyst)
        // [mac-ui-issues] The Mac's More list has no Settings row: the sidebar's gear carries the reminder's dot.
        split?.macSidebar.showSettingsDot(reminders > 0, spoken: spoken)
        let remind = false
        #else
        let remind = reminders > 0 && settingsTab == nil
        #endif
        var count = issues.count + (remind ? reminders : 0)
        #if DEBUG
        if UserDefaults.standard.object(forKey: "InkBotDebugMoreBadge") != nil { count = UserDefaults.standard.integer(forKey: "InkBotDebugMoreBadge") }
        #endif
        let badge = count > 0 ? String(count) : nil
        if more.tabBarItem.badgeValue != badge { more.tabBarItem.badgeValue = badge }
        let summary = [remind ? spoken : nil, issues.summary].compactMap { $0 }.joined(separator: ", ").nilIfEmpty
        if more.tabBarItem.accessibilityValue != summary { more.tabBarItem.accessibilityValue = summary }
        badgeOverlay?.refresh()
    }

    /// [notifications] Back inside a chat says how many other chats have an unread reply ("‹ 3", Messages' count); with
    /// none it names the list as before.
    func setBackCount(_ count: Int) {
        let title = BadgeMath.backTitle(count)
        if botsViewController.navigationItem.backButtonTitle != title {
            botsViewController.navigationItem.backButtonTitle = title
            DesktopBack.backTitleChanged()                // the fitted Back under it shows the new count
        }
        sessionsViewController.backCount = title         // its Other Apps page names the list instead
        backCountForTests = count
    }
}

/// Phone tab artwork is drawn in a 24-point square. Every pose, including the two
/// still states, uses the same geometry. Cut-outs reveal the actual bar material.
nonisolated struct InkTabArt: Sendable, Equatable {
    enum Face: Sendable { case sessions, bots, jobs, workspace }
    let face: Face
    var tab: InkBotTab {
        switch face {
        case .sessions: .sessions
        case .bots: .bots
        case .jobs: .jobs
        case .workspace: .workspace
        }
    }
    let size: CGFloat
    let active: Bool
    var running = false

    func image(progress: CGFloat, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        return renderer.image { renderer in
            let c = renderer.cgContext
            c.scaleBy(x: size / 24, y: size / 24)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.setStrokeColor(UIColor.black.cgColor)
            c.setFillColor(UIColor.black.cgColor)
            let t = min(1, max(0, progress))
            switch face {
            case .sessions: conversation(c, t)
            case .bots: companion(c, t)
            case .jobs: notebook(c, t)
            case .workspace: library(c, t)
            }
        }
    }

    private func pulse(_ t: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        guard t > start, t < end else { return 0 }
        let phase = (t - start) / (end - start)
        let s = sin(.pi * phase)
        return s * s
    }

    private func body(_ c: CGContext) {
        c.closePath()
        c.setLineWidth(active ? 1.55 : 1.85)
        c.drawPath(using: active ? .fillStroke : .stroke)
    }

    private func detail(_ c: CGContext, width: CGFloat = 1.8) {
        c.setBlendMode(active ? .clear : .normal)
        c.setLineWidth(width)
        c.strokePath()
        c.setBlendMode(.normal)
    }

    // The split vane and detached lower barb come from InkBot's app mark.
    // Draw both in local coordinates so the counter stays open at tab size.
    private func plume(_ c: CGContext, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, trail: CGFloat? = nil) {
        c.saveGState()
        c.translateBy(x: x, y: y)
        c.scaleBy(x: width / 16, y: height / 14)
        c.move(to: CGPoint(x: 0, y: 14))
        c.addQuadCurve(to: CGPoint(x: 8.3, y: 5.5), control: CGPoint(x: 2.8, y: 6.4))
        c.addLine(to: CGPoint(x: 16, y: 0))
        c.addQuadCurve(to: CGPoint(x: 7.35, y: 10.6), control: CGPoint(x: 15.3, y: 8.35))
        c.addLine(to: CGPoint(x: 10.6, y: 6.55))
        c.closePath()
        if let trail {
            c.move(to: CGPoint(x: 2.8, y: 14.7))
            c.addQuadCurve(to: CGPoint(x: 13.25, y: 10.7 - trail), control: CGPoint(x: 6.6, y: 12.1))
            c.addQuadCurve(to: CGPoint(x: 2.8, y: 14.7), control: CGPoint(x: 9.15, y: 14.45 - trail))
        }
        c.fillPath()
        c.restoreGState()
    }

    // The speech tail, diagonal nib and its little ink trail point along one axis.
    private func conversation(_ c: CGContext, _ t: CGFloat) {
        c.move(to: CGPoint(x: 2.1, y: 21.3))
        c.addQuadCurve(to: CGPoint(x: 3.25, y: 15.3), control: CGPoint(x: 4.05, y: 17.5))
        c.addCurve(to: CGPoint(x: 12.45, y: 2.5), control1: CGPoint(x: -0.25, y: 8.7), control2: CGPoint(x: 4.8, y: 2.5))
        c.addCurve(to: CGPoint(x: 22.1, y: 10.6), control1: CGPoint(x: 18.4, y: 2.5), control2: CGPoint(x: 22.1, y: 5.8))
        c.addCurve(to: CGPoint(x: 9.1, y: 19.45), control1: CGPoint(x: 22.1, y: 17.35), control2: CGPoint(x: 15.4, y: 20.45))
        c.addQuadCurve(to: CGPoint(x: 2.1, y: 21.3), control: CGPoint(x: 6.1, y: 21.25))
        body(c)
        let wing = pulse(t, from: 0.03, to: 0.76)
        let trail = pulse(t, from: 0.28, to: 0.97)
        c.setBlendMode(active ? .clear : .normal)
        plume(c, x: 6.1 + wing, y: 5.75 - 1.35 * wing, width: 11.8, height: 10.45, trail: 1.7 * trail)
    }

    // Feather antenna, inset ear pieces and a glance before the blink.
    private func companion(_ c: CGContext, _ t: CGFloat) {
        let glance = pulse(t, from: 0.12, to: 0.92)
        let nod = pulse(t, from: 0.04, to: 0.48)
        let lift = pulse(t, from: 0.29, to: 0.83)
        let blink = pulse(t, from: 0.38, to: 0.65)
        c.translateBy(x: 0, y: 0.85 * nod - 0.65 * lift)
        plume(c, x: 9.45, y: 0.95 + nod, width: 8.2 + 2.35 * lift - 2.1 * nod, height: 7.5 - nod)
        for x in [CGFloat(0.4), 21.35] {
            c.addPath(CGPath(roundedRect: CGRect(x: x, y: 12, width: 2.25, height: 5.65),
                             cornerWidth: 1.1, cornerHeight: 1.1, transform: nil))
        }
        c.fillPath()
        c.move(to: CGPoint(x: 12, y: 7.05))
        c.addCurve(to: CGPoint(x: 20.1, y: 15.8), control1: CGPoint(x: 18.65, y: 7.05), control2: CGPoint(x: 20.1, y: 9.5))
        c.addCurve(to: CGPoint(x: 12, y: 21.1), control1: CGPoint(x: 20.1, y: 20.1), control2: CGPoint(x: 17.4, y: 21.1))
        c.addCurve(to: CGPoint(x: 3.9, y: 15.8), control1: CGPoint(x: 6.6, y: 21.1), control2: CGPoint(x: 3.9, y: 20.1))
        c.addCurve(to: CGPoint(x: 12, y: 7.05), control1: CGPoint(x: 3.9, y: 9.5), control2: CGPoint(x: 5.35, y: 7.05))
        body(c)
        for base in [CGFloat(8.85), 15.15] {
            let x = base + 1.08 * glance, y: CGFloat = 14.25
            let h = 1.48 * (1 - blink)
            c.move(to: CGPoint(x: x - blink, y: y - h))
            c.addLine(to: CGPoint(x: x + blink, y: y + h))
            detail(c, width: 2.55 - 0.85 * blink)
        }
    }

    // An open seal. The long arm of the check is the nib of a quill.
    private func notebook(_ c: CGContext, _ t: CGFloat) {
        let fraction = t < 0.22 ? 1 - t / 0.22 : min(1, (t - 0.22) / 0.52)
        let spring = pulse(t, from: 0.55, to: 1)
        let center = CGPoint(x: 11.35, y: 12.65)
        c.addArc(center: center, radius: 9.12, startAngle: -0.04,
                 endAngle: 1.58 * .pi, clockwise: false)
        if active {
            c.closePath()
            c.setLineWidth(1.65)
            c.drawPath(using: .fillStroke)
        } else {
            c.setLineWidth(1.95)
            c.strokePath()
        }
        if running {
            let a = 2 * CGFloat.pi * t
            c.move(to: CGPoint(x: center.x + 5.2 * sin(a), y: center.y - 5.2 * cos(a)))
            c.addLine(to: center)
            c.addLine(to: CGPoint(x: 14.8, y: 14.6))
            detail(c, width: 2.1)
            c.setBlendMode(.normal)
            plume(c, x: 15.8, y: 0.55, width: 7.5, height: 8.05)
            return
        }
        // Keep the tip visible as the short stroke writes on.
        let short = min(1, fraction / 0.29), long = max(0, (fraction - 0.29) / 0.71)
        if short > 0 {
            c.move(to: CGPoint(x: 6.9, y: 12.1))
            c.addLine(to: CGPoint(x: 6.9 + 3.6 * short, y: 12.1 + 3.65 * short))
            if long > 0 { c.addLine(to: CGPoint(x: 10.5 + (active ? 6.65 : 6.2) * long, y: 15.75 - (active ? 8.1 : 7.3) * long)) }
            detail(c, width: 2.4 + 0.45 * spring)
        }
        let travel = 1 - long
        if active {
            c.setBlendMode(.normal)
            plume(c, x: 15.8 + travel, y: 0.55 + 1.3 * travel, width: 7.5 - travel, height: 8.05 - 1.45 * travel)
        } else {
            plume(c, x: 11.75 + travel * 2, y: 1.05 + 1.6 * travel, width: 11.1 - travel * 2, height: 12.45 - 3 * travel)
        }
    }

    // A fan of files slides out of the swept edge of an archive pocket.
    private func library(_ c: CGContext, _ t: CGFloat) {
        let lift = pulse(t, from: 0.02, to: 0.76)
        let fan = pulse(t, from: 0.16, to: 0.91)
        let settle = pulse(t, from: 0.39, to: 1)
        c.setLineWidth(1.8)
        c.move(to: CGPoint(x: 2, y: 15))
        c.addLine(to: CGPoint(x: 2, y: 7.05))
        c.addQuadCurve(to: CGPoint(x: 5.1, y: 4.05), control: CGPoint(x: 2, y: 4.05))
        c.addLine(to: CGPoint(x: 8.3, y: 4.05))
        c.addLine(to: CGPoint(x: 10.65, y: 6.3))
        c.strokePath()
        c.move(to: CGPoint(x: 5.35, y: 11.35))
        c.addLine(to: CGPoint(x: 5.35, y: 9.05 - 0.85 * lift))
        c.addLine(to: CGPoint(x: 16.85 - 1.55 * fan, y: 3.95 - 2.45 * lift))
        c.addLine(to: CGPoint(x: 18.6 - 1.55 * fan, y: 9.3))
        c.strokePath()
        c.move(to: CGPoint(x: 2, y: 11.4))
        c.addCurve(to: CGPoint(x: 22.3, y: 8.25 + 1.15 * settle), control1: CGPoint(x: 11, y: 11.55), control2: CGPoint(x: 14, y: 11.25 + settle))
        c.addLine(to: CGPoint(x: 20.75, y: 17.25))
        c.addQuadCurve(to: CGPoint(x: 16.65, y: 20.7), control: CGPoint(x: 20.05, y: 20.7))
        c.addLine(to: CGPoint(x: 5.65, y: 20.7))
        c.addQuadCurve(to: CGPoint(x: 2, y: 17.15), control: CGPoint(x: 2, y: 20.7))
        body(c)
        c.setBlendMode(active ? .clear : .normal)
        c.move(to: CGPoint(x: 9.1, y: 17.6))
        c.addQuadCurve(to: CGPoint(x: 18.9, y: 12.45 + settle), control: CGPoint(x: 13, y: 14.2))
        c.addQuadCurve(to: CGPoint(x: 9.1, y: 17.6), control: CGPoint(x: 15.95, y: 17.15))
        c.fillPath()
    }
}
/// Tab glyphs that SF Symbols lacks (lucide `bot` and `square-kanban`), drawn as template images sized and weighted
/// like the SF Symbols beside them (owner: the Bots and Kanban icons read bigger and bolder than Sessions, Jobs and
/// More). The 24-unit lucide box is 1.35× a symbol's point size, which puts the outline at a symbol's height.
enum TabIcons {
    /// The Desktop Look bar's symbol point size at 100 % (regular weight, ≈1.4 pt line).
    static let pointSize: CGFloat = 17

    private struct InkKey: Hashable {
        let tab: InkBotTab
        let side: Int
        let active: Bool
        let running: Bool
    }
    private static var inkIcons: [InkKey: UIImage] = [:]
    private static var inkRecipes: [ObjectIdentifier: InkTabArt] = [:]

    static func inkArt(of image: UIImage?) -> InkTabArt? {
        guard let image else { return nil }
        if let art = inkRecipes[ObjectIdentifier(image)] { return art }
        // UITabBarItem can wrap its selected image in another UIImage.
        guard !image.isSymbolImage, let raster = image.cgImage else { return nil }
        return inkRecipes[ObjectIdentifier(raster)]
    }

    /// Resolve the filled drawing from the stable outline even if UIKit
    /// produced a separate raster for the selected state.
    static func selectionSource(_ item: UITabBarItem) -> UIImage? {
        guard let art = inkArt(of: item.image) ?? inkArt(of: item.selectedImage) else { return item.image }
        return primary(art.tab, size: Int(art.size), active: true, running: art.running)
    }

    static func primary(_ tab: InkBotTab, size: Int = 24, active: Bool = false, running: Bool = false) -> UIImage? {
        let key = InkKey(tab: tab, side: size, active: active, running: running)
        if let cached = inkIcons[key] { return cached }
        let face: InkTabArt.Face
        switch tab {
        case .sessions: face = .sessions
        case .bots: face = .bots
        case .jobs: face = .jobs
        case .workspace: face = .workspace
        case .more: return nil
        }
        let art = InkTabArt(face: face, size: CGFloat(size), active: active, running: running)
        let image = art.image(progress: 0, scale: UIGraphicsImageRendererFormat().scale).withRenderingMode(.alwaysTemplate)
        inkIcons[key] = image
        inkRecipes[ObjectIdentifier(image)] = art
        if let raster = image.cgImage { inkRecipes[ObjectIdentifier(raster)] = art }
        return image
    }

    static func stylePrimary(_ item: UITabBarItem, _ tab: InkBotTab) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        item.image = primary(tab)
        item.selectedImage = primary(tab, active: true)
    }

    /// For the system tab bar, which draws its symbols ≈1.4× the Desktop Look's (measured on iOS 26/27: a 23 pt tall
    /// calendar, a ≈2.1 pt line); a plain image is not resized, so the glyph is drawn at that size. Solid, like the
    /// symbols beside it there (`barSymbol`); `redrawn` gives the app's own bars the outline.
    static let bot = Glyph(shape: .bot, pointSize: 23.5, line: 0.09, solid: true).made()
    static let kanban = Glyph(shape: .kanban, pointSize: 23.5, line: 0.09, solid: true).made()
    nonisolated private static let botHead = "M4 10a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2Z"
    /// 16 of the 24 units, where the outline's square is 18: solid at 18 it carried half again the ink of the icons
    /// beside it (measured after 496), the most on the bar.
    nonisolated private static let kanbanSquare = "M6 4h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2Z"

    /// [tabmotion] How a drawn glyph stands: at rest, or part way through its tap motion (`TabMotion`).
    nonisolated struct Pose: Sendable {
        /// Bots: the antenna's turn about its foot (radians, clockwise), how open the eyes are (1 open, 0 shut) and how
        /// far they look aside (glyph units, right +).
        var antenna: CGFloat = 0
        var eyes: CGFloat = 1
        var look: CGFloat = 0
        /// Kanban: each column's length, as a share of its own.
        var columns: [CGFloat] = [1, 1, 1]
        static let rest = Pose()
    }

    /// [tabmotion] A drawn glyph's recipe, kept with each image made from it, so its tap motion can draw the same
    /// glyph again in another pose. `solid`: the system bar's filled glyph (eyes and columns cut through it); else the
    /// app's own bars' outline.
    nonisolated struct Glyph: Sendable {
        enum Shape: Sendable { case bot, kanban }
        let shape: Shape
        let pointSize: CGFloat
        let line: CGFloat
        let solid: Bool

        /// The glyph at rest, remembered as this recipe's (`glyph(of:)`).
        @MainActor func made() -> UIImage {
            let image = image(.rest)
            glyphs.setObject(GlyphBox(self), forKey: image)
            return image
        }

        func image(_ pose: Pose) -> UIImage {
            let (moved, cutouts) = parts(pose)
            switch (shape, solid) {
            case (.bot, true): return TabIcons.glyph(pointSize: pointSize, line: line, body: botHead, paths: moved, cutouts: cutouts)
            case (.kanban, true): return TabIcons.glyph(pointSize: pointSize, line: line, body: kanbanSquare, paths: moved, cutouts: cutouts)
            case (.bot, false):
                return TabIcons.glyph(pointSize: pointSize, line: line, rect: nil, paths: [moved[0], SVGPathData.path(botHead)] + moved.dropFirst() + cutouts)
            case (.kanban, false):
                return TabIcons.glyph(pointSize: pointSize, line: line, rect: CGRect(x: 3, y: 3, width: 18, height: 18), paths: cutouts)
            }
        }

        /// The stroked lines and the lines cut through a solid glyph (drawn as lines in the outline), in the pose.
        private func parts(_ pose: Pose) -> (stroked: [CGPath], cut: [CGPath]) {
            func line(_ x: CGFloat, _ top: CGFloat, _ bottom: CGFloat) -> CGPath {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x, y: top))
                path.addLine(to: CGPoint(x: x, y: bottom))
                return path
            }
            switch shape {
            case .bot:
                // The antenna turns about its foot on the head; the eyes close towards their middles (a zero-length
                // round-capped line still draws a dot, but a hair of length keeps that certain).
                let turn = CGAffineTransform(translationX: 12, y: 8).rotated(by: pose.antenna).translatedBy(x: -12, y: -8)
                let open = max(pose.eyes, 0.04)
                return ([SVGPathData.path("M12 8V4H8", transform: turn), SVGPathData.path("M2 14h2"), SVGPathData.path("M20 14h2")],
                        [line(15 + pose.look, 14 - open, 14 + open), line(9 + pose.look, 14 - open, 14 + open)])
            case .kanban:
                let lengths: [CGFloat] = [7, 4, 9]
                return ([], [8, 12, 16].enumerated().map { index, x in
                    line(x, 7, 7 + lengths[index] * (pose.columns.indices.contains(index) ? pose.columns[index] : 1))
                })
            }
        }
    }

    private final class GlyphBox { let glyph: Glyph; init(_ glyph: Glyph) { self.glyph = glyph } }
    /// Each drawn glyph image → its recipe.
    private static let glyphs = NSMapTable<UIImage, GlyphBox>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    /// [tabmotion] The recipe `image` was drawn from, nil for anything else.
    static func glyph(of image: UIImage?) -> Glyph? { image.flatMap { glyphs.object(forKey: $0)?.glyph } }

    /// [tabmotion] Each tab symbol made here (the system bar's filled one, the app's bars' outline) → its name.
    private static let symbolNames = NSMapTable<UIImage, NSString>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    /// [tabmotion] The SF Symbol `image` is, when it is one of the tab symbols made here.
    static func symbolName(of image: UIImage?) -> String? { image.flatMap { symbolNames.object(forKey: $0) as String? } }

    /// The system tab bar's symbol for a tab: its filled variant, as SwiftUI's tab bar picks by itself (owner
    /// 2026-10-30 on 491, "icons look uneven": Bots, Sessions and Kanban were thin outlines and More three small dots
    /// beside the solid calendar of Jobs and photo of Artifacts). The app's own bars (Desktop Look, the Mac's sidebar)
    /// draw `outline` instead (`redrawn`), as before.
    static func barSymbol(_ name: String, outline: String? = nil) -> UIImage? {
        let filled = solid[name] ?? (name.hasSuffix(".fill") || UIImage(systemName: name + ".fill") == nil ? name : name + ".fill")
        let weight = bold.contains(filled) ? UIImage.SymbolConfiguration(weight: .bold) : nil
        guard let image = UIImage(systemName: filled, withConfiguration: weight) else { return nil }
        symbolNames.setObject(filled as NSString, forKey: image)
        let outlineName = outline ?? PagesTabs.outlineSymbol(name)
        if let plain = UIImage(systemName: outlineName), filled != (outline ?? name) || weight != nil {
            outlines.setObject(plain, forKey: image)
            symbolNames.setObject(outlineName as NSString, forKey: plain)
        }
        return image
    }

    /// [openclaw-look] A tab's line glyph for the OpenClaw Look's capsule (chats.html `.tabs svg.i`: outline icons at
    /// 23 pt): the outline of the system bar's filled symbol (Chats' two bubbles, More's ringed dots), or the app's own
    /// bars' redrawn glyph (Jobs' calendar, its running ring, Bots, Kanban). Named for the tab motion as the others are.
    static func lineSymbol(of image: UIImage?, pointSize: CGFloat) -> UIImage? {
        if let image, image === jobs || spinner(of: image) != nil || glyph(of: image) != nil {
            return redrawn(image, pointSize: pointSize)
        }
        if let name = symbolName(of: image) {
            let plain = name.hasSuffix(".fill") ? String(name.dropLast(5)) : name
            if let line = UIImage(systemName: plain) {
                symbolNames.setObject(plain as NSString, forKey: line)
                return line
            }
        }
        return redrawn(image, pointSize: pointSize)
    }

    /// Pages a tab can show (Settings › Tabs) whose symbol has no `.fill`: a solid relative, or for a glyph of lines
    /// only, its bold weight. At regular they carried a quarter to a third of the others' ink (measured after 496).
    private static let solid = ["point.3.connected.trianglepath.dotted": "point.3.filled.connected.trianglepath.dotted",
                                "gauge.with.dots.needle.67percent": "gauge.with.needle.fill"]
    private static let bold: Set<String> = ["arrow.triangle.branch", "sparkles", "point.3.filled.connected.trianglepath.dotted",
                                            "plus.forwardslash.minus"]   // Mac polish #65: Changes' +/−, lines only

    /// Each `barSymbol` → the outline the app's own bars draw.
    private static let outlines = NSMapTable<UIImage, UIImage>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    private struct GlyphCacheKey: Hashable {
        var isBot: Bool
        var pointSize: CGFloat
        var line: CGFloat
    }
    private static var glyphCache: [GlyphCacheKey: UIImage] = [:]

    static func bot(pointSize: CGFloat, line: CGFloat = 0.085) -> UIImage {
        let key = GlyphCacheKey(isBot: true, pointSize: pointSize, line: line)
        if let cached = glyphCache[key] { return cached }
        let made = Glyph(shape: .bot, pointSize: pointSize, line: line, solid: false).made()
        glyphCache[key] = made
        return made
    }

    static func kanban(pointSize: CGFloat, line: CGFloat = 0.085) -> UIImage {
        let key = GlyphCacheKey(isBot: false, pointSize: pointSize, line: line)
        if let cached = glyphCache[key] { return cached }
        let made = Glyph(shape: .kanban, pointSize: pointSize, line: line, solid: false).made()
        glyphCache[key] = made
        return made
    }

    /// The Jobs tab while jobs run (owner 2026-10-30: a spinner, not a dot): `calendar.badge.clock` with its clock cut
    /// out and a three-quarter ring turning in its place, once a second for as long as any job runs. The system bar
    /// takes only an image, so this one is 120 frames a turn (as smooth as the screen draws, owner: "A TON smoother"
    /// than 485's 12); the app's own bars turn a real ring over `Spinner.still` (`TabIconView`). Not resized by the
    /// system bar, so drawn at the idle calendar's size there (`jobs`).
    static let jobsRunning = jobsRunning(pointSize: jobsBarSize, weight: .semibold, systemBar: true)

    /// The Jobs tab's calendar in the system bar, a plain image so it can be bigger and bolder than the bar draws
    /// symbols (owner 2026-10-30 on 492: "the Jobs icon still looks smaller than the rest"). Its white grid left it
    /// 30 % less ink than the solid icons beside it; at 25 pt semibold it has the photo's ink and Sessions' height.
    /// The app's own bars draw the plain symbol (`redrawn`).
    static let jobs: UIImage = {
        let canvas = jobsCanvas(pointSize: jobsBarSize, weight: .semibold, systemBar: true)
        let image = UIGraphicsImageRenderer(size: canvas.size).image { _ in
            canvas.base.withTintColor(.black).draw(at: canvas.origin)
        }.withRenderingMode(.alwaysTemplate)
        if let plain = UIImage(systemName: "calendar.badge.clock") {
            outlines.setObject(plain, forKey: image)
            symbolNames.setObject("calendar.badge.clock", forKey: plain)
        }
        return image
    }()
    private static let jobsBarSize: CGFloat = MacIdiom.pt(25)

    /// [tabmotion] The symbol `jobs` is drawn from, where it sits in that image, and the image's size.
    static var jobsArt: (symbol: UIImage, origin: CGPoint, size: CGSize) {
        let canvas = jobsCanvas(pointSize: jobsBarSize, weight: .semibold, systemBar: true)
        return (canvas.base, canvas.origin, canvas.size)
    }

    /// `calendar.badge.clock` at a size and weight, and where it sits in a plain image of `size`.
    private static func jobsCanvas(pointSize: CGFloat, weight: UIImage.SymbolWeight, systemBar: Bool) -> (base: UIImage, origin: CGPoint, size: CGSize) {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let base = UIImage(systemName: "calendar.badge.clock", withConfiguration: config) ?? UIImage()
        // Room above it: a plain image is centred in its box, where the symbol sat on its baseline (≈2 pt lower). In
        // the system bar 2 pt puts its middle level with the icons beside it (at 0.2 × 25 pt it sat 1.5 pt low).
        let pad = (pointSize * (systemBar ? 0.08 : 0.2)).rounded()
        // The system bar centres a symbol by its alignment rect, which leaves out the clock's overhang on the right
        // (3.7 pt at 24 pt); a plain image is centred whole, so it sat 1.8 pt left of the idle icon. The same room on
        // the left puts it back. The app's own bars centre the whole symbol, so they need none.
        let lead = systemBar ? max(0, base.alignmentRectInsets.right - base.alignmentRectInsets.left) : 0
        return (base, CGPoint(x: lead, y: pad), CGSize(width: lead + base.size.width, height: base.size.height + pad))
    }

    /// The still part of the running icon and where its ring turns, in the still image's points.
    struct Spinner {
        let still: UIImage
        let centre: CGPoint
        let radius: CGFloat
        let line: CGFloat

        /// The ring's three-quarter arc, starting at `angle` (radians from the top), around `centre`.
        func arc(at angle: CGFloat, around centre: CGPoint) -> CGPath {
            let start = angle - .pi / 2
            return UIBezierPath(arcCenter: centre, radius: radius - line / 2, startAngle: start, endAngle: start + 1.5 * .pi,
                                clockwise: true).cgPath
        }
    }

    /// Each running icon made (animated or still) → its parts, so a bar can turn the ring itself.
    private static let spinners = NSMapTable<UIImage, SpinnerBox>(keyOptions: [.weakMemory, .objectPointerPersonality],
                                                                  valueOptions: .strongMemory)
    private final class SpinnerBox { let spinner: Spinner; init(_ spinner: Spinner) { self.spinner = spinner } }

    /// The parts of a running icon (`jobsRunning` or a redrawn still), nil for any other image.
    static func spinner(of image: UIImage?) -> Spinner? { image.flatMap { spinners.object(forKey: $0)?.spinner } }

    private struct JobsSpinnerKey: Hashable {
        let pointSize: Int
        let weight: Int
        let systemBar: Bool
    }
    private static var jobsSpinnerCache: [JobsSpinnerKey: Spinner] = [:]

    /// The calendar with its clock cut out, and where the ring goes. `systemBar`: drawn to sit where the system tab bar
    /// puts the idle symbol.
    static func jobsSpinner(pointSize: CGFloat, weight: UIImage.SymbolWeight = .regular, systemBar: Bool = false) -> Spinner {
        let key = JobsSpinnerKey(pointSize: Int((pointSize * 10).rounded()), weight: weight.rawValue, systemBar: systemBar)
        if let hit = jobsSpinnerCache[key] { return hit }
        let (base, origin, size) = jobsCanvas(pointSize: pointSize, weight: weight, systemBar: systemBar)
        // The clock badge in the symbol's own drawing (measured at 120 pt: centre 77 % across, 68 % down, radius 19 %
        // of the height, cut 23 %).
        let side = base.size.height
        let centre = CGPoint(x: origin.x + base.size.width * 0.773, y: origin.y + side * 0.68)
        let radius = side * 0.19, cut = side * 0.23
        let still = UIGraphicsImageRenderer(size: size).image { context in
            base.withTintColor(.black).draw(at: origin)
            context.cgContext.setBlendMode(.clear)
            context.cgContext.fillEllipse(in: CGRect(x: centre.x - cut, y: centre.y - cut, width: cut * 2, height: cut * 2))
        }.withRenderingMode(.alwaysTemplate)
        let spinner = Spinner(still: still, centre: centre, radius: radius, line: max(1.5, radius * 0.42))
        spinners.setObject(SpinnerBox(spinner), forKey: still)
        jobsSpinnerCache[key] = spinner
        return spinner
    }

    /// The running icon as one animated image (24 frames, one turn a second; one still frame with Reduce Motion or on Mac, where `TabIconView` rotates its ring on the GPU).
    static func jobsRunning(pointSize: CGFloat, weight: UIImage.SymbolWeight = .regular, systemBar: Bool = false) -> UIImage {
        let spinner = jobsSpinner(pointSize: pointSize, weight: weight, systemBar: systemBar)
        #if targetEnvironment(macCatalyst)
        let count = 1
        #else
        let count = InkBotMotion.reduced ? 1 : 24
        #endif
        let frames = (0..<count).map { step in
            UIGraphicsImageRenderer(size: spinner.still.size).image { context in
                spinner.still.draw(at: .zero)
                let ctx = context.cgContext
                ctx.addPath(spinner.arc(at: CGFloat(step) / CGFloat(count) * 2 * .pi, around: spinner.centre))
                ctx.setLineWidth(spinner.line)
                ctx.setLineCap(.round)
                ctx.setStrokeColor(UIColor.black.cgColor)
                ctx.strokePath()
            }.withRenderingMode(.alwaysTemplate)
        }
        // The frames are templates already: `withRenderingMode` on an animated image drops its scale (drawn 3× too big).
        let image = count > 1 ? UIImage.animatedImage(with: frames, duration: 1) ?? frames[0] : frames[0]
        spinners.setObject(SpinnerBox(spinner), forKey: image)
        return image
    }

    /// The same glyph redrawn at `pointSize` for the Desktop Look bar when `image` is one of these, nil for anything
    /// else (an SF Symbol, which takes the bar's symbol configuration instead). The running Jobs icon comes back still:
    /// `TabIconView` turns its ring.
    static func redrawn(_ image: UIImage?, pointSize: CGFloat) -> UIImage? {
        if let art = inkArt(of: image) {
            return primary(art.tab, size: max(1, Int((pointSize * 1.35).rounded())), running: art.running)
        }
        if let image, let outline = outlines.object(forKey: image) { return outline }
        if image === bot { return bot(pointSize: pointSize) }
        if image === kanban { return kanban(pointSize: pointSize) }
        if spinner(of: image) != nil { return jobsSpinner(pointSize: pointSize).still }
        return nil
    }

    nonisolated private static func glyph(pointSize: CGFloat, line: CGFloat, rect: CGRect?, paths: [CGPath]) -> UIImage {
        let side = (pointSize * 1.35).rounded()
        let unit = side / 24
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let ctx = context.cgContext
            ctx.scaleBy(x: unit, y: unit)
            if let rect { ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil)) }
            for path in paths { ctx.addPath(path) }
            ctx.setLineWidth(pointSize * line / unit)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.strokePath()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    /// The solid glyph: `body` filled and outlined (so it is as big as the outline glyph), `paths` stroked, `cutouts`
    /// cleared through it at the line's width.
    nonisolated private static func glyph(pointSize: CGFloat, line: CGFloat, body: String, paths: [CGPath], cutouts: [CGPath]) -> UIImage {
        let side = (pointSize * 1.35).rounded()
        let unit = side / 24
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let ctx = context.cgContext
            ctx.scaleBy(x: unit, y: unit)
            ctx.setLineWidth(pointSize * line / unit)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.addPath(SVGPathData.path(body))
            ctx.drawPath(using: .fillStroke)
            for path in paths { ctx.addPath(path) }
            ctx.strokePath()
            ctx.setBlendMode(.clear)
            for path in cutouts { ctx.addPath(path) }
            ctx.strokePath()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }
}

/// A tab icon in one of the app's own bars (Desktop Look, the Mac's glass bar and sidebar). The running Jobs icon
/// (`TabIcons.spinner(of:)`) is its still image with a ring layer turned by Core Animation at the screen's rate (up to
/// 120 Hz), never frames: as long as the icon shows, the ring turns, and it is put back on when the app returns or the
/// view joins a window again (the system drops repeating animations then).
final class TabIconView: UIImageView {
    var icon: UIImage? { didSet { show() } }
    private var spinner: TabIcons.Spinner?
    private var ring: CAShapeLayer?
    private static let turnKey = "turn"

    init() {
        super.init(frame: .zero)
        // The ring's colour resolves against the theme and light/dark.
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [ThemeGenerationTrait.self]) { (view: TabIconView, _) in
            view.colourRing()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(turn), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(turn), name: AppVisibility.didChange, object: nil)
    }

    isolated deinit { NotificationCenter.default.removeObserver(self) }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        colourRing()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        colourRing()
        turn()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let ring, let spinner, let still = image else { return }
        // contentMode .center: the still sits centred in the view.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.position = CGPoint(x: (bounds.width - still.size.width) / 2 + spinner.centre.x,
                                y: (bounds.height - still.size.height) / 2 + spinner.centre.y)
        CATransaction.commit()
    }

    private func show() {
        spinner = TabIcons.spinner(of: icon)
        guard let spinner else {
            ring?.removeFromSuperlayer()
            ring = nil
            image = icon?.withRenderingMode(.alwaysTemplate)
            return
        }
        image = spinner.still
        let ring = self.ring ?? CAShapeLayer()
        ring.fillColor = nil
        ring.lineCap = .round
        ring.lineWidth = spinner.line
        ring.path = spinner.arc(at: 0, around: .zero)
        ring.bounds = .zero
        if ring.superlayer == nil { layer.addSublayer(ring) }
        self.ring = ring
        colourRing()
        setNeedsLayout()
        turn()
    }

    private func colourRing() {
        ring?.strokeColor = tintColor.resolvedColor(with: traitCollection).cgColor
    }

    @objc private func turn() {
        guard let ring else { return }
        guard window != nil, !InkBotMotion.reduced, AppVisibility.shared.isVisible else {
            ring.removeAnimation(forKey: Self.turnKey)
            return
        }
        guard ring.animation(forKey: Self.turnKey) == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = 2 * CGFloat.pi
        turn.duration = 1
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        turn.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 30)
        ring.add(turn, forKey: Self.turnKey)
    }
}
