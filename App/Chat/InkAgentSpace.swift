import SwiftUI
import UIKit

/// Rows either open a detail inside this space or choose the chat to reveal underneath it.
@MainActor
struct InkSpaceItem {
    let section: String
    let title: String
    let detail: String?
    let meta: String?
    let icon: String
    let fileName: String?
    let thumbnail: (() -> UIImage?)?
    var fileImage: UIImage? {
        guard let fileName else { return nil }
        return thumbnail?()?.withRenderingMode(.alwaysOriginal) ?? MediaKinds.icon(MediaKinds.kind(ofName: fileName), fileName: fileName)
    }
    let topic: InkSpaceTopic?
    let artKey: String?
    let enabled: Bool
    let id: String
    let action: () -> Void

    #if targetEnvironment(macCatalyst)
    var isActivity: Bool { id.hasPrefix("inkbot.space.activity.") }

    var activityGlyph: UIImage? {
        guard isActivity, fileName == nil else { return nil }
        let mark = icon.hasPrefix("InkSpace") ? UIImage(named: icon)
            : UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
        return mark?.withRenderingMode(.alwaysTemplate)
    }
    #endif

    init(section: String, title: String, detail: String? = nil, meta: String? = nil,
         icon: String, fileName: String? = nil, thumbnail: (() -> UIImage?)? = nil,
         topic: InkSpaceTopic? = nil, artKey: String? = nil, id: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.section = section
        self.title = title
        self.detail = detail
        self.meta = meta
        self.icon = icon
        self.enabled = enabled
        self.fileName = fileName
        self.thumbnail = thumbnail
        self.topic = topic
        self.artKey = artKey
        self.id = id.hasPrefix("inkbot.space.") ? id : "inkbot.space." + id
        self.action = action
    }
}

@MainActor
final class InkAgentSpace: NSObject, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate {
    private weak var app: AppModel?
    private weak var chat: ChatViewController?
    private weak var host: UIViewController?
    private weak var space: InkAgentSpaceController?
    private let accountID: String
    private let profile: String
    private let sessions: InkSpaceSessions
    private let files: InkSpaceFiles
    private var closed = false
    private var groups: [[InkSpaceItem]] = []
    // Each presentation belongs to one account and agent. Never persist these anchors.
    private var visibleTab: InkSpaceTab = .chats
    private var positions: [InkSpaceTab: ReadingPosition] = [:]

    private struct ReadingPosition {
        let key: String?
        let distance: CGFloat
        let offset: CGFloat
    }

    private func position(in table: UITableView) -> ReadingPosition? {
        let y = table.contentOffset.y
        guard y > -table.adjustedContentInset.top + 1 else { return nil }
        if y >= 0, let path = table.indexPathsForVisibleRows?.first,
           groups.indices.contains(path.section), groups[path.section].indices.contains(path.row) {
            let item = groups[path.section][path.row]
            return ReadingPosition(key: item.artKey ?? item.id,
                                   distance: table.rectForRow(at: path).minY - y, offset: y)
        }
        return ReadingPosition(key: nil, distance: 0, offset: y)
    }

    private func restore(_ position: ReadingPosition?, in table: UITableView) {
        let top = -table.adjustedContentInset.top
        var target = position?.offset ?? top
        if let position {
            table.layoutIfNeeded()
            if let key = position.key {
                for (section, items) in groups.enumerated() {
                    guard let row = items.firstIndex(where: { ($0.artKey ?? $0.id) == key }) else { continue }
                    target = table.rectForRow(at: IndexPath(row: row, section: section)).minY - position.distance
                    break
                }
            }
        }
        let bottom = table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height
        table.setContentOffset(CGPoint(x: 0, y: max(top, min(target, bottom))), animated: false)
    }
    private let search = UISearchBar()
    private var agent: Bot? { app?.botStore?.bot(named: profile) }
    private var valid: Bool {
        guard !closed, let host, app?.account?.id == accountID else { return false }
        if let chat = host as? ChatViewController {
            return SessionStripRules.sameBot(chat.session.profile, profile)
        }
        return true
    }
    private let toolbar = UIStackView()
    private let heading = UILabel()
    private let create = UIButton(type: .system)
    private let find = UIButton(type: .system)
    private var queries: [InkSpaceTab: String] = [:]
    private var searchingChats = false
    private var canEdit: Bool {
        valid && agent != nil && app?.botEditing?.isReadOnly == false && app?.account != nil
    }

