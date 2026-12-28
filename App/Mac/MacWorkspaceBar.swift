#if targetEnvironment(macCatalyst)
import UIKit

/// Owns the window's navigation history and keyboard switching. In narrow windows the
/// system buttons need a separate band. Only then do we draw a control to reopen navigation.
@MainActor
final class MacWorkspaceBar: UIView {

    enum Destination: Hashable {
        case place(tag: Int)
        case bot(id: String, accountId: String? = nil)
        case session(profile: String, id: String, accountId: String? = nil)
    }

    private weak var split: RootSplitController?
    private weak var tabs: MainTabController?

    private let reveal = UIButton(type: .system)
    private var needsInitialPrune = false
    private var pinnedTabIds: Set<String> = []
    private var tabUseOrder: [String: Int] = [:]
    private var useClock: Int = 0

    // History state
    private var history: [Destination] = []
    private var historyIndex: Int = -1
    private var navigatingHistory = false

    // Persistent workspace tabs (browser-style: stay until explicitly closed, appended on the right, saved per gateway)
    private var tabList = WorkspaceTabList()
    private var loadedGatewayId: String?
    private var seededForDemo = false
    /// Prevents a tab currently being closed from getting re-recorded while the detail pane transitions.
    private var closingTabId: String?

    private var allGatewaysToken: NSObjectProtocol?
    private var poolToken: UUID?

