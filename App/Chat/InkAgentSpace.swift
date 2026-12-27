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
    let topic: InkSpaceTopic?
    let artKey: String?
    let enabled: Bool
    let id: String
    let action: () -> Void

    init(section: String, title: String, detail: String? = nil, meta: String? = nil,
         icon: String, fileName: String? = nil,
         topic: InkSpaceTopic? = nil, artKey: String? = nil, id: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.section = section
        self.title = title
        self.detail = detail
        self.meta = meta
        self.icon = icon
        self.enabled = enabled
        self.fileName = fileName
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
    private var visibleTab = 0
    private var positions: [Int: ReadingPosition] = [:]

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
    private var valid: Bool { !closed && host != nil && app?.account?.id == accountID }
    private var canEdit: Bool {
        valid && agent != nil && app?.botEditing?.isReadOnly == false && app?.account?.isOpenClaw == false
    }

    static func present(app: AppModel, screen: ChatViewController, history: Bool = false) {
        guard let account = app.account, let live = screen.session as? LiveChatSession,
              live.account.id == account.id, screen.presentedViewController == nil else { return }
        let source = InkAgentSpace(app: app, host: screen, account: account.id,
                                   profile: live.profile, chat: screen,
                                   sessions: InkSpaceSessions(app: app, screen: screen),
                                   files: InkSpaceFiles(app: app, screen: screen))
        source.show(tab: history ? 1 : 0)
    }

    static func present(app: AppModel, bot: Bot, from host: UIViewController, history: Bool = false) {
        guard let account = app.account, host.presentedViewController == nil,
              app.botStore?.bot(named: bot.id) != nil else { return }
        let source = InkAgentSpace(app: app, host: host, account: account.id,
                                   profile: bot.id, chat: nil,
                                   sessions: InkSpaceSessions(app: app, bot: bot, from: host),
                                   files: InkSpaceFiles(app: app, bot: bot, from: host))
        source.show(tab: history ? 1 : 3)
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

    private func show(tab: Int) {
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
        search.searchBarStyle = .minimal
        search.searchTextField.accessibilityIdentifier = "inkbot.space.search"
        search.placeholder = String(localized: "inkbot.space.search", defaultValue: "Search chats")
        search.delegate = self
        search.autocapitalizationType = .none
        search.autocorrectionType = .no
        page.onClose = { [weak self] in self?.stop() }
        page.onAppear = { [weak self] in self?.reload() }
        page.onName = { [weak self] in self?.nameTapped() }
        page.onPhoto = { [weak self] in self?.edit() }
        page.onMore = { [weak self] in self?.manage() }
        page.onActivity = { [weak self] in self?.sessions.openActivity() }
        page.onTab = { [weak self] in self?.changeTab($0) }
        sessions.start { [weak self] in self?.reload() }
        if tab == 0 { reload() } else { page.selectTab(tab) }
        page.show(from: host)
    }

    private func stop() {
        guard !closed else { return }
        closed = true
        sessions.stop()
        files.stop()
    }

    private func changeTab(_ tab: Int) {
        guard let table = space?.tableView else { return }
        positions[visibleTab] = position(in: table)
        visibleTab = tab
        sessions.showHistory(tab == 1)
        if tab == 1 {
            search.frame = CGRect(x: 0, y: 0, width: table.bounds.width, height: 54)
            table.tableHeaderView = search
        } else {
            table.tableHeaderView = nil
        }
        if tab == 2 {
            files.start { [weak self] in
                guard self?.space?.selectedTab == 2 else { return }
                self?.reload()
            }
        }
        reload(changingTab: true)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        guard visibleTab == 1 else { return }
        positions[visibleTab] = nil
        reload(changingTab: true)
    }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }

    private func reload(changingTab: Bool = false) {
        guard let space, !space.switchingChat, !closed else { return }
        guard valid else {
            stop()
            space.navigationController?.dismiss(animated: false)
            return
        }
        let bot = agent
        space.update(name: bot?.name ?? chat?.botName ?? String(localized: "Agent"),
                     raw: bot?.head ?? chat?.session.head, profile: profile,
                     accountId: accountID, activity: sessions.activity)
        var entries: [InkSpaceItem]
        switch space.selectedTab {
        case 2: entries = files.rows()
        case 3: entries = profileRows()
        default: entries = sessions.rows(tab: space.selectedTab, filter: search.text ?? "")
        }
        let table = space.tableView
        let anchor = changingTab ? positions[visibleTab] : position(in: table)
        table.tableFooterView = nil
        if entries.isEmpty {
            if space.selectedTab == 2, files.isLoading {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.frame.size.height = 90
                spinner.startAnimating()
                table.tableFooterView = spinner
            } else if space.selectedTab == 2, let message = files.problem {
                entries = [InkSpaceItem(section: "", title: message, detail: String(localized: "Try Again"),
                                        icon: "arrow.clockwise", id: "retry") { [weak self] in self?.files.refresh() }]
            } else {
                let empty = UILabel(frame: CGRect(x: 0, y: 0, width: table.bounds.width, height: 96))
                empty.textColor = InkBotPalette.label2
                empty.font = InkBotFont.preferred(.subheadline)
                empty.textAlignment = .center
                switch space.selectedTab {
                case 0: empty.text = String(localized: "inkbot.space.quiet", defaultValue: "No recent activity")
                case 1: empty.text = String(localized: "inkbot.space.noChats", defaultValue: "No matching chats")
                case 2: empty.text = String(localized: "inkbot.space.noFiles", defaultValue: "No files yet")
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

    private func profileRows() -> [InkSpaceItem] {
        var rows: [InkSpaceItem] = []
        let agentTitle = String(localized: "Agent")
        if let bot = agent {
            if canEdit {
                rows.append(InkSpaceItem(section: agentTitle, title: String(localized: "Name"), meta: bot.name,
                                         icon: "InkSpacePerson", id: "renameAgent") { [weak self] in self?.nameTapped() })
                rows.append(InkSpaceItem(section: agentTitle, title: String(localized: "inkbot.space.avatar", defaultValue: "Avatar"),
                                         icon: "InkSpacePhoto", id: "edit") { [weak self] in self?.edit() })
                if let app, app.gateway != nil {
                    rows.append(InkSpaceItem(section: agentTitle, title: String(localized: "inkbot.space.preferences", defaultValue: "Communication preferences"),
                                             icon: "InkSpaceHeart", id: "preferences") { [weak self] in
                        guard let self, self.canEdit, let app = self.app, let space = self.space, let bot = self.agent else { return }
                        let model = BotInfoModel(botId: bot.id, fallback: bot, services: app)
                        model.host = space
                        guard model.soulAvailable else { return }
                        space.navigationController?.setNavigationBarHidden(false, animated: false)
                        model.openSoul()
                    })
                }
            } else {
                rows.append(InkSpaceItem(section: agentTitle, title: bot.name, detail: app?.botEditing?.botDescription(bot),
                                         icon: "InkSpacePerson", id: "about") { [weak self] in self?.manage(.about) })
            }
        }
        if let chat {
            let section = String(localized: "inkbot.space.current", defaultValue: "Current chat")
            let title = (chat.inkSpaceSessionTitle ?? chat.session.title).trimmingCharacters(in: .whitespacesAndNewlines)
            rows.append(InkSpaceItem(section: section, title: title.isEmpty ? chat.botName : title,
                                     icon: "InkSpaceTalk", id: "current", enabled: chat.menus?.menuBarRow(.rename) != nil) { [weak self] in
                guard let self, let space = self.space, let menus = self.chat?.menus else { return }
                InkTitleDetail.editChat(menus: menus, from: space, prefill: nil)
            })
            if let card = chat.menus?.composerModelCard() {
                rows.append(InkSpaceItem(section: section, title: String(localized: "Model"), detail: card.name,
                                         icon: "InkSpaceLayers", id: "model") { [weak self, weak chat] in
                    guard let space = self?.space else { return }
                    chat?.menus?.presentModelPanel(from: space)
                })
            }
        }
        return rows
    }

    private func nameTapped() {
        guard canEdit, let app, let space, let bot = agent else {
            space?.selectTab(3)
            return
        }
        InkTitleDetail.renameAgent(app: app, bot: bot, from: space) { [weak self] in self?.reload() }
    }

    private func edit() {
        guard canEdit, let app, let bot = agent, let space else { manage(.about); return }
        let info = BotInfoController(botId: bot.id, fallback: bot, services: app)
        info.model.source = host
        let editor = EditBotController(info: info, pictureOnly: true)
        push(editor, in: space)
    }

    private func manage(_ tab: BotInfoTab = .settings) {
        guard valid, let app, let space, let bot = agent else { space?.selectTab(3); return }
        let model = BotInfoModel(botId: bot.id, fallback: bot, services: app)
        model.source = host
        model.tab = tab
        model.online = app.connection == .ready
        let settings = SpaceSettings(model: model) { [weak self, weak model] in
            guard let self, self.canEdit, let app = self.app, let bot = self.agent,
                  let page = model?.host, let nav = page.navigationController,
                  nav.topViewController === page else { return }
            let info = BotInfoController(botId: bot.id, fallback: bot, services: app)
            info.model.source = self.host
            nav.pushViewController(EditBotController(info: info), animated: !InkBotMotion.reduced)
        }
        let page = UIHostingController(rootView: InkBotScaledRoot(settings))
        model.host = page
        page.title = tab.title
        push(page, in: space)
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
        groups[section][0].section.isEmpty ? .leastNormalMagnitude : UITableView.automaticDimension
    }
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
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
        cell.configure(groups[path.section][path.row], opensDetail: space?.selectedTab == 3,
                       last: path.row == groups[path.section].count - 1)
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
                    if !model.isOpenClaw, model.editing?.isReadOnly == false {
                        Section {
                            NavRow(title: String(localized: "Edit Bot"), systemImage: "pencil", action: edit)
                                .accessibilityIdentifier("inkbot.space.editBot")
                                .disabled(!model.online)
                        }
                    }
                    BotInfoSettingsTab(model: model)
                default: BotInfoAboutTab(model: model)
                }
            }.inkBotMacSettingsRowInsets()
        }
        .inkBotGroupedPage()
        .inkBotSettingsList()
    }
}

