// The magnifier in More's navigation bar opens the same folding search as Bots and Sessions.
// Clearing search brings More back. Opening a result keeps the query so Back restores the results.
// Return opens the first result.

import UIKit

@MainActor
final class MoreSearchUI: NSObject, UISearchResultsUpdating, UISearchBarDelegate, UICollectionViewDelegate {
    private weak var host: UIViewController?
    private weak var globalTabs: MainTabController?
    private let sections: () -> [MoreSection]
    private(set) var capsule: PageBarCapsule?
    private(set) var globalSearchBar: UISearchBar?
    private weak var menu: UICollectionView?
    private var list: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, String>!
    private var groups: [MoreSearch.Group] = []
    private var rows: [String: MoreRow] = [:]          // the More rows on show, by id
    private let worker = PaletteWorker()
    private var pending: Task<Void, Never>?
    private var flight = MoreSearch.Flight()
    private var revision: MoreSearchUI.Revision?
    private var allSessions = false
    private var query = ""
    private var queryTerms: [String] = []
    private static let showAll = "sessions/__show-all"

    init(host: UIViewController, menu: UICollectionView?, globalTabs: MainTabController? = nil,
         sections: @escaping () -> [MoreSection]) {
        self.host = host
        self.globalTabs = UIDevice.current.userInterfaceIdiom == .phone ? globalTabs : nil
        self.sections = sections
        super.init()
        if MoreLauncher.phone { self.menu = menu }
        if self.globalTabs != nil {
            // A dedicated phone search page is already open when it enters the
            // screen. Presenting a second controller would animate the bar twice.
            let bar = UISearchBar()
            bar.placeholder = String(localized: "Search Everywhere")
            bar.searchTextField.accessibilityLabel = bar.placeholder
            bar.searchTextField.accessibilityIdentifier = "more.search.field"
            bar.searchBarStyle = .minimal
            bar.delegate = self
            globalSearchBar = bar
        } else {
            let capsule = PageBarCapsule.search(on: host, page: "more", placeholder: MoreSearch.fieldPlaceholder, updater: self)
            capsule.searchItem?.accessibilityLabel = MoreSearch.placeholder
            capsule.searchController?.searchBar.searchTextField.accessibilityLabel = MoreSearch.placeholder
            self.capsule = capsule
            host.navigationItem.rightBarButtonItems = [capsule.searchItem].compactMap { $0 } + (host.navigationItem.rightBarButtonItems ?? [])
        }
        let bar = globalSearchBar ?? capsule?.searchController?.searchBar
        bar?.autocapitalizationType = .none
        bar?.autocorrectionType = .no
        bar?.returnKeyType = .go
        build(in: host.view)
    }

    /// The page shows again: a typed query unfolds the field with its results.
    func restore() { capsule?.restoreIfTyped() }

    func openSearch() { capsule?.openSearch() }

    func refreshIfNeeded() {
        guard MoreLauncher.phone, !query.isEmpty else { return }
        refresh()
    }

