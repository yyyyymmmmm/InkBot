import UIKit

/// The phone drawer and its full directory use the same live, account-scoped set of destinations.
/// Save only their IDs. A tool hidden by a tab or a missing plugin keeps its position until it returns.
@MainActor struct InkBotDrawerTools {
    struct Item: Equatable {
        let id: String
        let title: String
        let icon: UIImage?
        let status: String?
        let spokenStatus: String?
        let isIssue: Bool
        let group: String
        let originalTitle: String
        let account: String
        var enabled: Bool { true }

        func matches(_ query: String) -> Bool {
            [title, originalTitle, id].contains { $0.localizedStandardContains(query) }
                || MorePages.keywords(for: id).contains { $0.localizedStandardContains(query) }
        }

        func open(in tabs: MainTabController) {
            guard tabs.services.account?.id == account, tabs.pages?.account?.id == account else { return }
            // Both destinations check availability again before opening.
            if id == "computer" { InkBotDrawerController.showRemoteActions(in: tabs) }
            else { tabs.openDrawerTool(id) }
        }
    }

    private var pins: [String] = []
    private(set) var all: [Item] = []
    private(set) var common: [Item] = []

    private static func key(_ account: String) -> String { "inkbot.drawer.pins." + account }

    init(tabs: MainTabController) {
        guard let pages = tabs.pages, let account = tabs.services.account,
              !account.id.isEmpty, pages.account?.id == account.id else { return }
        var seen: Set<String> = ["settings", "gateway", "usage", "discord-invite", "search", "searchAll",
                                 "passwords", "shopping", "tools", QuickTileStore.rowID, "computer"]
        let mainPages: [String: InkBotTab] = ["jobs": .jobs, "artifacts": .workspace, PagesTabs.botsRowID: .bots]
        for (id, tab) in mainPages where tabs.placedTab(tagged: tab.rawValue) != nil { seen.insert(id) }
        let names = [
            "files": String(localized: "Workspace Files"),
            "spawn-tree": String(localized: "Subagents"),
            "capabilities": String(localized: "Skills and Connectors")
        ]
        let symbols = ["files": "folder", "capabilities": "puzzlepiece.extension",
                       "command-center": "gauge.with.dots.needle.50percent"]
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        for group in pages.moreSections() {
            for row in group.rows() {
                let id = row.id
                guard row.card == nil, !row.dimmed, !SettingsDirectory.isSetupPage(id),
                      !SettingsDirectory.retiredTool(id), seen.insert(id).inserted else { continue }
                if TabChoice.pageIDs.contains(id), tabs.placedTab(tagged: TabChoice.page(id).tag) != nil { continue }
                let brand = (symbols[id] ?? row.symbol).flatMap { InkGlyph.image($0, size: 23) }
                let icon = brand ?? symbols[id].flatMap { UIImage(systemName: $0, withConfiguration: config) }
                    ?? MoreViewController.glyph(row, configuration: config)
                    ?? UIImage(systemName: "puzzlepiece.extension", withConfiguration: config)
                let status = row.status?()
                let badge = row.badge?().flatMap { $0.count > 0 ? $0 : nil }
                all.append(Item(id: id, title: names[id] ?? row.title, icon: icon,
                                status: status?.text ?? badge.map { String($0.count) },
                                spokenStatus: status?.spoken ?? badge?.spoken, isIssue: status?.isIssue == true,
                                group: group.header ?? String(localized: "Tools"), originalTitle: row.title,
                                account: account.id))
            }
        }
        if let bot = InkBotHeader.currentBot(in: tabs.services),
           !InkBotDrawerController.remoteActions(for: bot, in: tabs).isEmpty {
            let label = String(localized: "Computer and Browser")
            all.append(Item(id: "computer", title: label, icon: InkGlyph.image("desktopcomputer", size: 23) ?? UIImage(systemName: "desktopcomputer", withConfiguration: config),
                            status: nil, spokenStatus: nil, isIssue: false, group: String(localized: "Workspace"),
                            originalTitle: label, account: account.id))
        }
        let suggested = account.isOpenClaw ? ["files", "openclaw-skills"] : ["files", "computer", "capabilities"]
        let saved = UserDefaults.standard.stringArray(forKey: Self.key(account.id)) ?? suggested
        var unique = Set<String>()
        pins = saved.filter { unique.insert($0).inserted }
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        common = pins.compactMap { byID[$0] }
    }