private final class SpaceCell: UITableViewCell {
    private let tile = UIImageView()
    private var artwork: InkSpaceArt?
    private let hairline = UIView()
    private let title = UILabel()
    private let detail = UILabel()
    private let time = UILabel()
    private let words = UIStackView()
    private let stack = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = InkBotPalette.page
        title.textColor = InkBotPalette.label
        detail.textColor = InkBotPalette.label2
        time.textColor = InkBotPalette.label2
        tile.contentMode = .scaleAspectFit
        hairline.backgroundColor = InkBotPalette.separator
        contentView.addSubview(hairline)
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
            tile.widthAnchor.constraint(equalToConstant: 36), tile.heightAnchor.constraint(equalToConstant: 36),
            stack.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 12), gap,
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 11),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -11),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor), minimum
        ])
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
    func configure(_ item: InkSpaceItem, opensDetail: Bool, last: Bool) {
        accessibilityIdentifier = item.id
        accessibilityLabel = [item.title, item.detail, item.meta].compactMap { $0 }.joined(separator: ", ")
        time.setContentCompressionResistancePriority(item.id == "inkbot.space.renameAgent" ? .defaultLow : .required, for: .horizontal)
        title.text = item.title
        title.lineBreakMode = item.id.hasPrefix("inkbot.space.file.") ? .byTruncatingMiddle : .byTruncatingTail
        detail.text = item.detail
        detail.isHidden = item.detail?.isEmpty != false
        time.text = item.meta
        time.isHidden = item.meta?.isEmpty != false
        hairline.isHidden = last
        if let name = item.fileName, let file = InkSpaceFileArt.image(for: name) {
            artwork = nil
            tile.image = file
        } else {
            let art = InkSpaceArt(topic: item.topic, icon: item.icon, key: item.artKey)
            artwork = art
            tile.image = art.image(in: traitCollection)
        }
        accessibilityTraits = item.enabled ? .button : .staticText
        selectionStyle = item.enabled ? .default : .none
        accessoryType = opensDetail && item.enabled ? .disclosureIndicator : .none
        typography()
    }
}