    static func present(app: AppModel, screen: ChatViewController, history: Bool = false) {
        guard let account = app.account, let live = screen.session as? LiveChatSession,
              live.account.id == account.id, screen.presentedViewController == nil else { return }
        #if targetEnvironment(macCatalyst)
        if !history, MacInspector.agentHost(for: screen)?.closeAgentPage() == true { return }
        #endif
        let source = InkAgentSpace(app: app, host: screen, account: account.id,
                                   profile: live.profile, chat: screen,
                                   sessions: InkSpaceSessions(app: app, screen: screen),
                                   files: InkSpaceFiles(app: app, screen: screen))
        source.show(searchVisible: history)
    }

    static func present(app: AppModel, bot: Bot, from host: UIViewController, history: Bool = false) {
        guard let account = app.account, host.presentedViewController == nil,
              app.botStore?.bot(named: bot.id) != nil else { return }
        let source = InkAgentSpace(app: app, host: host, account: account.id,
                                   profile: bot.id, chat: nil,
                                   sessions: InkSpaceSessions(app: app, bot: bot, from: host),
                                   files: InkSpaceFiles(app: app, bot: bot, from: host))
        source.show(searchVisible: history)
    }

    private init(app: AppModel, host: UIViewController, account: String, profile: String,
                 chat: ChatViewController?, sessions: InkSpaceSessions, files: InkSpaceFiles) {
        self.app = app
        self.host = host
        self.accountID = account
        self.profile = profile.isEmpty ? "default" : profile
        self.chat = chat
        self.sessions = sessions
        self.files = files
        super.init()
    }

    private func show(searchVisible: Bool) {
        guard let host else { return }
        let page = InkAgentSpaceController()
        space = page
        sessions.space = page
        files.space = page
        page.owner = self
        page.loadViewIfNeeded()
        let table = page.tableView
        table.dataSource = self
        table.delegate = self
        table.separatorStyle = .none
        table.register(SpaceCell.self, forCellReuseIdentifier: "entry")
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 68
        prepareToolbar()
        searchingChats = searchVisible
        page.onClose = { [weak self] in self?.stop() }
        page.onAppear = { [weak self] in self?.reload() }
        page.onName = { [weak self] in self?.nameTapped() }
        page.onPhoto = { [weak self] in self?.edit() }
        page.menuItems = { [weak self] in self?.menuItems() ?? [] }
        page.onModel = { [weak self] in
            guard let self, self.valid, let app = self.app, let space = self.space,
                  space.presentedViewController == nil, space.navigationController?.topViewController === space else { return }
            guard let bot = self.agent else { self.chat?.menus?.presentModelPanel(from: space); return }
            InkSpaceModel.present(app: app, bot: bot, chat: self.chat, from: space) { [weak self] in self?.reload() }
        }
        page.onActivity = { [weak self] in self?.sessions.openActivity() }
        page.onTab = { [weak self] in self?.changeTab($0) }
        sessions.start { [weak self] in self?.reload() }
        if searchVisible && page.selectedTab != .chats { page.selectTab(.chats) }
        else { changeTab(page.selectedTab) }
        page.show(from: host)
    }

    private func stop() {
        guard !closed else { return }
        closed = true
        sessions.stop()
        files.stop()
    }