    static func showAll(in tabs: MainTabController) {
        guard !tabs.isReturningOnPhone, let nav = tabs.selectedViewController as? UINavigationController,
              !(nav.topViewController is InkBotToolDirectory) else { return }
        nav.pushViewController(InkBotToolDirectory(tabs: tabs), animated: !tabs.inkBotDrawer.routing && !InkBotMotion.reduced)
    }

    static func refreshVisible(in tabs: MainTabController) {
        let nav = tabs.selectedViewController as? UINavigationController
        (nav?.topViewController as? InkBotToolDirectory)?.refresh()
    }

    private enum Action: String {
        case pin, unpin, up, down

        var label: String {
            switch self {
            case .pin: String(localized: "inkbot.tools.pin", defaultValue: "Pin to Sidebar")
            case .unpin: String(localized: "inkbot.tools.unpin", defaultValue: "Unpin from Sidebar")
            case .up: String(localized: "Move Up")
            case .down: String(localized: "Move Down")
            }
        }

        var symbol: String {
            switch self {
            case .pin: "pin"
            case .unpin: "pin.slash"
            case .up: "arrow.up"
            case .down: "arrow.down"
            }
        }
    }

    private func actions(for id: String) -> [Action] {
        guard all.contains(where: { $0.id == id }) else { return [] }
        guard let position = common.firstIndex(where: { $0.id == id }) else { return [.pin] }
        var actions: [Action] = [.unpin]
        if position > 0 { actions.append(.up) }
        if position + 1 < common.count { actions.append(.down) }
        return actions
    }

    /// Resolve against the current visible order. Never swap past the requested neighbor or
    /// apply a menu from the previous account after a switch.
    @discardableResult
    private static func apply(_ action: Action, id: String, account: String, in tabs: MainTabController) -> Bool {
        guard tabs.services.account?.id == account else { return false }
        let tools = Self(tabs: tabs)
        guard tools.actions(for: id).contains(action) else { return false }
        var ids = tools.pins
        switch action {
        case .pin:
            ids.append(id)
        case .unpin:
            ids.removeAll { $0 == id }
        case .up, .down:
            guard let position = tools.common.firstIndex(where: { $0.id == id }),
                  let from = ids.firstIndex(of: id) else { return false }
            let adjacent = tools.common[position + (action == .up ? -1 : 1)]
            guard let to = ids.firstIndex(of: adjacent.id) else { return false }
            ids.swapAt(from, to)
        }
        UserDefaults.standard.set(ids, forKey: key(account))
        Haptics.play(.selection)
        tabs.inkBotDrawer.refresh()
        return true
    }

    static func contextMenu(for id: String, in tabs: MainTabController) -> UIContextMenuConfiguration? {
        guard let account = tabs.services.account?.id else { return nil }
        let actions = Self(tabs: tabs).actions(for: id).map { choice in
            let action = UIAction(title: choice.label, image: UIImage(systemName: choice.symbol)) { [weak tabs] _ in
                guard let tabs else { return }
                Self.apply(choice, id: id, account: account, in: tabs)
            }
            action.accessibilityIdentifier = "inkbot.tools." + choice.rawValue
            return action
        }
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(children: actions) }
    }

    func accessibilityActions(for id: String, in tabs: MainTabController) -> [UIAccessibilityCustomAction] {
        guard let account = tabs.services.account?.id else { return [] }
        return actions(for: id).map { choice in
            UIAccessibilityCustomAction(name: choice.label) { [weak tabs] _ in
                guard let tabs else { return false }
                return Self.apply(choice, id: id, account: account, in: tabs)
            }
        }
    }

    fileprivate func pinButton(for item: Item, in tabs: MainTabController) -> UIButton {
        let pinned = pins.contains(item.id)
        let choice: Action = pinned ? .unpin : .pin
        let image = InkGlyph.image(pinned ? "pin.fill" : "pin", size: 19) ?? UIImage(systemName: pinned ? "pin.fill" : "pin",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17))
        let action = UIAction(title: choice.label, image: image) { [weak tabs] _ in
            guard let tabs else { return }
            Self.apply(choice, id: item.id, account: item.account, in: tabs)
        }
        let button = UIButton(type: .system)
        button.addAction(action, for: .touchUpInside)
        button.setImage(image, for: .normal)
        button.tintColor = pinned ? InkBotPalette.tintText : InkBotPalette.settingsHint
        button.frame.size = CGSize(width: InkBotSpacing.iconSlot, height: InkBotSpacing.iconSlot)
        button.accessibilityIdentifier = "inkbot.tools.pinButton." + item.id
        button.accessibilityLabel = choice.label
        return button
    }
}