    static func emphasized(_ words: String, terms: [String], font: UIFont, weight: UIFont.Weight) -> NSAttributedString {
        let result = NSMutableAttributedString(string: words, attributes: [.font: font])
        let ns = words as NSString
        let emphasis = font.pagesWeight(weight)
        for term in terms {
            var start = 0
            while start < ns.length {
                let range = ns.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                     range: NSRange(location: start, length: ns.length - start))
                guard range.location != NSNotFound, range.length > 0 else { break }
                result.addAttribute(.font, value: emphasis, range: range)
                start = NSMaxRange(range)
            }
        }
        return result
    }

    // MARK: The results list

    private func build(in view: UIView) {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        config.backgroundColor = InkBotPalette.groupedPage
        // [mac] Each group keeps the scroller's lane (`ScrollBarLane.keep`).
        let layout = UICollectionViewCompositionalLayout { _, environment in
            ScrollBarLane.keep(NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment))
        }
        list = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        list.translatesAutoresizingMaskIntoConstraints = false
        list.backgroundColor = InkBotPalette.groupedPage
        list.delegate = self
        list.keyboardDismissMode = .onDrag
        list.accessibilityIdentifier = "more.results"
        list.isHidden = true
        view.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: view.topAnchor), list.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: view.trailingAnchor), list.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self else { return }
            if id == Self.showAll {
                var content = UIListContentConfiguration.cell().inkBotScaled()
                content.text = self.groups.first { $0.kind == .sessions }?.showAll
                content.textProperties.color = InkBotPalette.tint
                content.textProperties.font = InkBotFont.preferred(.body)
                cell.contentConfiguration = content
                cell.accessories = []
                cell.accessibilityIdentifier = "more.results.show-all"
                return
            }
            guard let (kind, item) = self.item(id) else { return }
            let isAX = cell.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            // Pages share a single line. Files and scheduled jobs have their own subtitle.
            let oneLineValue = kind == .goTo && item.destination == nil && !isAX
            var content = oneLineValue
                ? UIListContentConfiguration.valueCell().inkBotScaled()
                : UIListContentConfiguration.subtitleCell().inkBotScaled()
            let mobile = !DeviceWord.isMac && !Theme.isDesktop
            let compact = mobile && InkBotListStyle.compact && !isAX
            let titleFont = InkBotFont.preferred(compact ? .subheadline : .body)
            content.attributedText = Self.emphasized(item.title, terms: self.queryTerms, font: titleFont, weight: .medium)
            content.textProperties.color = InkBotPalette.label
            content.textProperties.numberOfLines = isAX ? 0 : (mobile && !oneLineValue ? 2 : 1)
            if !item.detail.isEmpty {
                let detailFont = oneLineValue ? titleFont : InkBotFont.preferred(mobile && !compact ? .subheadline : .footnote)
                content.secondaryAttributedText = Self.emphasized(item.detail, terms: self.queryTerms, font: detailFont, weight: .medium)
            }
            content.secondaryTextProperties.color = InkBotPalette.label2
            content.secondaryTextProperties.numberOfLines = isAX ? 0 : 1
            if !oneLineValue { content.textToSecondaryTextVerticalPadding = mobile ? InkBotListStyle.textGap : 2 }
            content.image = self.tile(kind, item)
            content.imageProperties.maximumSize = CGSize(width: dp(29), height: dp(29))
            if item.fileName == nil && (kind == .goTo || kind == .settings || kind == .actions) {
                // [paper-icons] As More's own rows in an ink skin: the glyph alone in the theme's text.
                content.image = MoreViewController.glyph(self.row(kind, item), configuration: UIImage.SymbolConfiguration(pointSize: MacIdiom.half(18), weight: .regular))
                content.imageProperties.reservedLayoutSize = CGSize(width: dp(29), height: dp(29))
                content.imageProperties.tintColor = InkBotPalette.label
            }
            if mobile {
                let slot = InkBotListStyle.slot
                content.imageProperties.reservedLayoutSize = CGSize(width: slot, height: slot)
            }
            content.imageToTextPadding = mobile ? InkBotListStyle.gap : dp(14)
            let pad = oneLineValue ? MoreMetrics.rowPad : (mobile ? InkBotListStyle.verticalInset : dp(12))
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: pad, leading: content.directionalLayoutMargins.leading,
                                                                       bottom: pad, trailing: content.directionalLayoutMargins.trailing)
            cell.contentConfiguration = content
            cell.accessories = kind == .actions ? [] : [.inkBotDisclosure()]   // [mac] Stress test 2026-10-28 #51 (round 6): the quiet Mac chevron
            cell.accessibilityIdentifier = "more.result.\(kind.rawValue).\(item.id)"
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader) { [weak self] header, _, path in
            header.contentConfiguration = InkBotSectionHeaderStyle.content(   // [design-study step 2] the one section header
                self.flatMap { path.section < $0.groups.count ? $0.groups[path.section].kind.title : nil })
            header.accessibilityIdentifier = self.flatMap { path.section < $0.groups.count ? "more.results.\($0.groups[path.section].kind.rawValue)" : nil }
        }
        dataSource = UICollectionViewDiffableDataSource<String, String>(collectionView: list) { cv, path, id in
            cv.dequeueConfiguredReusableCell(using: cell, for: path, item: id)
        }
        dataSource.supplementaryViewProvider = { cv, _, path in cv.dequeueConfiguredReusableSupplementary(using: header, for: path) }
    }

    private func item(_ id: String) -> (MoreSearch.Kind, MoreSearch.Item)? {
        let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, let kind = MoreSearch.Kind(rawValue: parts[0]),
              let item = groups.first(where: { $0.kind == kind })?.rows.first(where: { $0.id == parts[1] }) else { return nil }
        return (kind, item)
    }

    func tile(_ kind: MoreSearch.Kind, _ item: MoreSearch.Item) -> UIImage {
        if let file = Self.fileImage(item) { return file }
        return MoreViewController.tile(row(kind, item))
    }

    static func fileImage(_ item: MoreSearch.Item) -> UIImage? {
        guard let name = item.fileName else { return nil }
        return MediaKinds.icon(MediaKinds.kind(ofName: name), fileName: name)
    }

    /// The result as a More row: a page's own row, else its kind's tile and symbol.
    private func row(_ kind: MoreSearch.Kind, _ item: MoreSearch.Item) -> MoreRow {
        if kind == .goTo, item.destination == nil, let row = rows[item.id] { return row }
        let colour: UIColor
        let symbol: String
        switch kind {
        case .goTo: colour = .systemBlue; symbol = item.symbol ?? "arrow.right"
        case .bots: colour = .systemIndigo; symbol = "person.crop.circle"
        case .sessions: colour = .systemTeal; symbol = "bubble.left.and.bubble.right"
        case .settings: colour = .systemGray; symbol = "gearshape"
        case .actions: colour = .systemOrange; symbol = item.symbol ?? "bolt"
        case .commands: colour = .systemGray; symbol = item.symbol ?? "command"   // [one-table]
        }
        return MoreRow(id: item.id, title: item.title, symbol: symbol, image: nil, tile: colour, make: { nil })
    }

    #if targetEnvironment(macCatalyst)
    /// [mac] Mac polish #63 (Oct 31 Low 26): Open Quickly's picture for a result. A chat wears its bot's face and a bot
    /// its own, in both looks (every chat had one teal tile, every bot one indigo tile); in the Desktop Look a page, tab,
    /// setting or action is the look's outline glyph, as More and the sidebar draw them (`macGlyph`), not a bright
    /// tile. `glyph`: a template for the cell to tint.
    func quickPicture(_ kind: MoreSearch.Kind, _ item: MoreSearch.Item, side: CGFloat, traits: UITraitCollection) -> (image: UIImage?, glyph: Bool) {
        switch kind {
        case .bots, .sessions:
            // A chat's id is "profile|session"; a cross-gateway bot carries `item.profile` + `item.accountId`.
            let profile: String
            if kind == .bots {
                profile = item.profile ?? ScopedBotKey(wireKey: item.id)?.profile ?? item.id
            } else {
                profile = String(item.id.prefix { $0 != "|" })
            }
            let id = profile.isEmpty ? "default" : profile
            let accountId = item.accountId
            let head: JSONValue?
            if let accountId, let appModel = MorePages.context?.services as? AppModel,
               accountId != appModel.account?.id,
               let ctx = appModel.gatewayPool.context(for: accountId) {
                head = ctx.bots.first { $0.id == id }?.head
            } else {
                head = MorePages.context?.bots.first { $0.id == id }?.head
            }
            return (BotFaces.shared.faceImage(profile: id, raw: head, side: side, scale: traits.displayScale,
                                              dark: traits.userInterfaceStyle == .dark, shape: .appIcon,
                                              accountId: accountId), false)
        case .goTo, .settings, .actions, .commands:
            if let file = Self.fileImage(item) { return (file, false) }
            guard Theme.isDesktop else { return (tile(kind, item), false) }
            return (MoreViewController.macGlyph(row(kind, item)), true)
        }
    }
    #endif

    // MARK: Searching

    func updateSearchResults(for searchController: UISearchController) {
        capsule?.updateSearchState()
        returnKey(searchController.searchBar)
        updateQuery(searchController.searchBar.text ?? "")
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { updateQuery(searchText) }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { openFirst() }

    func updateQuery(_ text: String) {
        if text != query { allSessions = false }
        query = text
        refresh()
    }

    /// Return opens the first result. The capsule is the search bar's delegate; the field's own action is free.
    private var wiredReturn = false
    private func returnKey(_ bar: UISearchBar) {
        guard !wiredReturn else { return }
        wiredReturn = true
        bar.searchTextField.addAction(UIAction { [weak self] _ in self?.openFirst() }, for: .primaryActionTriggered)
    }

    private func openFirst() {
        if flight.pending { flight.requestReturn(); return }
        guard let first = MoreSearch.first(groups) else { return }
        open(first.kind, first.item)
    }

    private func refresh() {
        pending?.cancel()
        pending = nil
        flight = MoreSearch.Flight()
        revision = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, MorePages.context != nil else {
            groups = []
            list.isHidden = true
            menu?.isHidden = false
            list.backgroundView = nil
            return
        }
        let id = flight.begin()
        pending = results(for: trimmed, allSessions: allSessions) { [weak self] groups, terms, revision in
            guard let self, let submit = self.flight.finish(id, accepted: revision != nil) else { return }
            self.pending = nil
            self.revision = revision
            self.groups = groups
            self.queryTerms = terms
            self.showResults(trimmed)
            if submit { self.openFirst() }
        }
    }

    private func showResults(_ trimmed: String) {
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        for group in groups {
            snapshot.appendSections([group.kind.rawValue])
            snapshot.appendItems(group.rows.map { group.kind.rawValue + "/" + $0.id }, toSection: group.kind.rawValue)
            if group.showAll != nil { snapshot.appendItems([Self.showAll], toSection: group.kind.rawValue) }
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
        list.isHidden = false
        menu?.isHidden = true
        if groups.isEmpty {
            let miss = UIContentUnavailableView(configuration: PageStates.searchMiss(trimmed))
            miss.accessibilityIdentifier = "more.results.miss"
            list.backgroundView = miss
        } else {
            list.backgroundView = nil
        }
    }

    /// Capture values, not live services: a permission change can occur on the same account.
    struct Access: Equatable {
        let account: String
        let services, client: ObjectIdentifier
        let capabilities: GatewayCapabilities
        let readOnly, allGateways: Bool
        let tabs: [String]
    }

    struct Revision: Equatable {
        let access: Access
        let bots, pages, actions: [MoreSearch.Item]
        let settings: [SettingsSearchEntry]
        let sessions: [SessionSummary]
        let recent: Bool
        var workspace = SearchWorkspace()
    }

    static func tabID(_ tab: UIViewController) -> String {
        tab.tabBarItem.accessibilityIdentifier ?? "tab-\(ObjectIdentifier(tab))"
    }

    static var access: Access? {
        guard let context = MorePages.context else { return nil }
        return Access(account: context.account.id, services: ObjectIdentifier(context.services), client: ObjectIdentifier(context.client),
                      capabilities: context.client.capabilities, readOnly: context.readOnly,
                      allGateways: (context.services as? AppModel)?.isAllGatewaysActive == true,
                      tabs: (MainTabController.current?.placedTabs ?? []).map { tabID($0) })
    }

    private func snapshot(recent: Bool) -> Revision? {
        guard let context = MorePages.context else { return nil }
        guard let access = Self.access else { return nil }
        var workspace = SearchWorkspace()
        if let globalTabs {
            guard globalTabs.services === context.services, globalTabs.services.account?.id == access.account else { return nil }
            if !recent, let pages = globalTabs.pages, pages.account?.id == access.account {
                // Read only the stores' existing snapshots. The library filters removed
                // files before publishing artifacts. Neither store is asked to refresh.
                if let store = pages.jobsStore, store.client === context.client {
                    workspace.jobs = store.jobs
                    workspace.casing = store.casing
                }
                if let store = pages.artifactsStore, store.client === context.client {
                    workspace.files = store.artifacts
                }
            }
        }
        let bots: [MoreSearch.Item]
        if !recent, access.allGateways, let appModel = context.services as? AppModel {
            // [all-gateways] Include bots across every saved gateway (pinned + gateway groups), qualified by gateway title
            // and searchable by gateway name or host.
            let unified = appModel.unifiedRoster()
            var items: [MoreSearch.Item] = []
            func appendBot(_ scoped: ScopedBotItem, meta: GatewaySectionMeta?) {
                let bot = scoped.bot
                guard !bot.hidden else { return }
                let gwTitle = meta?.title ?? scoped.gatewayTitle
                let gwHost = meta?.hostAndPort ?? ""
                let duplicatesName = bot.id.localizedCaseInsensitiveCompare(bot.name) == .orderedSame
                let base = bot.id == "default" || duplicatesName
                    ? String(localized: "Bot") : String(localized: "Bot · \(bot.id)")
                let detail = gwTitle.isEmpty ? base : (duplicatesName || bot.id == "default")
                    ? gwTitle : "\(base) · \(gwTitle)"
                items.append(MoreSearch.Item(
                    id: scoped.key.wireKey,
                    title: bot.name,
                    detail: detail,
                    keywords: [bot.id, bot.role ?? "", gwTitle, gwHost],
                    accountId: scoped.accountId,
                    profile: bot.id
                ))
            }
            for scoped in unified.pinnedBots {
                appendBot(scoped, meta: unified.metaByAccountId[scoped.accountId])
            }
            for group in unified.gateways {
                for scoped in group.bots {
                    appendBot(scoped, meta: group.meta)
                }
            }
            bots = items
        } else {
            bots = context.botChoices.map { bot in
                MoreSearch.Item(id: bot.id, title: bot.name, detail: bot.id == "default" || bot.id == bot.name ? String(localized: "Bot") : String(localized: "Bot · \(bot.id)"),
                                keywords: [bot.id, bot.role ?? ""])
            }
        }
        let allowed: (pages: [MoreSearch.Item], settings: [SettingsSearchEntry], actions: [MoreSearch.Item]) =
            recent ? ([], [], []) : authorizedRows(context)
        return Revision(access: access, bots: bots, pages: allowed.pages, actions: allowed.actions, settings: allowed.settings,
                        sessions: context.services.sessions, recent: recent, workspace: workspace)
    }

    func isCurrent(_ revision: Revision) -> Bool { snapshot(recent: revision.recent) == revision }

    func results(for trimmed: String, allSessions: Bool, commands: [MoreSearch.Item] = [],
                 completion: @escaping @MainActor ([MoreSearch.Group], [String], Revision?) -> Void) -> Task<Void, Never> {
        let source = snapshot(recent: trimmed.isEmpty)
        let query = MoreSearch.Query(trimmed)
        return Task { [weak self, worker] in
            guard let source, !Task.isCancelled else { completion([], [], nil); return }
            let result = await worker.search(query, account: source.access.account, pages: source.pages, bots: source.bots,
                                             sessions: source.sessions, settings: source.settings, actions: source.actions,
                                             commands: commands, workspace: source.workspace, expand: allSessions)
            guard !Task.isCancelled, self?.isCurrent(source) == true else { completion([], [], nil); return }
            completion(result, query.terms, source)
        }
    }

    // Recent chats need neither the settings schema nor the visible page/menu factories.
    private func authorizedRows(_ context: MorePages.Context) -> (pages: [MoreSearch.Item], settings: [SettingsSearchEntry], actions: [MoreSearch.Item]) {
        let phoneSearch = globalTabs != nil
        let shown = sections().flatMap { $0.rows() }.filter {
            $0.card == nil && (!phoneSearch || SearchWorkspace.includesPage($0.id))
        }
        rows = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tabs = MainTabController.current?.placedTabs ?? []   // [mac-sidebar] every sidebar place
        // [macpass r4 tools] A place that is a More page (on the Mac every Tool is one) keeps that page's glyph and search
        // words: Open Quickly showed Status, Usage, Star Map… with a plain arrow, and "memory" did not find Star Map.
        let pageRows = Dictionary((MainTabController.current?.pages?.moreSections() ?? []).flatMap { $0.rows() }.map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
        var placedPageIDs: Set<String> = []
        var pages: [MoreSearch.Item] = tabs.compactMap { tab in
            let tag = tab.tabBarItem.accessibilityIdentifier ?? ""
            guard let title = tab.tabBarItem.title, tag != "tab-more" else { return nil }
            let pageID = tag.hasPrefix("tab-page-") ? String(tag.dropFirst("tab-page-".count)) : nil
            if let pageID {
                if phoneSearch && !SearchWorkspace.includesPage(pageID) { return nil }
                placedPageIDs.insert(pageID)
            }
            let symbol = Self.tabSymbols[tag] ?? pageID.flatMap { pageRows[$0]?.symbol }.map(PagesTabs.outlineSymbol)
            var keywords = pageID.map { MorePages.keywords(for: $0) + (MoreSearch.pageKeywords[$0] ?? []) } ?? []
            if tag == "tab-artifacts" { keywords += MorePages.keywords(for: "artifacts") + ["artifacts", "产物"] }
            // On the Mac a place is a sidebar row, not a tab (Mac polish: no iPhone words on the Mac).
            return MoreSearch.Item(id: Self.tabID(tab), title: title, detail: DeviceWord.isMac ? String(localized: "Sidebar") : String(localized: "Tab"),
                                   keywords: keywords, symbol: symbol, tabPageID: pageID)
        }
        if tabs.contains(where: { Self.tabID($0) == "tab-jobs" }), rows["jobs"] == nil {
            pages.append(MoreSearch.Item(id: "jobs", title: String(localized: "Jobs"),
                                         keywords: MorePages.keywords(for: "jobs") + ["scheduled jobs", "定时任务"],
                                         symbol: "calendar.badge.clock"))
        }
        if let root = MainTabController.current, root.canOpenInkBotGoals, rows["goals"] == nil {
            pages.append(MoreSearch.Item(id: "goals", title: String(localized: "Goals"),
                                         keywords: MorePages.keywords(for: "goals"), symbol: "target"))
        }
        // Audit 863 (08d-4): each page's own search words ("telegram" finds Messaging, "memory" Star Map).
        pages += shown.filter { !placedPageIDs.contains($0.id) }.map {
            MoreSearch.Item(id: $0.id, title: $0.title, keywords: MorePages.keywords(for: $0.id))
        }
        let hasKanban = MainTabController.current?.canOpenInkBotBoard == true
        let facts = MoreSearch.ActionFacts(writable: !context.readOnly, kanban: hasKanban,
                                           // [macpass r4 tools] On the Mac Status & Maintenance is a sidebar Tool, not a
                                           // More row: Restart Gateway and Update Hermes went missing from Open Quickly.
                                           commandCenter: rows["command-center"] != nil || placedPageIDs.contains("command-center"),
                                           version: (context.services as? SettingsServices)?.gatewayVersion)
        return (pages, Self.settingsEntries(for: context), MoreSearch.actions(facts))
    }

    /// Resolve again on selection in case a feature or gateway changed while the results were up.
    /// File actions are only offered within Settings itself.
    static func settingsEntries(for context: MorePages.Context) -> [SettingsSearchEntry] {
        return SettingsRootModel.searchEntries(services: context.services).filter {
            if case .action = $0.target { return false }
            return true
        }
    }

    private static let tabSymbols = [
        "tab-bots": "person.2",
        "tab-sessions": "bubble.left.and.bubble.right",
        "tab-jobs": "checklist",
        "tab-kanban": "rectangle.split.3x1",
        "tab-artifacts": "folder",
    ]

    // MARK: Opening

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard pending == nil, let id = dataSource.itemIdentifier(for: indexPath) else { return }
        if id == Self.showAll {
            allSessions = true
            refresh()
            return
        }
        guard let (kind, item) = item(id) else { return }
        open(kind, item)
    }

    private func open(_ kind: MoreSearch.Kind, _ item: MoreSearch.Item) {
        guard let revision else { refresh(); return }
        open(kind, item, revision: revision)
    }

    /// An explicit tab selection leaves the phone search page behind on the
    /// hidden stack. Remove only that transient page, after the switch. A
    /// pushed detail and the regular More tab must retain their query.
    static func finishTabChange(from host: UIViewController, navigation: UINavigationController,
                                tabs: UITabBarController) {
        guard tabs.selectedViewController !== navigation, navigation.topViewController === host else { return }
        let remove = { [weak tabs, weak navigation, weak host] in
            guard let selected = tabs?.selectedViewController, let navigation, let host, selected !== navigation,
                  navigation.topViewController === host, navigation.viewControllers.count > 1 else { return }
            navigation.popViewController(animated: false)
        }
        // UIKit may still be fading out the source tab. Popping it during
        // that fade would expose the underlying list for a few frames.
        if let transition = tabs.transitionCoordinator, transition.isAnimated,
           transition.animate(alongsideTransition: nil, completion: { context in
               if !context.isCancelled { remove() }
           }) { return }
        remove()
    }

    func open(_ kind: MoreSearch.Kind, _ item: MoreSearch.Item, revision: Revision) {
        guard let host, let navigation = host.navigationController,
              navigation.topViewController === host, navigation.transitionCoordinator == nil else { return }
        // Return may have been pressed while a search was still running.
        // Its completion must never navigate from a hidden or closing page.
        if globalSearchBar != nil {
            guard let globalTabs, globalTabs.selectedViewController === navigation,
                  globalTabs === MainTabController.current, globalTabs.presentedViewController == nil,
                  host.viewIfLoaded?.window != nil, !host.isMovingFromParent else { return }
        }
        guard isCurrent(revision), let context = MorePages.context else { refresh(); return }
        defer {
            if let globalTabs { Self.finishTabChange(from: host, navigation: navigation, tabs: globalTabs) }
        }
        (globalSearchBar ?? capsule?.searchController?.searchBar)?.resignFirstResponder()
        switch kind {
        case .goTo:
            if let destination = item.destination {
                openCached(destination, in: context, from: host, navigation: navigation)
                return
            }
            guard let root = MainTabController.current else { return }
            let tab = root.placedTabs.first(where: { Self.tabID($0) == item.id })
            if root.openInkBotWorkPage(item.id) != nil {
                if let split = root.split, split.detail === navigation, navigation.topViewController === host {
                    split.closeDetail(animated: false)
                }
                return
            }
            if let tab {
                if let split = root.split, split.detail === navigation { split.closeDetail(animated: false) }
                if let split = root.split { split.switchPlace(to: tab) { root.show(tab) } }
                else { root.show(tab) }
                if tab === navigation {
                    navigation.popToRootViewController(animated: globalTabs != nil && !InkBotMotion.reduced)
                }
            } else if let page = rows[item.id]?.make() {
                if globalTabs != nil { page.hidesBottomBarWhenPushed = true }
                navigation.pushViewController(page, animated: !InkBotMotion.reduced)
            }
        case .bots:
            let profile = item.profile ?? ScopedBotKey(wireKey: item.id)?.profile ?? item.id
            if let accountId = item.accountId, let appModel = context.services as? AppModel, accountId != appModel.account?.id {
                appModel.focusGatewayForUnifiedOpen(accountId: accountId, from: host) {
                    guard let root = MainTabController.current else { return }
                    root.select(.bots)
                    root.botsViewController.open(profile)
                }
                return
            }
            guard let bot = context.bots.first(where: { $0.id == profile }) else { return }
            openBotChat(context.services.chat(for: bot), fresh: false, context: context, on: navigation)
        case .sessions:
            guard let session = context.services.sessions.first(where: { $0.profile + "|" + $0.id == item.id }) else { return }
            MorePages.openChat(session, on: navigation)
        case .settings:
            guard let entry = revision.settings.first(where: { $0.id == item.id }) else { return }
            openSettings(on: navigation, services: context.services, target: entry.target)
        case .actions:
            run(item.id, context: context, navigation: navigation)
        case .commands:
            break   // [one-table] Open Quickly's own (`MacOpenQuickly.runCommand`); More's search lists none
        }
    }

    /// Stay on the search stack. Jobs use their existing detail route and files only
    /// start a transfer after an explicit selection, through the library's viewer.
    private func openCached(_ destination: MoreSearch.Item.Destination, in context: MorePages.Context,
                            from host: UIViewController, navigation: UINavigationController) {
        guard let tabs = globalTabs, tabs.services === context.services, let pages = tabs.pages,
              pages.account?.id == context.account.id else { return }
        switch destination {
        case .job(let key):
            guard let jobs = pages.makeJobs(), jobs.store.client === context.client,
                  jobs.store.job(key: key) != nil else { refresh(); return }
            jobs.openDetail(key, from: host)
        case .file(let id):
            guard let store = pages.artifactsStore, store.client === context.client,
                  let record = store.artifacts.first(where: { $0.id == id }), record.kind != .link,
                  !store.hidden.isHidden(record) else { refresh(); return }
            let account = store.account
            let valid: () -> Bool = { [weak tabs, weak store] in
                guard let tabs, let store, tabs.services.account?.id == account.id,
                      tabs.pages?.artifactsStore === store else { return false }
                return !store.hidden.isHidden(record)
            }
            let page = InkFilePage(name: record.label, origin: store.displayTitle(record)) {
                guard valid() else { throw CancellationError() }
                let data = try await ArtifactFiles.download(store.client, record)
                try Task.checkCancellation()
                guard valid() else { throw CancellationError() }
                let url = ArtifactFiles.previewURL(account: account, record: record)
                try await ArtifactFiles.save(data, to: url)
                return url
            }
            page.host = host
            page.valid = valid
            page.hidesBottomBarWhenPushed = true
            navigation.pushViewController(page, animated: !InkBotMotion.reduced)
        }
    }

    private func openBotChat(_ model: any ChatSessionModel, fresh: Bool,
                             context: MorePages.Context, on navigation: UINavigationController) {
        Haptics.play(.soft)
        let chat = context.makeChat(model)
        chat.hidesBottomBarWhenPushed = true
        chat.navigationItem.largeTitleDisplayMode = .never
        SessionStrip.configurePhoneEntry(chat, agent: true, services: context.services)
        if fresh { (chat as? ChatViewController)?.focusesOnAppear = true }
        ChatViewController.push(chat, on: navigation) {}
    }

    private func openSettings(on navigation: UINavigationController, services: any AppServices, target: SettingsSearchEntry.Target) {
        SettingsScreens.pushTarget(target, on: navigation, services: services, returnToResults: globalTabs != nil)
    }

    private func run(_ action: String, context: MorePages.Context, navigation: UINavigationController) {
        guard let host else { return }
        switch action {
        case "new-chat":
            if globalTabs != nil, let starter = context.services as? BotChatStarting, let bot = context.botChoices.first {
                guard !context.readOnly else { return }
                openBotChat(starter.newChat(for: bot, folder: nil), fresh: true, context: context, on: navigation)
                return
            }
            // [customtabs] With Sessions hidden the new chat opens on Bots (its push goes there).
            guard let root = MainTabController.current, let organizer = root.sessionsViewController.organizer,
                  let stack = root.listStack(.sessions) else { return }
            root.show(stack)
            stack.popToRootViewController(animated: false)
            organizer.newChat(profile: context.botChoices.first?.id ?? "default")
        case "new-bot":
            NewBotFlow.present(from: host, services: context.services)
        case "new-task":
            MainTabController.current?.openInkBotNewBoardTask()
        case "restart-gateway", "update-hermes":
            // A promoted Status & Maintenance page lives on its own stack and has no More row.
            if let root = MainTabController.current, let tab = root.placedTabs.first(where: {
                $0.tabBarItem.accessibilityIdentifier == "tab-page-command-center"
            }) {
                root.show(tab)
                (tab as? UINavigationController)?.popToRootViewController(animated: false)
            } else if let page = rows["command-center"]?.make() {
                if globalTabs != nil { page.hidesBottomBarWhenPushed = true }
                navigation.pushViewController(page, animated: !InkBotMotion.reduced)
            }
        case "perf-logs":
            openSettings(on: navigation, services: context.services, target: .root("about:perf-log"))
        default:
            break
        }
    }
}

/// The worker builds these rows once per snapshot, never on the main thread per
/// keystroke. Search scheduled names and document names, not prompts or paths.
nonisolated struct SearchWorkspace: Equatable, Sendable {
    var jobs: [CronJob] = []
    var casing: [String: String] = [:]
    var files: [ArtifactRecord] = []

    static func includesPage(_ pageID: String) -> Bool { pageID != QuickTileStore.rowID }

    func destinations(bots: [MoreSearch.Item] = [], account: String? = nil) -> [MoreSearch.Item] {
        guard !jobs.isEmpty || !files.isEmpty else { return [] }
        var names: [String: String] = [:]
        for bot in bots where bot.accountId == nil || bot.accountId == account {
            names[bot.profile ?? bot.id] = bot.title
        }
        func detail(_ title: String, _ profile: String) -> String {
            guard let name = names[profile], !name.isEmpty else { return title }
            return title + " · " + name
        }
        var items: [MoreSearch.Item] = []
        for (index, job) in jobs.enumerated() {
            guard !Task.isCancelled else { return [] }
            guard let name = job.name?.pgTrim, !name.isEmpty else { continue }
            let title = JobWords.humanJobTitle(name, casing: casing)
            items.append(.init(id: "job.\(index)", title: title, detail: detail(String(localized: "Scheduled Tasks"), job.owner),
                               keywords: [name], symbol: "calendar.badge.clock", destination: .job(job.key)))
        }
        for (index, record) in files.enumerated() {
            guard !Task.isCancelled else { return [] }
            guard record.kind != .link, !record.value.isEmpty, !record.label.pgTrim.isEmpty else { continue }
            let filename = ArtifactCollector.label(record.value, kind: record.kind)
            let subtitle = detail(String(localized: "Work Library"), record.profile ?? "default")
            items.append(.init(id: "file.\(index)", title: record.label, detail: subtitle,
                               keywords: filename == record.label ? [] : [filename], symbol: record.kind == .image ? "photo" : "doc",
                               destination: .file(record.id), fileName: filename))
        }
        return items
    }
}

/// One cache per palette, scoped to the current gateway. Only immutable, permission-filtered
/// values cross the actor boundary. Never carry an old row forward just because its ID matches.
private actor PaletteWorker {
    private struct Cached {
        let title: String
        let date: Date?
        let bot: String
        let item: MoreSearch.Item
    }
    private struct Source: Equatable {
        let pages, bots, actions: [MoreSearch.Item]
        let sessions: [SessionSummary]
        let workspace: SearchWorkspace
    }
    private var source: Source?
    private var indexedSettings: (entries: [SettingsSearchEntry], index: MoreSearch.SettingsIndex)?
    private var previous: MoreSearch.Catalog?
    private var cache: [String: Cached] = [:]
    private var accountID: String?
    private var today: Date?
    private let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    func search(_ query: MoreSearch.Query, account: String, pages: [MoreSearch.Item], bots: [MoreSearch.Item],
                sessions: [SessionSummary], settings: [SettingsSearchEntry], actions: [MoreSearch.Item], commands: [MoreSearch.Item],
                workspace: SearchWorkspace, expand: Bool) -> [MoreSearch.Group] {
        let now = Calendar.current.startOfDay(for: Date())
        if accountID != account || today != now {
            cache = [:]
            previous = nil
            source = nil
            indexedSettings = nil
            accountID = account
            today = now
        }
        let current = Source(pages: pages, bots: bots, actions: actions, sessions: sessions, workspace: workspace)
        let groups: [MoreSearch.Group]
        if query.name.isEmpty {
            let items = sessionItems(sessions, bots: bots)
            let latest = items.sorted { (cache[$0.id]?.date ?? .distantPast) > (cache[$1.id]?.date ?? .distantPast) }.prefix(8)
            groups = latest.isEmpty ? [] : [.init(kind: .sessions, rows: Array(latest), total: latest.count)]
            source = nil
        } else {
            // Array equality short-circuits for the same value buffer. No session mapping,
            // date formatting or index construction on an unchanged catalog.
            if source != current {
                let items = sessionItems(sessions, bots: bots)
                let destinations = workspace.destinations(bots: bots, account: account)
                let catalog = MoreSearch.Catalog(pages: pages + destinations, bots: bots,
                                                 sessions: items, actions: actions, previous: previous)
                guard !Task.isCancelled else { source = nil; return [] }
                previous = catalog
                source = current
            }
            if indexedSettings?.entries != settings { indexedSettings = (settings, MoreSearch.SettingsIndex(settings)) }
            guard let previous, let indexedSettings, !Task.isCancelled else { return [] }
            let matches = previous.results(query, settings: indexedSettings.index, allSessions: expand)
            groups = MoreSearch.addingCommands(commands, to: matches, query: query)
        }
        return withTimes(groups)
    }

    private func sessionItems(_ sessions: [SessionSummary], bots: [MoreSearch.Item]) -> [MoreSearch.Item] {
        // Sessions belong to the active account; other gateways can reuse its profile IDs.
        var names: [String: String] = [:]
        for bot in bots where bot.accountId == nil || bot.accountId == accountID {
            let profile = bot.profile ?? bot.id
            if names[profile] == nil { names[profile] = bot.title }
        }
        var next: [String: Cached] = [:], items: [MoreSearch.Item] = []
        for session in sessions {
            guard !Task.isCancelled else { return [] }
            guard !SessionRules.isPlumbing(title: session.title, hidden: session.hidden) else { continue }
            let id = session.profile + "|" + session.id
            guard next[id] == nil else { continue }
            let bot = session.profile.isEmpty ? String(localized: "No One") : names[session.profile] ?? SessionsViewController.readableProfileName(session.profile)
            let row: Cached
            if let old = cache[id], old.title == session.title, old.date == session.lastActive,
               old.bot == bot, old.item.keywords.first == (session.preview ?? "") {
                row = old
            } else {
                let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let detail = bot + (session.lastActive.map { " · " + day.string(from: $0) } ?? "")
                let item = MoreSearch.Item(id: id, title: title.isEmpty ? String(localized: "Untitled Chat") : title,
                                           detail: detail, keywords: [session.preview ?? ""])
                row = Cached(title: session.title, date: session.lastActive, bot: bot, item: item)
            }
            next[id] = row
            items.append(row.item)
        }
        cache = next
        return items
    }

    private func withTimes(_ result: [MoreSearch.Group]) -> [MoreSearch.Group] {
        var groups = result
        // Add a clock only to overlapping subtitles, without walking the roster again.
        if let i = groups.firstIndex(where: { $0.kind == .sessions }) {
            let counts = Dictionary(grouping: groups[i].rows, by: \.detail)
            for j in groups[i].rows.indices {
                let item = groups[i].rows[j]
                if (counts[item.detail]?.count ?? 0) > 1, let date = cache[item.id]?.date {
                    groups[i].rows[j].detail += ", " + date.formatted(date: .omitted, time: .shortened)
                }
            }
        }
        return groups
    }
}