    private func prepareToolbar() {
        toolbar.axis = .horizontal
        toolbar.alignment = .center
        toolbar.isLayoutMarginsRelativeArrangement = true
        toolbar.directionalLayoutMargins = .init(top: 0, leading: 20, bottom: 0, trailing: 10)
        heading.font = InkBotFont.scaled(16, weight: .semibold, like: .headline, cap: 23)
        heading.textColor = InkBotPalette.label
        heading.accessibilityTraits = .header
        toolbar.addArrangedSubview(heading)
        for button in [find, create] {
            button.tintColor = InkBotPalette.tint
            toolbar.addArrangedSubview(button)
            let width = button.widthAnchor.constraint(equalToConstant: 44)
            width.priority = .init(999)
            width.isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        find.setImage(InkGlyph.barImage("magnifyingglass", size: 21), for: .normal)
        find.accessibilityIdentifier = "inkbot.space.find"
        find.addAction(UIAction { [weak self] _ in
            guard let self, self.valid, self.visibleTab == .chats else { return }
            self.searchingChats = true
            self.installToolbar()
            self.search.becomeFirstResponder()
        }, for: .primaryActionTriggered)
        create.accessibilityLabel = String(localized: "inkbot.space.newChat", defaultValue: "New Chat")
        create.accessibilityIdentifier = "inkbot.space.new"
        create.setImage(InkGlyph.barImage("square.and.pencil", size: 22), for: .normal)
        create.addAction(UIAction { [weak self] _ in self?.sessions.create() }, for: .primaryActionTriggered)
        search.searchBarStyle = .minimal
        search.searchTextField.accessibilityIdentifier = "inkbot.space.search"
        search.delegate = self
        search.autocapitalizationType = .none
        search.autocorrectionType = .no
    }

    private func installToolbar() {
        guard let table = space?.tableView else { return }
        guard visibleTab == .chats || visibleTab == .files else { table.tableHeaderView = nil; return }
        let chats = visibleTab == .chats
        search.placeholder = chats ? String(localized: "inkbot.space.search", defaultValue: "Search chats") : String(localized: "Search Files")
        search.text = queries[visibleTab]
        find.accessibilityLabel = search.placeholder
        search.showsCancelButton = chats
        create.isHidden = !sessions.canCreate
        let header: UIView = chats && !searchingChats ? toolbar : search
        header.frame = CGRect(x: 0, y: 0, width: max(table.bounds.width, 320), height: 52)
        table.tableHeaderView = header
    }

    private func changeTab(_ tab: InkSpaceTab) {
        guard let table = space?.tableView else { return }
        if tab != visibleTab {
            positions[visibleTab] = position(in: table)
            search.resignFirstResponder()
        }
        visibleTab = tab
        sessions.showHistory(tab == .chats || tab == .activity)
        installToolbar()
        if tab == .files {
            files.start { [weak self] in
                guard self?.space?.selectedTab == .files else { return }
                self?.reload()
            }
        }
        reload(changingTab: true)
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        if visibleTab == .files { searchBar.setShowsCancelButton(true, animated: !InkBotMotion.reduced) }
    }

    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        if visibleTab == .files { searchBar.setShowsCancelButton(false, animated: !InkBotMotion.reduced) }
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        guard visibleTab == .chats || visibleTab == .files else { return }
        queries[visibleTab] = searchText
        positions[visibleTab] = nil
        reload(changingTab: true)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        search.resignFirstResponder()
        if visibleTab == .chats { searchingChats = false }
        queries[visibleTab] = nil
        positions[visibleTab] = nil
        installToolbar()
        reload(changingTab: true)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }

    private func reload(changingTab: Bool = false) {
        guard let space, !space.switchingChat, !closed else { return }
        guard valid else {
            stop()
            space.leaveSpace(animated: false)
            return
        }
        let bot = agent
        space.update(name: bot?.name ?? chat?.botName ?? String(localized: "Agent"),
                     raw: bot?.head ?? chat?.session.head, profile: profile,
                     accountId: accountID, activity: sessions.activity)
        let modelName: String?
        if let bot, let app { modelName = InkSpaceModel.name(app: app, bot: bot, chat: chat) }
        else { modelName = chat?.menus?.composerModelCard()?.name }
        // The Mac keeps a single identity line. The model lives in Profile and the overflow menu.
        space.setModel(DeviceWord.isMac ? nil : modelName, inChat: chat != nil)
        var entries: [InkSpaceItem]
        switch space.selectedTab {
        case .files: entries = files.rows(filter: queries[.files] ?? "")
        case .profile: entries = profileRows(modelName: modelName) + capabilityRows()
        case .activity: entries = sessions.activityRows(files: files.recentActivity())
        case .chats:
            entries = sessions.rows(filter: queries[.chats] ?? "")
            heading.text = entries.first?.section ?? String(localized: "inkbot.space.chats", defaultValue: "Chats")
            create.isHidden = !sessions.canCreate
        }
        let table = space.tableView
        let anchor = changingTab ? positions[visibleTab] : position(in: table)
        table.tableFooterView = nil
        if entries.isEmpty {
            if space.selectedTab == .files, files.isLoading {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.frame.size.height = 90
                spinner.startAnimating()
                table.tableFooterView = spinner
            } else if space.selectedTab == .files, let message = files.problem {
                entries = [InkSpaceItem(section: "", title: message, detail: String(localized: "Try Again"),
                                        icon: "arrow.clockwise", id: "retry") { [weak self] in self?.files.refresh() }]
            } else {
                let empty = UILabel(frame: CGRect(x: 0, y: 0, width: table.bounds.width, height: 96))
                empty.textColor = InkBotPalette.label2
                empty.font = InkBotFont.preferred(.subheadline)
                empty.textAlignment = .center
                switch space.selectedTab {
                case .activity: empty.text = String(localized: "inkbot.space.quiet", defaultValue: "No recent activity")
                case .chats: empty.text = String(localized: "inkbot.space.noChats", defaultValue: "No matching chats")
                case .files: empty.text = files.rows().isEmpty ? String(localized: "inkbot.space.noFiles", defaultValue: "No files yet") : String(localized: "No Results")
                default: empty.text = String(localized: "Agent")
                }
                table.tableFooterView = empty
            }
        }
        var indices: [String: Int] = [:]
        groups = []
        for item in entries {
            if let index = indices[item.section] { groups[index].append(item) }
            else { indices[item.section] = groups.count; groups.append([item]) }
        }
        table.reloadData()
        if changingTab || (anchor != nil && !table.isDragging && !table.isDecelerating && !table.isTracking) {
            restore(anchor, in: table)
        }
    }

    private func profileRows(modelName: String?) -> [InkSpaceItem] {
        guard DeviceWord.isMac else { return [] }
        // The space header already shows the name and opens nameTapped().
        let section = ""
        var result: [InkSpaceItem] = []
        if let modelName {
            let title = chat == nil ? String(localized: "Default Model") : String(localized: "inkbot.space.sessionModel", defaultValue: "Chat model")
            result.append(InkSpaceItem(section: section, title: title, meta: modelName, icon: "square.stack.3d.up",
                                       id: "model") { [weak self] in self?.space?.onModel?() })
        }
        if let bot = agent {
            let muted = BotMuteCenter.shared.mute(of: bot.id) != nil
            result.append(InkSpaceItem(section: section, title: String(localized: "Notifications"),
                                       meta: muted ? String(localized: "Muted") : String(localized: "On"),
                                       icon: muted ? "bell.slash" : "bell", id: "notifications") { [weak self] in
                guard let self, valid, let bot = agent else { return }
                BotExtras.setMute(bot, BotMuteCenter.shared.mute(of: bot.id) == nil ? .always : .off)
                reload()
            })
        }
        return result
    }