    init(split: RootSplitController, tabs: MainTabController) {
        self.split = split
        self.tabs = tabs
        super.init(frame: .zero)
        accessibilityIdentifier = "mac-workspace-bar"
        backgroundColor = .clear
        isOpaque = false

        reveal.setImage(InkGlyph.barImage("sidebar.leading"), for: .normal)
        reveal.tintColor = InkBotPalette.label
        reveal.accessibilityIdentifier = "pane.navigationToggle"
        reveal.addAction(UIAction { [weak self] _ in self?.split?.toggleInkBotNavigation() }, for: .touchUpInside)
        addSubview(reveal)
        allGatewaysToken = NotificationCenter.default.addObserver(forName: AllGatewaysMode.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadForModeChange() }
        }
        if let appModel = tabs.services as? AppModel {
            poolToken = appModel.gatewayPool.observe { [weak self] in
                self?.sync()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.height > 0 else { return }
        let side = min(bounds.height, dp(38))
        let center = MacGlassShell.chromeMidY(in: self, height: bounds.height)
        reveal.frame = CGRect(x: MacSpacing.md, y: center - side / 2, width: side, height: side)
    }

    func syncPaneButtons() {
        guard let split, !isHidden else { return }
        let visible = split.inkBotNavigationVisible
        let title = visible ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar")
        guard reveal.accessibilityLabel != title else { return }
        reveal.accessibilityLabel = title
        reveal.toolTip = KeyCommands.tooltip(title, for: KeyCommands.toggleSidebar)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        if let allGatewaysToken { NotificationCenter.default.removeObserver(allGatewaysToken) }
        if let poolToken, let appModel = tabs?.services as? AppModel {
            appModel.gatewayPool.stopObserving(poolToken)
        }
    }

    private func pinnedStorageKey(for gatewayId: String?) -> String {
        let suffix = (gatewayId?.isEmpty == false) ? gatewayId! : "default"
        return "InkBotMacWorkspacePinnedTabs.\(suffix)"
    }

    private func loadPinnedTabs() {
        guard !isDemoMode else {
            pinnedTabIds = []
            return
        }
        let saved = UserDefaults.standard.stringArray(forKey: pinnedStorageKey(for: currentGatewayId)) ?? []
        let validIds = Set(tabList.tabs.map(\.tabId))
        pinnedTabIds = Set(saved).intersection(validIds)
    }

    private func persistPinnedTabs() {
        guard !isDemoMode else { return }
        UserDefaults.standard.set(Array(pinnedTabIds).sorted(), forKey: pinnedStorageKey(for: currentGatewayId))
    }

    private func togglePin(tabId id: String) {
        if pinnedTabIds.contains(id) {
            pinnedTabIds.remove(id)
        } else {
            pinnedTabIds.insert(id)
        }
        touchTab(id)
        persistPinnedTabs()
    }

    private func touchTab(_ id: String) {
        useClock += 1
        tabUseOrder[id] = useClock
    }


    private static let recentLimit = 10

    /// Limits the recent menu by retiring the least-recently-used
    /// unpinned tabs first. Active, pinned, and currently working tabs are never auto-evicted. Never called on resize.
    @discardableResult
    private func pruneIdleTabsIfNeeded(lookup: TabLookup, cap overrideCap: Int? = nil) -> Bool {
        let cap = overrideCap ?? Self.recentLimit
        let activeId = currentDestination().flatMap(tabId(for:))
        let unpinned = tabList.tabs.filter { !pinnedTabIds.contains($0.tabId) }
        guard unpinned.count > cap else { return false }

        let excess = unpinned.count - cap
        let evictable = unpinned.filter { rec in
            if rec.tabId == activeId { return false }
            switch rec.kind {
            case .session:
                if let s = lookup.sessionsById[rec.id], s.isRunning || s.status == .working { return false }
            case .bot:
                if let b = lookup.bot(for: rec), b.isWorking { return false }
            }
            return true
        }
        guard !evictable.isEmpty else { return false }
        let orderedForEviction = evictable.sorted { a, b in
            (tabUseOrder[a.tabId] ?? 0) < (tabUseOrder[b.tabId] ?? 0)
        }
        var changed = false
        for rec in orderedForEviction.prefix(excess) {
            let res = tabList.close(tabId: rec.tabId, activeTabId: nil)
            if res.removed {
                tabUseOrder.removeValue(forKey: rec.tabId)
                changed = true
            }
        }
        return changed
    }

    private func closeInactiveTabs() {
        guard let tabs else { return }
        let lookup = buildTabLookup(tabs: tabs)
        let activeId = currentDestination().flatMap(tabId(for:))
        var changed = false
        for rec in tabList.tabs {
            if rec.tabId == activeId || pinnedTabIds.contains(rec.tabId) { continue }
            let busy: Bool = {
                switch rec.kind {
                case .session:
                    guard let s = lookup.sessionsById[rec.id] else { return false }
                    return s.isRunning || s.status == .working
                case .bot:
                    return lookup.bot(for: rec)?.isWorking == true
                }
            }()
            if busy { continue }
            if tabList.close(tabId: rec.tabId, activeTabId: nil).removed {
                tabUseOrder.removeValue(forKey: rec.tabId)
                changed = true
            }
        }
        guard changed else { return }
        persistTabs()
    }


    /// Build on demand so that account and running state are fresh when the menu opens.
    func workspaceMenu() -> UIMenu? {
        guard tabs != nil else { return nil }
        return UIMenu(title: String(localized: "All Tabs"), image: UIImage(systemName: "square.on.square"), children: [
            UIDeferredMenuElement.uncached { [weak self] done in
                done(self?.workspaceItems() ?? [])
            }
        ])
    }

    private func workspaceItems() -> [UIMenuElement] {
        guard let tabs, let split else { return [] }
        let current = currentDestination()
        let lookup = buildTabLookup(tabs: tabs)
        var commands: [UIMenuElement] = []
        if canGoBack {
            commands.append(UIAction(title: String(localized: "Back"), image: UIImage(systemName: "chevron.left")) { [weak self] _ in self?.goBack() })
        }
        if canGoForward {
            commands.append(UIAction(title: String(localized: "Forward"), image: UIImage(systemName: "chevron.right")) { [weak self] _ in self?.goForward() })
        }
        if split.canToggleList {
            commands.append(UIAction(title: split.inkBotFocused ? String(localized: "Show List") : String(localized: "Hide List"),
                                     image: UIImage(systemName: split.inkBotFocused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")) { [weak split] _ in
                split?.toggleInkBotFocus()
            })
        }
        commands.append(UIAction(title: String(localized: "Search or jump to…"), image: UIImage(systemName: "magnifyingglass")) { _ in
            UIApplication.shared.sendAction(KeyCommands.openQuickly, to: UIApplication.shared.delegate, from: nil, for: nil)
        })
        var sections = [UIMenuElement]()
        sections.append(UIMenu(options: .displayInline, children: commands))
        let entries = tabList.tabs.map { rec -> UIAction in
            let dest = destination(for: rec)
            let primary = rec.accountId == nil || rec.accountId == currentGatewayId
            let session = primary && rec.kind == .session ? lookup.sessionsById[rec.id] : nil
            let bot = rec.kind == .bot ? lookup.bot(for: rec) : nil
            let busy = session?.isRunning == true || session?.status == .working || bot?.isWorking == true
            let icon = busy ? "circle.dotted" : pinnedTabIds.contains(rec.tabId) ? "pin" : (rec.kind == .bot ? "cpu" : "bubble.left")
            let action = UIAction(title: rec.title, image: UIImage(systemName: icon), state: current == dest ? .on : .off) { [weak self] _ in
                self?.activate(dest)
            }
            if isUnifiedWorkspaceTabs { action.subtitle = gatewayTitle(for: rec.accountId) }
            return action
        }
        if !entries.isEmpty { sections.append(UIMenu(options: .displayInline, children: entries)) }
        if let current, let id = tabId(for: current), tabList.tabs.contains(where: { $0.tabId == id }) {
            let pinned = pinnedTabIds.contains(id)
            sections.append(UIAction(title: pinned ? String(localized: "Unpin Tab") : String(localized: "Pin Tab"),
                                     image: UIImage(systemName: pinned ? "pin.slash" : "pin")) { [weak self] _ in self?.togglePin(tabId: id) })
        }
        if !tabList.tabs.isEmpty {
            var actions: [UIAction] = []
            if tabList.tabs.count > 1 {
                actions.append(UIAction(title: String(localized: "Close Inactive Tabs"), image: UIImage(systemName: "sparkles")) { [weak self] _ in
                    self?.closeInactiveTabs()
                })
            }
            actions.append(UIAction(title: String(localized: "Close All Tabs"), image: UIImage(systemName: "xmark.circle"), attributes: .destructive) { [weak self] _ in
                self?.closeAllTabs()
            })
            sections.append(UIMenu(title: "", options: .displayInline, children: actions))
        }
        return sections
    }

    private var isDemoMode: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-InkBotDemoLists")
        #else
        false
        #endif
    }

    private var currentGatewayId: String? { tabs?.services.account?.id }
    private var appModel: AppModel? { tabs?.services as? AppModel }
    private var isUnifiedWorkspaceTabs: Bool { appModel?.isAllGatewaysActive == true }

    private func gatewayTitle(for accountId: String?) -> String? {
        guard let accountId, !accountId.isEmpty, let appModel else { return nil }
        if let row = appModel.settingsHub.accounts.first(where: { $0.id == accountId }) {
            return row.title
        }
        if let acc = appModel.signIn.store.accounts.first(where: { $0.id == accountId }) {
            return GatewayNaming.title(url: acc.baseURL, label: acc.label)
        }
        return nil
    }

    /// Called when the user toggles All Gateways Together on or off.
    private func reloadForModeChange() {
        loadedGatewayId = nil
        closingTabId = nil
        tabList = WorkspaceTabList()
        sync()
    }

    /// Called when the user switches gateways (`RootSplitController.tabsRebuilt()`).
    func reloadForGateway() {
        closingTabId = nil
        if isUnifiedWorkspaceTabs {
            // [all-gateways] Keep the shared cross-gateway tab strip & back/forward history intact.
            sync()
            return
        }
        history.removeAll()
        historyIndex = -1
        loadedGatewayId = nil
        seededForDemo = false
        pinnedTabIds = []
        tabUseOrder = [:]
        tabList = WorkspaceTabList()
        sync()
    }

    /// Keeps `tabList.tabs` in exact visual group order: Pinned Bots (`.bot`) first, then Sessions (`.session`).
    @discardableResult
    private func normalizeTabOrder() -> Bool {
        let grouped = (tabList.tabs.filter { $0.kind == .bot } + tabList.tabs.filter { $0.kind == .session }).map(\.tabId)
        return tabList.reorder(tabIds: grouped)
    }

    func sync() {
        guard split != nil, let tabs else { return }
        loadPersistedTabsIfNeeded()
        syncPaneButtons()
        seedDemoTabsIfNeeded()
        let lookup = buildTabLookup(tabs: tabs)
        recordCurrentDestinationIfNeeded(lookup: lookup)
        if needsInitialPrune {
            needsInitialPrune = false
            if pruneIdleTabsIfNeeded(lookup: lookup, cap: Self.recentLimit) {
                persistTabs()
            }
        }
    }

    private struct TabLookup {
        let sessionsById: [String: SessionSummary]
        let botsById: [String: Bot]
        let botsByScopedKey: [ScopedBotKey: Bot]

        func bot(for record: WorkspaceTabRecord) -> Bot? {
            if let account = record.accountId {
                return botsByScopedKey[ScopedBotKey(accountId: account, profile: record.id)]
            }
            return botsById[record.id]
        }
    }

    private func buildTabLookup(tabs: MainTabController) -> TabLookup {
        let openTabs = tabList.tabs
        guard !openTabs.isEmpty else {
            return TabLookup(sessionsById: [:], botsById: [:], botsByScopedKey: [:])
        }
        var needSessionIds: Set<String> = []
        var needBotIds: Set<String> = []
        var needSecondaryAccountIds: Set<String> = []
        for t in openTabs {
            switch t.kind {
            case .session: needSessionIds.insert(t.id)
            case .bot:
                needBotIds.insert(t.id)
                if let accountId = t.accountId, accountId != currentGatewayId {
                    needSecondaryAccountIds.insert(accountId)
                }
            }
        }
        var sessionsById: [String: SessionSummary] = [:]
        if !needSessionIds.isEmpty {
            sessionsById.reserveCapacity(needSessionIds.count)
            for s in tabs.services.sessions where needSessionIds.contains(s.id) && sessionsById[s.id] == nil {
                sessionsById[s.id] = s
                if sessionsById.count == needSessionIds.count { break }
            }
        }
        var botsById: [String: Bot] = [:]
        var botsByScopedKey: [ScopedBotKey: Bot] = [:]
        if !needBotIds.isEmpty {
            botsById.reserveCapacity(needBotIds.count)
            let primaryId = currentGatewayId
            for b in tabs.services.bots where needBotIds.contains(b.id) {
                if botsById[b.id] == nil { botsById[b.id] = b }
                if let primaryId {
                    botsByScopedKey[ScopedBotKey(accountId: primaryId, profile: b.id)] = b
                }
            }
            if let appModel, !needSecondaryAccountIds.isEmpty {
                for accountId in needSecondaryAccountIds {
                    guard let ctx = appModel.gatewayPool.context(for: accountId) else { continue }
                    for b in ctx.bots where needBotIds.contains(b.id) {
                        botsByScopedKey[ScopedBotKey(accountId: accountId, profile: b.id)] = b
                    }
                }
            }
        }
        return TabLookup(sessionsById: sessionsById, botsById: botsById, botsByScopedKey: botsByScopedKey)
    }

    private func loadPersistedTabsIfNeeded() {
        let unified = isUnifiedWorkspaceTabs
        let key = unified ? WorkspaceTabList.unifiedStorageKey : WorkspaceTabList.storageKey(for: currentGatewayId)
        guard loadedGatewayId != key else { return }
        loadedGatewayId = key
        if isDemoMode {
            tabList = WorkspaceTabList()
        } else if unified {
            var loaded = WorkspaceTabList.loadUnified()
            if let appModel {
                let validIds = Set(appModel.signIn.store.accounts.map(\.id))
                if loaded.prune(keepingAccounts: validIds) { loaded.saveUnified() }
            }
            tabList = loaded
        } else {
            tabList = WorkspaceTabList.load(gatewayId: currentGatewayId)
            _ = normalizeTabOrder()
        }
        loadPinnedTabs()
        tabUseOrder = [:]
        for rec in tabList.tabs { touchTab(rec.tabId) }
        needsInitialPrune = !isDemoMode && tabList.tabs.count > Self.recentLimit
    }

    private func persistTabs() {
        guard !isDemoMode else { return }
        if isUnifiedWorkspaceTabs {
            tabList.saveUnified()
        } else {
            tabList.save(gatewayId: currentGatewayId)
        }
    }

    /// Live runs never auto-seed: only sessions & bots explicitly opened by the user appear on the bar.
    private func seedDemoTabsIfNeeded() {
        guard isDemoMode, !seededForDemo, let tabs else { return }
        let sessions = tabs.services.sessions.filter {
            !$0.archived && $0.source != "cron" && $0.source != "tool" && SessionList.isVisible($0)
        }
        guard !sessions.isEmpty else { return }
        seededForDemo = true
        let sorted = sessions.sorted { a, b in
            let ar = a.isRunning ? 0 : (a.unread ? 1 : 2)
            let br = b.isRunning ? 0 : (b.unread ? 1 : 2)
            if ar != br { return ar < br }
            return (a.lastActive ?? .distantPast) > (b.lastActive ?? .distantPast)
        }
        for session in sorted.prefix(4) {
            let rec = WorkspaceTabRecord(kind: .session, profile: session.profile, id: session.id, title: SessionRowView.title(session))
            tabList.open(rec)
            touchTab(rec.tabId)
        }
        _ = normalizeTabOrder()
    }

    private func destination(for record: WorkspaceTabRecord) -> Destination {
        switch record.kind {
        case .session: .session(profile: record.profile, id: record.id, accountId: record.accountId)
        case .bot: .bot(id: record.id, accountId: record.accountId)
        }
    }

    private func tabId(for dest: Destination) -> String? {
        switch dest {
        case .session(let profile, let id, let accountId):
            WorkspaceTabRecord(kind: .session, profile: profile, id: id, title: "", accountId: accountId).tabId
        case .bot(let id, let accountId):
            WorkspaceTabRecord(kind: .bot, profile: id, id: id, title: "", accountId: accountId).tabId
        case .place: nil
        }
    }

    private func currentDestination() -> Destination? {
        guard let split, let tabs else { return nil }
        let scopedAccountId = isUnifiedWorkspaceTabs ? currentGatewayId : nil
        if !split.detailIsEmpty, let first = split.detail.viewControllers.first {
            if let chat = first as? ChatViewController {
                if chat.isUntouchedStartPage { return nil }   // [start-page] no tab until it is a chat (its first message)
                if let live = chat.session as? LiveChatSession {
                    if live.menus.isBotChat { return .bot(id: live.profile, accountId: scopedAccountId) }
                    if let sid = live.storedSessionId ?? live.resolvedStoredId, !sid.isEmpty {
                        return .session(profile: live.profile, id: sid, accountId: scopedAccountId)
                    }
                    return .bot(id: live.profile, accountId: scopedAccountId)
                }
                let title = chat.session.title
                if let s = tabs.services.sessions.first(where: { SessionRowView.title($0) == title || $0.title == title }) {
                    return .session(profile: s.profile, id: s.id, accountId: scopedAccountId)
                }
                if let b = tabs.services.bots.first(where: { $0.name == title }) {
                    return .bot(id: b.id, accountId: scopedAccountId)
                }
            }
            if let title = first.title, !title.isEmpty {
                if let s = tabs.services.sessions.first(where: { SessionRowView.title($0) == title || $0.title == title }) {
                    return .session(profile: s.profile, id: s.id, accountId: scopedAccountId)
                }
                if let b = tabs.services.bots.first(where: { $0.name == title }) {
                    return .bot(id: b.id, accountId: scopedAccountId)
                }
            }
        }
        if let tag = tabs.selectedViewController?.tabBarItem.tag {
            return .place(tag: tag)
        }
        return nil
    }

    private func recordCurrentDestinationIfNeeded(lookup: TabLookup? = nil) {
        guard let dest = currentDestination(), let tabs else { return }
        let lookup = lookup ?? buildTabLookup(tabs: tabs)
        var changed = false

        let currentTabId = tabId(for: dest)
        if currentTabId != closingTabId {
            closingTabId = nil
            var candidate: WorkspaceTabRecord?
            switch dest {
            case .session(let profile, let id, let accountId):
                let summary = tabs.services.sessions.first { $0.id == id }
                let chatTitle = (split?.detail.viewControllers.first as? ChatViewController)?.navigationItem.title
                let title = summary.map(SessionRowView.title) ?? chatTitle ?? String(localized: "Chat")
                candidate = WorkspaceTabRecord(kind: .session, profile: profile, id: id, title: title, accountId: accountId)
            case .bot(let id, let accountId):
                if let bot = tabs.services.bots.first(where: { $0.id == id }) {
                    candidate = WorkspaceTabRecord(kind: .bot, profile: id, id: id, title: bot.name, accountId: accountId)
                }
            case .place:
                break
            }
            if let record = candidate {
                let alreadyOpen = tabList.tabs.contains { $0.tabId == record.tabId }
                if tabList.open(record) { changed = true }
                touchTab(record.tabId)
                if !alreadyOpen, pruneIdleTabsIfNeeded(lookup: lookup) { changed = true }
            }
            if normalizeTabOrder() { changed = true }
        }

        // Refresh titles for already-open tabs when live session/bot names arrive or are renamed.
        let openTabs = tabList.tabs
        if !openTabs.isEmpty {
            for record in openTabs {
                let isPrimaryRecord = record.accountId == nil || record.accountId == currentGatewayId
                switch record.kind {
                case .session:
                    if isPrimaryRecord, let s = lookup.sessionsById[record.id],
                       tabList.updateTitle(tabId: record.tabId, title: SessionRowView.title(s)) { changed = true }
                case .bot:
                    let resolvedBot: Bot? = if let accountId = record.accountId {
                        lookup.botsByScopedKey[ScopedBotKey(accountId: accountId, profile: record.id)]
                    } else {
                        lookup.botsById[record.id]
                    }
                    if let b = resolvedBot,
                       tabList.updateTitle(tabId: record.tabId, title: b.name) { changed = true }
                }
            }
        }

        if changed { persistTabs() }

        guard !navigatingHistory else { return }
        if historyIndex >= 0, historyIndex < history.count, history[historyIndex] == dest { return }
        if historyIndex + 1 < history.count {
            history.removeSubrange((historyIndex + 1)...)
        }
        history.append(dest)
        if history.count > 40 { history.removeFirst() }
        historyIndex = history.count - 1
    }

    private func activate(_ destination: Destination) {
        guard let split else { return }
        if split.isShowingMacSettings { split.closeMacSettings(animated: false) }
        let targetAccountId: String? = switch destination {
        case .place: nil
        case .bot(_, let accountId), .session(_, _, let accountId): accountId
        }
        if let targetAccountId, !targetAccountId.isEmpty, targetAccountId != currentGatewayId, let appModel {
            appModel.focusGatewayForUnifiedOpen(accountId: targetAccountId, from: split) { [weak self] in
                self?.activateFocused(destination)
            }
            return
        }
        activateFocused(destination)
    }

    private func activateFocused(_ destination: Destination) {
        guard let split, let tabs else { return }
        switch destination {
        case .place(let tag):
            if let controller = tabs.placedTab(tagged: tag) {
                split.switchPlace(to: controller) { tabs.pick(controller) }
                if !split.detailIsEmpty { split.closeDetail(animated: true) }
            }
        case .bot(let id, _):
            // [tab-steady] The bot's own chat opens in the right pane beside whatever the left shows, as a chat's
            // tab does: the Bots list's open put Bots on show behind the sidebar's back (the Sessions list went, and
            // Sessions stayed marked beside the bot).
            // Sessions' open takes any chat's model, and in two panes its push lands in the right pane.
            if split.isDouble, let bot = tabs.services.bots.first(where: { $0.id == id }) {
                tabs.sessionsViewController.openChat(model: tabs.services.chat(for: bot), agentEntry: true)
            } else {
                tabs.botsViewController.open(id)
            }
        case .session(let profile, let id, let accountId):
            let recordId = WorkspaceTabRecord(kind: .session, profile: profile, id: id, title: "", accountId: accountId).tabId
            let session = tabs.services.sessions.first(where: { $0.id == id }) ?? {
                let savedTitle = tabList.tabs.first(where: { $0.tabId == recordId })?.title ?? "Chat"
                return SessionSummary(id: id, profile: profile, title: savedTitle, preview: nil, lastActive: nil,
                                      source: "desktop", unread: false, isRunning: false)
            }()
            // [tab-steady] Owner 2026-11-28 ("different stuff popping up when moving between sessions"): a chat's tab
            // went to the Sessions page first, so its list slid in, the sidebar's mark moved to Sessions, and the
            // bot's tab took them away again. A tab only changes the chat now: it opens in the right pane beside
            // whatever the left shows (as a list's row and the chat strip already do), and nothing else moves.
            if !split.isDouble, let sessionsTab = tabs.controller(for: .sessions), tabs.selectedViewController !== sessionsTab {
                split.switchPlace(to: sessionsTab) { tabs.pick(sessionsTab) }
            }
            tabs.sessionsViewController.openChat(session)
        }
        sync()
    }


    var canCycleTabs: Bool { cycleTarget(step: 1) != nil }

    private func cycleTarget(step: Int) -> Destination? {
        let records = tabList.tabs
        let active = currentDestination().flatMap(tabId(for:))
        let index = records.firstIndex { $0.tabId == active }
        return WorkspaceTabList.cycledIndex(count: records.count, active: index, step: step)
            .map { destination(for: records[$0]) }
    }

    /// The next (`step` 1) or previous (-1) tab of the row, wrapping round at either end. False when it has no other.
    @discardableResult
    func cycleTabs(step: Int) -> Bool {
        guard let target = cycleTarget(step: step) else { return false }
        activate(target)
        return true
    }

    /// Closes the currently active workspace tab (wired to ⌘W). Returns true if a workspace tab was closed.
    @discardableResult
    func closeActiveTab() -> Bool {
        guard let dest = currentDestination(), let id = tabId(for: dest),
              tabList.tabs.contains(where: { $0.tabId == id }) else {
            return false
        }
        closeTab(id: id)
        return true
    }

    /// Returns the tab id that must be suppressed in `recordCurrentDestinationIfNeeded()` during an async detail-pane
    /// transition after closing tab(s): only set when `activeId` itself was removed (never when closing an inactive tab).
    nonisolated static func closingGuardId(removedIds: Set<String>, activeId: String?) -> String? {
        guard let activeId, removedIds.contains(activeId) else { return nil }
        return activeId
    }

    private func closeTab(id: String) {
        let activeId = currentDestination().flatMap(tabId(for:))
        let result = tabList.close(tabId: id, activeTabId: activeId)
        guard result.removed else { return }
        if pinnedTabIds.remove(id) != nil { persistPinnedTabs() }
        tabUseOrder.removeValue(forKey: id)
        persistTabs()
        if let guardId = Self.closingGuardId(removedIds: [id], activeId: activeId) {
            closingTabId = guardId
            if let next = result.nextActive {
                activate(destination(for: next))
                return
            }
            split?.closeDetail(animated: true)
        }
    }

    private func closeAllTabs() {
        let activeId = currentDestination().flatMap(tabId(for:))
        let beforeIds = Set(tabList.tabs.map(\.tabId))
        guard tabList.closeAll() else { return }
        if !pinnedTabIds.isEmpty { pinnedTabIds.removeAll(); persistPinnedTabs() }
        tabUseOrder.removeAll()
        persistTabs()
        if let guardId = Self.closingGuardId(removedIds: beforeIds, activeId: activeId) {
            closingTabId = guardId
            split?.closeDetail(animated: true)
        }
    }

    // MARK: - Actions

    var canGoBack: Bool { (split?.isShowingMacSettings == true) || historyIndex > 0 }
    var canGoForward: Bool { split?.isShowingMacSettings != true && historyIndex >= 0 && historyIndex + 1 < history.count }

    func goBack() {
        if let settings = split?.macSettings {
            settings.backOrClose()
            return
        }
        guard historyIndex > 0 else { return }
        historyIndex -= 1
        navigatingHistory = true
        activate(history[historyIndex])
        navigatingHistory = false
    }

    func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        navigatingHistory = true
        activate(history[historyIndex])
        navigatingHistory = false
    }


}
#endif