private final class InkBotToolDirectory: UITableViewController, UISearchResultsUpdating {
    private typealias Item = InkBotDrawerTools.Item
    private struct Group {
        let title: String?
        var rows: [Item]
    }

    private weak var tabs: MainTabController?
    private var tools: InkBotDrawerTools
    private var groups: [Group] = []
    private var search: PageBarCapsule?
    private var displayedQuery: String?

    init(tabs: MainTabController) {
        self.tabs = tabs
        tools = InkBotDrawerTools(tabs: tabs)
        super.init(style: .insetGrouped)
        title = String(localized: "inkbot.tools.title", defaultValue: "All Tools")
        navigationItem.largeTitleDisplayMode = .never
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "inkbot.tools.list"
        tableView.backgroundColor = InkBotPalette.paneGroupedPage
        tableView.separatorColor = InkBotPalette.settingsHair
        tableView.keyboardDismissMode = .onDrag
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "tool")
        tableView.estimatedRowHeight = 56
        tableView.rowHeight = UITableView.automaticDimension
        PageBackdrop.install(behind: tableView)
        search = .search(on: self, page: "inkbot.tools", placeholder: String(localized: "Search Tools"), updater: self)
        navigationItem.rightBarButtonItem = search?.searchItem
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self, UITraitLegibilityWeight.self]) {
            (page: InkBotToolDirectory, _: UITraitCollection) in page.tableView.reloadData()
        }
        filter()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        search?.restoreIfTyped()
        refresh()
    }

    func refresh() {
        guard isViewLoaded, let tabs else { return }
        let next = InkBotDrawerTools(tabs: tabs)
        guard tools.all != next.all || tools.common != next.common else { return }
        tools = next
        filter(toolsChanged: true)
    }

    func updateSearchResults(for searchController: UISearchController) { filter() }

    private func filter(toolsChanged: Bool = false) {
        let query = (search?.query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Restoring an active search after a pop can notify the updater again.
        // Don't rebuild the table under the user's finger for the same query.
        let sameQuery = displayedQuery == query
        guard toolsChanged || !sameQuery else { return }
        displayedQuery = query
        var next: [Group] = []
        if query.isEmpty {
            if !tools.common.isEmpty {
                next.append(Group(title: String(localized: "Common Tools"), rows: tools.common))
            }
            let pinned = Set(tools.common.map(\.id))
            for item in tools.all where !pinned.contains(item.id) {
                if let index = next.firstIndex(where: { $0.title == item.group }) {
                    next[index].rows.append(item)
                } else {
                    next.append(Group(title: item.group, rows: [item]))
                }
            }
        } else {
            let matches = tools.all.filter { $0.matches(query) }
            if !matches.isEmpty { next.append(Group(title: nil, rows: matches)) }
        }
        // A status or pin update with the same rows needs no list reset.
        if sameQuery, !next.isEmpty, groups.elementsEqual(next, by: { old, new in
            old.title == new.title && old.rows.elementsEqual(new.rows, by: { $0.id == $1.id && $0.account == $1.account })
        }) {
            groups = next
            tableView.reconfigureRows(at: next.indices.flatMap { section in
                next[section].rows.indices.map { IndexPath(row: $0, section: section) }
            })
            return
        }
        // Pinning moves an item across sections. Keep the first remaining
        // visible neighbour in place, never the moved item or another account.
        let anchor = sameQuery ? scrollAnchor(in: next) : nil
        groups = next
        if groups.isEmpty {
            var empty = query.isEmpty ? UIContentUnavailableConfiguration.empty() : UIContentUnavailableConfiguration.search()
            empty.text = query.isEmpty ? String(localized: "No Tools") : String(localized: "No Results")
            contentUnavailableConfiguration = empty.inkBotScaled()
        } else {
            contentUnavailableConfiguration = nil
        }
        tableView.reloadData()
        if let (path, offset) = anchor {
            tableView.layoutIfNeeded()
            let y = tableView.rectForRow(at: path).minY - offset
            let bottom = tableView.contentSize.height + tableView.adjustedContentInset.bottom - tableView.bounds.height
            tableView.contentOffset.y = max(-tableView.adjustedContentInset.top, min(y, bottom))
        }
    }

    private func scrollAnchor(in next: [Group]) -> (IndexPath, CGFloat)? {
        guard tableView.contentOffset.y > -tableView.adjustedContentInset.top + 1,
              !tableView.isDragging, !tableView.isDecelerating else { return nil }
        for path in tableView.indexPathsForVisibleRows ?? [] {
            guard groups.indices.contains(path.section), groups[path.section].rows.indices.contains(path.row) else { continue }
            let old = groups[path.section]
            let item = old.rows[path.row]
            guard let section = next.firstIndex(where: { $0.title == old.title }),
                  let row = next[section].rows.firstIndex(where: { $0.id == item.id && $0.account == item.account }) else { continue }
            let offset = tableView.rectForRow(at: path).minY - tableView.contentOffset.y
            return (IndexPath(row: row, section: section), offset)
        }
        return nil
    }

    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        groups[section].title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "tool", for: path)
        let item = groups[path.section].rows[path.row]
        var content = UIListContentConfiguration.valueCell().inkBotScaled()
        content.text = item.title
        content.textProperties.font = InkBotFont.preferred(.body)
        content.textProperties.color = InkBotPalette.label
        content.textProperties.numberOfLines = 0
        content.secondaryText = item.status
        content.secondaryTextProperties.font = InkBotFont.preferred(.footnote)
        content.secondaryTextProperties.color = item.isIssue ? InkBotPalette.orange : InkBotPalette.settingsHint
        content.prefersSideBySideTextAndSecondaryText = !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        content.image = item.icon
        content.imageProperties.tintColor = InkBotPalette.navIcon
        content.imageProperties.reservedLayoutSize = CGSize(width: 24, height: 24)
        content.imageProperties.maximumSize = CGSize(width: 24, height: 24)
        content.imageToTextPadding = InkBotSpacing.itemGap
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 8)
        cell.contentConfiguration = content
        cell.backgroundColor = InkBotPalette.groupedCard
        let pressed = cell.selectedBackgroundView ?? UIView()
        pressed.backgroundColor = InkBotPalette.cellPressed
        cell.selectedBackgroundView = pressed
        cell.accessibilityIdentifier = "inkbot.tools." + item.id
        cell.accessibilityLabel = item.title
        let pinned = tools.common.contains { $0.id == item.id }
        let values = [item.spokenStatus, pinned ? String(localized: "Pinned") : nil].compactMap { $0 }
        cell.accessibilityValue = values.isEmpty ? nil : values.joined(separator: ", ")
        cell.accessibilityTraits = .button
        if let tabs {
            cell.accessibilityCustomActions = tools.accessibilityActions(for: item.id, in: tabs)
            cell.accessoryView = tools.pinButton(for: item, in: tabs)
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        guard groups.indices.contains(path.section), groups[path.section].rows.indices.contains(path.row) else { return }
        tableView.deselectRow(at: path, animated: true)
        guard let tabs, !tabs.isReturningOnPhone, MorePages.activeStack(from: self) != nil else { return }
        groups[path.section].rows[path.row].open(in: tabs)
    }

    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt path: IndexPath,
                            point: CGPoint) -> UIContextMenuConfiguration? {
        guard let tabs, groups.indices.contains(path.section), groups[path.section].rows.indices.contains(path.row) else { return nil }
        return InkBotDrawerTools.contextMenu(for: groups[path.section].rows[path.row].id, in: tabs)
    }
}