    private func capabilityRows() -> [InkSpaceItem] {
        guard let app, let bot = agent else { return [] }
        let online = app.connection == .ready
        let computer = String(localized: "Computer")
        let agentTitle = DeviceWord.isMac ? String(localized: "inkbot.space.capabilities", defaultValue: "Capabilities") : String(localized: "Agent")
        var result: [InkSpaceItem] = []
        // Re-resolve all services at tap time. Reconnecting can replace the client while
        // the space stays open. A terminal must never use another window's MorePages context.
        func append(_ section: String, _ title: String, _ icon: String, _ id: String, enabled: Bool,
                    run: @escaping @MainActor (InkAgentSpace, AppModel, Bot, InkAgentSpaceController) -> Void) {
            result.append(InkSpaceItem(section: section, title: title, icon: icon, id: id, enabled: enabled) { [weak self] in
                guard let self, self.valid, let app = self.app, let bot = self.agent, let space = self.space else { return }
                run(self, app, bot, space)
            })
        }
        if app.screen?.client.account.id == accountID {
            append(computer, String(localized: "Screen Sharing"), "display", "screen", enabled: true) { owner, app, bot, space in
                guard app.screen?.client.account.id == owner.accountID else { return }
                app.openScreen(bot, from: space)
            }
        }
        if app.browser?.rest.account.id == accountID {
            append(computer, String(localized: "Browser"), "globe", "browser", enabled: online) { owner, app, bot, space in
                guard app.connection == .ready, app.browser?.rest.account.id == owner.accountID else { return }
                app.openBrowser(BrowserScope(profile: bot.id, title: bot.name), from: space)
            }
        }
        if app.client is any GatewayTerminalSockets {
            append(computer, String(localized: "Terminal"), "terminal", "terminal", enabled: online) { owner, app, _, space in
                guard app.connection == .ready, let account = app.account, let client = app.client,
                      client.account.id == owner.accountID, let sockets = client as? any GatewayTerminalSockets else { return }
                let terminal = TerminalViewController(account: account, client: client, sockets: sockets, presented: true)
                Haptics.play(.selection)
                PaneViewer.present(UINavigationController(rootViewController: terminal), from: space)
            }
        }
        if app.capabilities != nil {
            func catalog(_ tab: CapabilitiesTab, icon: String) {
                append(agentTitle, tab.title, icon, tab.rawValue, enabled: online) { owner, app, bot, space in
                    guard app.connection == .ready, app.capabilities != nil else { return }
                    owner.push(CapabilitiesViewController(services: app, profile: bot.id, tab: tab, botLocked: true), in: space)
                }
            }
            catalog(.skills, icon: "puzzlepiece.extension")
            if let store = app.capabilities as? CapabilitiesStore, store.client.account.id == accountID, !bot.hidden {
                append(agentTitle, String(localized: "Memory"), "folder", "memory", enabled: online) { owner, app, bot, space in
                    guard app.connection == .ready, !bot.hidden,
                          let store = app.capabilities as? CapabilitiesStore, store.client.account.id == owner.accountID else { return }
                    let memory = InkBotPromptDeploymentView(services: app, profile: bot.id, templateID: "MEMORY.md",
                                                           title: String(localized: "Memory"))
                    space.present(UIHostingController(rootView: InkBotScaledRoot(memory)), animated: !InkBotMotion.reduced)
                }
            }
            catalog(.tools, icon: "square.grid.2x2")
        }
        return result
    }

    private func menuItems() -> [UIMenuElement] {
        guard valid else { return [] }
        var actions: [UIMenuElement] = []
        func add(_ title: String, _ symbol: String, _ id: String, _ perform: @escaping @MainActor (InkAgentSpace) -> Void) {
            let item = UIAction(title: title, image: InkGlyph.barImage(symbol, size: 19)) { [weak self] _ in
                guard let self, self.valid, let space = self.space, !space.switchingChat,
                      space.navigationController?.topViewController === space, space.presentedViewController == nil else { return }
                perform(self)
            }
            item.accessibilityIdentifier = "inkbot.space." + id
            actions.append(item)
        }
        if DeviceWord.isMac, agent != nil || chat?.menus?.canChooseModel == true {
            add(String(localized: "Model"), "square.stack.3d.up", "model.compact") { $0.space?.onModel?() }
        } else if let title = space?.collapsedModelTitle {
            add(title, "cpu", "model.compact") { $0.space?.onModel?() }
        }
        if canEdit {
            add(String(localized: "inkbot.space.editProfile", defaultValue: "Edit profile"), "pencil", "editProfile") { $0.edit(pictureOnly: false) }
        }
        if chat?.menus?.menuBarRow(.rename) != nil {
            add(String(localized: "Rename Chat"), "square.and.pencil", "current") { owner in
                guard let menus = owner.chat?.menus, let space = owner.space, menus.menuBarRow(.rename) != nil else { return }
                InkTitleDetail.editChat(menus: menus, from: space, prefill: nil)
            }
        }
        if let bot = agent {
            if BotMenuHooks.providers[.memo] != nil, app?.connection == .ready {
                add(String(localized: "Voice Memo"), "mic", "memo") { owner in
                    guard let app = owner.app, let bot = owner.agent, let space = owner.space, app.connection == .ready else { return }
                    let info = BotInfoModel(botId: bot.id, fallback: bot, services: app)
                    info.host = space
                    info.memo()
                }
            }
            let muted = BotMuteCenter.shared.mute(of: bot.id) != nil
            add(muted ? String(localized: "Unmute") : String(localized: "Mute"), muted ? "bell" : "bell.slash", "mute") { owner in
                guard let bot = owner.agent else { return }
                BotExtras.setMute(bot, muted ? .off : .always)
                owner.reload()
            }
            add(String(localized: "Agent Settings"), "gearshape", "settings") { $0.manage() }
        }
        return actions
    }

    private func nameTapped() {
        guard canEdit, let app, let space, let bot = agent else {
            manage(.about)
            return
        }
        InkTitleDetail.renameAgent(app: app, bot: bot, from: space) { [weak self] in self?.reload() }
    }

    private func edit(pictureOnly: Bool = true) {
        guard canEdit, let app, let bot = agent, let space else { manage(.about); return }
        let info = BotInfoController(botId: bot.id, fallback: bot, services: app)
        info.model.source = host
        let editor = EditBotController(info: info, pictureOnly: pictureOnly)
        push(editor, in: space)
    }

    private func manage(_ tab: BotInfoTab = .settings) {
        guard valid, let app, let space, let bot = agent else { return }
        push(Self.settingsPage(app: app, bot: bot, source: host, tab: tab), in: space)
    }

    static func presentSettings(app: AppModel, bot: Bot, from host: UIViewController) {
        guard host.presentedViewController == nil, app.account != nil,
              let current = app.botStore?.bot(named: bot.id) else { return }
        let page = settingsPage(app: app, bot: current, source: host, tab: .settings)
        let nav = MenusSheet.wrap(page, title: String(localized: "Agent Settings"))
        nav.sheetPresentationController?.detents = [.large()]
        NavigationFeedback.install(on: nav)
        SheetEditGuard.install(on: nav)
        host.present(nav, animated: !InkBotMotion.reduced)
    }

    private static func settingsPage(app: AppModel, bot: Bot, source: UIViewController?, tab: BotInfoTab) -> UIViewController {
        let model = BotInfoModel(botId: bot.id, fallback: bot, services: app)
        model.source = source
        model.tab = tab
        model.online = app.connection == .ready
        let accountID = app.account?.id
        let settings = SpaceSettings(model: model) { [weak app, weak model] in
            guard let app, let model, let accountID, app.account?.id == accountID, app.botEditing?.isReadOnly == false,
                  let bot = app.botStore?.bot(named: model.botId), let page = model.host,
                  let nav = page.navigationController, nav.topViewController === page else { return }
            let info = BotInfoController(botId: bot.id, fallback: bot, services: app)
            info.model.source = model.source
            nav.pushViewController(EditBotController(info: info), animated: !InkBotMotion.reduced)
        }
        let page = UIHostingController(rootView: InkBotScaledRoot(settings))
        model.host = page
        page.title = tab == .settings ? String(localized: "Agent Settings") : tab.title
        return page
    }

    private func push(_ page: UIViewController, in space: InkAgentSpaceController) {
        guard let nav = space.navigationController, nav.topViewController === space else { return }
        nav.setNavigationBarHidden(false, animated: false)
        page.navigationItem.largeTitleDisplayMode = .never
        nav.pushViewController(page, animated: !InkBotMotion.reduced)
    }

    func numberOfSections(in tableView: UITableView) -> Int { groups.count }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { groups[section].count }
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        firstHeaderInToolbar(section) || groups[section][0].section.isEmpty ? .leastNormalMagnitude : UITableView.automaticDimension
    }
    private func firstHeaderInToolbar(_ section: Int) -> Bool {
        visibleTab == .chats && section == 0 && !searchingChats
    }
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        if firstHeaderInToolbar(section) { return nil }
        let text = groups[section][0].section
        guard !text.isEmpty else { return nil }
        let label = UILabel()
        label.text = text
        label.accessibilityTraits.insert(.header)
        label.font = InkBotFont.scaled(16, weight: .semibold, like: .headline)
        label.textColor = InkBotPalette.label
        label.numberOfLines = 0
        let holder = UIView()
        label.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 21),
            label.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -20),
            label.topAnchor.constraint(equalTo: holder.topAnchor, constant: section == 0 ? 10 : 22),
            label.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -7)
        ])
        return holder
    }
    func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "entry", for: path) as! SpaceCell
        cell.configure(groups[path.section][path.row], opensDetail: space?.selectedTab == .profile,
                       first: path.row == 0, last: path.row == groups[path.section].count - 1)
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard valid, groups.indices.contains(path.section), groups[path.section].indices.contains(path.row) else { return }
        let row = groups[path.section][path.row]
        guard row.enabled else { return }
        guard let space, !space.switchingChat, space.presentedViewController == nil,
              space.navigationController?.topViewController === space,
              space.navigationController?.isBeingDismissed == false else { return }
        row.action()
    }
}

private struct SpaceSettings: View {
    @Bindable var model: BotInfoModel
    let edit: () -> Void
    var body: some View {
        List {
            Group {
                switch model.tab {
                case .settings:
                    if model.editing?.isReadOnly == false {
                        Section {
                            NavRow(title: String(localized: "Edit Bot"), systemImage: "pencil", action: edit)
                                .accessibilityIdentifier("inkbot.space.editBot")
                                .disabled(!model.online)
                        }
                    }
                    Section {
                        NavRow(title: String(localized: "About"), systemImage: "info.circle") { show(.about) }
                        NavRow(title: String(localized: "Model"), systemImage: "square.stack.3d.up") { show(.brain) }
                        if model.soulAvailable && model.editing?.isReadOnly == false {
                            NavRow(title: String(localized: "inkbot.space.preferences", defaultValue: "Communication preferences"),
                                   systemImage: "heart") { model.openSoul() }.disabled(!model.online)
                        }
                    }
                    ForEach(Array(BotInfoHooks.afterConversations.enumerated()), id: \.offset) { _, make in
                        if let host = model.host, let view = make(model.bot, host) { view }
                    }
                    BotInfoSettingsTab(model: model)
                case .brain: BotInfoModelSection(model: model)
                default: BotInfoAboutTab(model: model)
                }
            }.inkBotMacSettingsRowInsets()
        }
        .inkBotGroupedPage()
        .inkBotSettingsList()
        .task {
            if model.tab != .about && model.online { await model.loadContextWindow() }
        }
    }

    private func show(_ tab: BotInfoTab) {
        guard let host = model.host, let nav = host.navigationController, nav.topViewController === host else { return }
        let detail = BotInfoModel(botId: model.botId, fallback: model.bot, services: model.services)
        detail.source = model.source
        detail.online = model.services.connection == .ready
        detail.tab = tab
        let page = UIHostingController(rootView: InkBotScaledRoot(SpaceSettings(model: detail, edit: edit)))
        detail.host = page
        page.title = tab == .brain ? String(localized: "Model") : tab.title
        nav.pushViewController(page, animated: !InkBotMotion.reduced)
    }
}

private final class SpaceCell: UITableViewCell {
    private let tile = UIImageView()
    private lazy var tileWidth = tile.widthAnchor.constraint(equalToConstant: 36)
    private lazy var tileHeight = tile.heightAnchor.constraint(equalToConstant: 36)
    private var artwork: InkSpaceArt?
    private let hairline = UIView()
    #if targetEnvironment(macCatalyst)
    private let lead = UIView()
    private let trail = UIView()
    #endif
    private let title = UILabel()
    private let detail = UILabel()
    private let time = UILabel()
    private let words = UIStackView()
    private let stack = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = InkAgentSpaceController.surface
        title.textColor = InkBotPalette.label
        detail.textColor = InkBotPalette.label2
        time.textColor = InkBotPalette.label2
        tile.contentMode = .scaleAspectFit
        hairline.backgroundColor = InkBotPalette.separator
        contentView.addSubview(hairline)
        #if targetEnvironment(macCatalyst)
        for line in [lead, trail] {
            line.backgroundColor = InkBotPalette.separator
            line.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(line)
        }
        #endif
        words.axis = .vertical
        words.spacing = 3
        words.alignment = .fill
        words.addArrangedSubview(title)
        words.addArrangedSubview(detail)
        stack.spacing = 12
        stack.alignment = .center
        stack.addArrangedSubview(words)
        stack.addArrangedSubview(time)
        time.setContentHuggingPriority(.required, for: .horizontal)
        contentView.addSubview(tile)
        contentView.addSubview(stack)
        for view in [tile, stack, hairline] { view.translatesAutoresizingMaskIntoConstraints = false }
        let gap = stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor)
        gap.priority = .defaultHigh
        let minimum = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 64)
        minimum.priority = .init(999)
        NSLayoutConstraint.activate([
            hairline.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),
            hairline.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            tile.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            tile.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            tileWidth, tileHeight,
            stack.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 12), gap,
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 11),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -11),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor), minimum
        ])
        #if targetEnvironment(macCatalyst)
        NSLayoutConstraint.activate([
            lead.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            trail.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            lead.widthAnchor.constraint(equalToConstant: 1),
            trail.widthAnchor.constraint(equalToConstant: 1),
            lead.topAnchor.constraint(equalTo: contentView.topAnchor),
            lead.bottomAnchor.constraint(equalTo: tile.topAnchor, constant: -3),
            trail.topAnchor.constraint(equalTo: tile.bottomAnchor, constant: 3),
            trail.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        #endif
        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self]) { (cell: SpaceCell, _) in
            cell.typography()
        }
        registerForTraitChanges([ThemeGenerationTrait.self, UITraitUserInterfaceStyle.self, UITraitDisplayScale.self,
                                 UITraitAccessibilityContrast.self]) { (cell: SpaceCell, _) in
            if let art = cell.artwork { cell.tile.image = art.image(in: cell.traitCollection) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func typography() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        stack.axis = large ? .vertical : .horizontal
        stack.alignment = large ? .leading : .center
        stack.spacing = large ? 4 : 12
        title.font = InkBotFont.scaled(16, weight: .medium, like: .body)
        detail.font = InkBotFont.scaled(14, like: .subheadline)
        time.font = InkBotFont.scaled(13, like: .footnote)
        title.numberOfLines = large || accessibilityIdentifier == "inkbot.space.current" ? 0 : 2
        detail.numberOfLines = large ? 0 : 1
    }
    func configure(_ item: InkSpaceItem, opensDetail: Bool, first: Bool, last: Bool) {
        accessibilityIdentifier = item.id
        accessibilityLabel = [item.title, item.detail, item.meta].compactMap { $0 }.joined(separator: ", ")
        time.setContentCompressionResistancePriority(item.id == "inkbot.space.model" ? .defaultLow : .required, for: .horizontal)
        title.text = item.title
        title.lineBreakMode = item.id.hasPrefix("inkbot.space.file.") ? .byTruncatingMiddle : .byTruncatingTail
        detail.text = item.detail
        detail.isHidden = item.detail?.isEmpty != false
        time.text = item.meta
        time.isHidden = item.meta?.isEmpty != false
        #if targetEnvironment(macCatalyst)
        let timeline = item.isActivity
        if timeline && item.fileName != nil { title.lineBreakMode = .byTruncatingMiddle }
        if (words.arrangedSubviews.first === detail) != timeline {
            words.removeArrangedSubview(detail)
            words.insertArrangedSubview(detail, at: timeline ? 0 : 1)
        }
        lead.isHidden = !timeline || first
        trail.isHidden = !timeline || last
        hairline.isHidden = timeline || last
        #else
        hairline.isHidden = last
        #endif
        configureArtwork(item, opensDetail: opensDetail)
        accessibilityTraits = item.enabled ? .button : .staticText
        selectionStyle = item.enabled ? .default : .none
        accessoryType = opensDetail && item.enabled ? .disclosureIndicator : .none
        typography()
    }

    private func configureArtwork(_ item: InkSpaceItem, opensDetail: Bool) {
        tileWidth.constant = item.fileName == nil ? 36 : 38
        tileHeight.constant = item.fileName == nil ? 36 : 48
        #if targetEnvironment(macCatalyst)
        if let glyph = item.activityGlyph {
            artwork = nil
            tile.contentMode = .center
            tile.tintColor = InkBotPalette.label2
            tile.image = glyph
            return
        }
        #endif
        tile.contentMode = .scaleAspectFit
        tile.tintColor = InkBotPalette.tint
        if opensDetail {
            artwork = nil
            tile.image = InkGlyph.barImage(item.icon)
            tile.contentMode = .center
        } else if let file = item.fileImage {
            artwork = nil
            tile.image = file
        } else {
            let art = InkSpaceArt(topic: item.topic, icon: item.icon, key: item.artKey)
            artwork = art
            tile.image = art.image(in: traitCollection)
        }
    }
}
