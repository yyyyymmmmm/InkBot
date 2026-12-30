import UIKit

/// Measured from the top of the safe area, just like the native navigation bar.
/// The gap below a collapsed row keeps scrolling content clear of its glass.
enum InkBotHeaderMetrics {
    static let action: CGFloat = 44
    static let searchGap: CGFloat = 10
    static let phoneListHeight = action + searchGap + action
    static let avatar: CGFloat = 52
    static let bird = CGSize(width: 64, height: 48)
    static let overlap: CGFloat = 2
    static let compactAvatar: CGFloat = 32
    static let compactInset = (action - compactAvatar) / 2
    static let phoneChatHeight = action + 2 * compactInset
    static let phoneNameGap: CGFloat = 8
    static let phonePickerTrailing: CGFloat = 28
    static let platePadding: CGFloat = 12
    static let plate: CGFloat = 30
    static let expandedIdentity = avatar - overlap + plate
    static let activePlate: CGFloat = 48

    static func chatHeight(compact: Bool, active: Bool) -> CGFloat {
        height(compact: compact) + (active && !compact ? activePlate - plate : 0)
    }

    static func height(compact: Bool) -> CGFloat { compact ? 52 : expandedIdentity + 4 }
}

/// A page scoped to a single agent. A locked destination keeps the same context
/// without a chevron, an action or a misleading VoiceOver button trait.
@MainActor enum AgentScopeTitle {
    static func update(_ button: UIButton, title: String, name: String, menu: UIMenu?) {
        let canSwitch = menu != nil
        if button.configuration == nil {
            button.registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self,
                                            UITraitLegibilityWeight.self]) { (button: UIButton, _) in
                button.setNeedsUpdateConfiguration()
            }
            button.addInteraction(UILargeContentViewerInteraction())
        }
        button.showsLargeContentViewer = true
        button.largeContentTitle = title + " · " + name
        let configure: UIButton.ConfigurationUpdateHandler = { button in
            button.configuration = style(title: title, name: name, canSwitch: canSwitch,
                                         category: button.traitCollection.preferredContentSizeCategory)
        }
        configure(button)
        button.configurationUpdateHandler = configure
        button.titleLabel?.numberOfLines = 1
        button.subtitleLabel?.numberOfLines = 1
        button.menu = menu
        button.accessibilityLabel = title
        button.isPointerInteractionEnabled = canSwitch
        button.showsMenuAsPrimaryAction = canSwitch
        button.isUserInteractionEnabled = canSwitch
        button.accessibilityTraits = canSwitch ? [.button, .header] : [.header, .staticText]
        button.accessibilityValue = name
        button.accessibilityHint = canSwitch ? String(localized: "Switch Agent") : nil
        button.sizeToFit()
    }

    private static func style(title: String, name: String, canSwitch: Bool, category: UIContentSizeCategory) -> UIButton.Configuration {
        // Both lines share a fixed navigation bar. Spend padding on larger type first,
        // including when the theme's scale is already larger than the standard size.
        let heading = InkBotFont.scaled(17, weight: .semibold, like: .headline, category: category)
        let detail = InkBotFont.scaled(12, weight: .medium, like: .caption1, category: category)
        let titleFont = heading.pointSize > 19 ? heading.withSize(19) : heading
        let nameFont = detail.pointSize > 14 ? detail.withSize(14) : detail
        var style = UIButton.Configuration.plain()
        style.titleAlignment = .center
        style.titlePadding = 1
        let room = InkBotHeaderMetrics.action - ceil(titleFont.lineHeight) - ceil(nameFont.lineHeight) - style.titlePadding
        let inset = max(0, room / 2)
        style.contentInsets = .init(top: inset, leading: 4, bottom: inset, trailing: 4)
        style.attributedTitle = AttributedString(title, attributes: AttributeContainer()
            .font(titleFont).foregroundColor(InkBotPalette.label))
        style.titleLineBreakMode = .byTruncatingTail
        let subtitle = NSMutableAttributedString(string: name, attributes: [
            .font: nameFont, .foregroundColor: InkBotPalette.label2
        ])
        if canSwitch {
            let mark = NSTextAttachment()
            let symbol = UIImage.SymbolConfiguration(pointSize: nameFont.pointSize * 2 / 3, weight: .semibold)
            mark.image = UIImage(systemName: "chevron.down", withConfiguration: symbol)?
                .withTintColor(InkBotPalette.label2, renderingMode: .alwaysOriginal)
            subtitle.append(NSAttributedString(string: " ", attributes: [.font: nameFont]))
            subtitle.append(NSAttributedString(attachment: mark))
        }
        style.attributedSubtitle = AttributedString(subtitle)
        // Keep a distinguishing suffix and the menu chevron visible on narrow screens.
        style.subtitleLineBreakMode = .byTruncatingMiddle
        return style
    }
}

/// Offset the glyph inside the hit area without moving its menu anchor.
@MainActor private final class InkBotToolButton: UIButton {
    var symbolOffset: CGFloat = 0 {
        didSet { if oldValue != symbolOffset { setNeedsLayout() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView?.center.x = bounds.midX + symbolOffset
    }
}

/// Shared by the four primary lists in a single-column window. Split panes keep their own toolbar.
/// Only presentation lives here. BotFaces, the roster and each page's native actions remain authoritative.
@MainActor final class InkBotHeader: UIView {
    private static let attached = NSHashTable<InkBotHeader>.weakObjects()
    private static var lastProfile: [String: String] = [:]

    static func currentBot(in services: any AppServices) -> Bot? {
        guard let account = services.account?.id else { return nil }
        let roster = services.bots.filter { !$0.hidden }
        if let id = lastProfile[account], let current = roster.first(where: { $0.id == id }) {
            return current
        }
        return roster.first { $0.id == "default" } ?? roster.first
    }

    @discardableResult static func note(profile: String, in services: any AppServices) -> Bool {
        guard let account = services.account?.id, lastProfile[account] != profile else { return false }
        lastProfile[account] = profile
        refresh(in: services)
        return true
    }

    static func refresh(in services: any AppServices, listsOnly: Bool = false) {
        for header in attached.allObjects where header.services === services {
            if header.showing { header.refreshIdentity() }
            guard !listsOnly else { continue }
            // The source list is covered while its chat is on top. Refresh that destination too,
            // including when its capsule was absent while the roster loaded.
            for chat in header.host?.navigationController?.viewControllers.compactMap({ $0 as? ChatViewController }) ?? [] {
                chat.refreshInkIdentity()
            }
        }
    }

    static func searchChanged(on host: UIViewController) {
        guard let header = attached.allObjects.first(where: { $0.host === host }) else { return }
        header.layout()
        // The list owns its category band and top inset. Reflow them when
        // search enters or exits, even when there is no change to the results.
        host.viewIfLoaded?.setNeedsLayout()
    }

    static func prepareDestination(_ page: UIViewController, in navigation: UINavigationController, animated: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let root = navigation.viewControllers.first,
              let header = attached.allObjects.first(where: { $0.host === root }) else { return }
        if page === root {
            header.layout(animated: animated)
        } else if navigation.isNavigationBarHidden && navigation.viewControllers.count == 2 {
            navigation.setNavigationBarHidden(false, animated: animated)
        }
    }

    static func sourceCompact(in navigation: UINavigationController) -> Bool? {
        guard !DeviceWord.isMac, let source = navigation.viewControllers.first,
              let tabs = source.tabBarController as? MainTabController, tabs.split?.isDouble != true,
              let header = attached.allObjects.first(where: { $0.host === source }),
              header.phone || source.navigationItem.searchController == nil, !header.usesNativeBar else { return nil }
        return header.tight
    }

    var activeBotID: String? { Self.currentBot(in: services)?.id }
    var usesNativeBar = false {
        didSet { if oldValue != usesNativeBar { host?.viewIfLoaded?.setNeedsLayout() } }
    }

    private weak var host: UIViewController?
    private weak var scroll: UIScrollView?
    private let services: any AppServices
    private let reservesInset: Bool
    private var showing = false
    private var collapsed = false
    private var returningToTop = false
    private var startTranslation: CGFloat = 0
    private var layingOut = false
    private var adjustingScroll = false
    private var parkedBarActions: [UIBarButtonItem]?
    private var parkedLeftItems: [UIBarButtonItem]?
    private var parkedSubtitle: String?
    private var parkedLargeSubtitle: UIView?
    private let titleCover = UIView()
    private var parkedTitleView: UIView?
    private var coveringTitle = false

    static func showsAction(_ item: UIBarButtonItem, on host: UIViewController) -> Bool {
        attached.allObjects.contains { header in
            header.host === host && (header.phone ? !header.usesNativeBar :
                header.showing && header.parkedBarActions?.contains { $0 === item } == true)
        }
    }

    /// The custom header is on screen, so the system item must stay empty.
    static func claimsNativeChrome(on host: UIViewController) -> Bool {
        attached.allObjects.contains { $0.host === host && !$0.isHidden && !$0.usesNativeBar }
    }

    func rememberSubtitle(_ subtitle: String?) {
        guard !isHidden else { return }
        parkedSubtitle = (subtitle?.isEmpty == false) ? subtitle : nil
        if host?.navigationItem.subtitle != nil { host?.navigationItem.subtitle = nil }
    }

    private func rememberLargeSubtitle(_ view: UIView?) {
        guard !isHidden else { return }
        parkedSubtitle = nil
        parkedLargeSubtitle = view
        if host?.navigationItem.largeSubtitleView != nil { host?.navigationItem.largeSubtitleView = nil }
    }

    static func parkLargeSubtitle(_ view: UIView?, on host: UIViewController) {
        attached.allObjects.first { $0.host === host }?.rememberLargeSubtitle(view)
    }

    /// A page rebuilt its bar buttons. They stay parked so a later search or split can show the new ones.
    func replaceParkedRightItems(_ items: [UIBarButtonItem]) {
        guard !isHidden else { return }
        parkedBarActions = items.isEmpty ? nil : items
        if host?.navigationItem.rightBarButtonItems?.isEmpty == false {
            host?.navigationItem.setRightBarButtonItems(nil, animated: false)
        }
    }

    private func syncNativeChrome(enabled: Bool) {
        guard let item = host?.navigationItem else { return }
        if enabled {
            if let actions = item.rightBarButtonItems, !actions.isEmpty {
                parkedBarActions = actions
                item.setRightBarButtonItems(nil, animated: false)
            }
            if let left = item.leftBarButtonItems, !left.isEmpty {
                parkedLeftItems = left
                item.setLeftBarButtonItems(nil, animated: false)
            }
            if let subtitle = item.subtitle, !subtitle.isEmpty {
                parkedSubtitle = subtitle
                item.subtitle = nil
            }
            if let view = item.largeSubtitleView {
                parkedLargeSubtitle = view
                item.largeSubtitleView = nil
            }
            // Keep `title`: the next page's Back button and VoiceOver use it. An empty title view hides the words.
            if item.titleView !== titleCover {
                parkedTitleView = item.titleView
                coveringTitle = true
                item.titleView = titleCover
            }
            if item.subtitleView != nil { item.subtitleView = nil }
            if item.titleMenuProvider != nil { item.titleMenuProvider = nil }
        } else {
            if let actions = parkedBarActions {
                parkedBarActions = nil
                if item.rightBarButtonItems?.isEmpty != false {
                    item.setRightBarButtonItems(actions, animated: false)
                }
            }
            if let left = parkedLeftItems {
                parkedLeftItems = nil
                if item.leftBarButtonItems?.isEmpty != false {
                    item.setLeftBarButtonItems(left, animated: false)
                }
            }
            if coveringTitle {
                coveringTitle = false
                if item.titleView === titleCover { item.titleView = parkedTitleView }
                parkedTitleView = nil
            }
            if let subtitle = parkedSubtitle {
                parkedSubtitle = nil
                if item.subtitle == nil { item.subtitle = subtitle }
            }
            if let view = parkedLargeSubtitle {
                parkedLargeSubtitle = nil
                if item.largeSubtitleView == nil { item.largeSubtitleView = view }
            }
        }
    }
    private var reserved: CGFloat = 0
    private var addItem: UIBarButtonItem?
    private var secondaryItem: UIBarButtonItem?
    private let toolsGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    // The drawer snapshots the page on touch-up. Keep native glass separate
    // so its interactive magnification cannot be frozen in the moving page.
    private let menuGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let menuButton = UIButton(type: .system)
    private(set) lazy var inboxDot = DrawerInboxDot(button: menuButton)
    private let heading = UILabel()
    private let searchButton: UIButton = UIDevice.current.userInterfaceIdiom == .phone
        ? UIButton(type: .system) : InkBotToolButton(type: .system)
    private var pageAction: UIButton?
    private let openSearch: () -> Void
    private weak var sourceMenu: UIMenu?
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private(set) var addButton = UIButton(type: .system)
    private(set) var secondaryButton = UIButton(type: .system)
    private lazy var identity = InkBotIdentityButton(listAccessories: InkBotListIdentityAccessories())
    var arrivalAvatar: UIView? { phone || isHidden || identity.faceHidden ? nil : identity.avatar }
    private var gatewaySwitcher: GatewayTitleSwitcher?
    private let titleText: String
    init(host: UIViewController, services: any AppServices, scrollView: UIScrollView?,
         title: String, search: @escaping () -> Void, add: UIBarButtonItem?, secondary: UIBarButtonItem?,
         reservesInset: Bool = true, phoneTitleID: String = "inkbot.pageTitle") {
        self.host = host
        self.services = services
        self.scroll = scrollView
        self.openSearch = {
            SpringRowPan.dismissAll()
            search()
        }
        self.reservesInset = reservesInset
        self.titleText = title
        super.init(frame: .zero)
        isHidden = true
        backgroundColor = .clear
        accessibilityIdentifier = "inkbot.header"
        host.view.addSubview(self)
        if let scrollView, !DeviceWord.isMac {
            InkBotScrollEdges.prepare(scrollView)
            host.setContentScrollView(scrollView, for: .bottom)
            // Wrapped lists already own a top edge including their filter chips.
            if !ListBarAppearance.useSystemEdges(around: scrollView) {
                InkBotScrollEdges.attach(.top, to: self, scrolling: scrollView)
            }
        }
        // Phones keep one title row throughout scrolling. In adaptive layouts,
        // observe the finger even if a short list springs back to its origin.
        scrollView?.alwaysBounceVertical = true
        if !phone {
            scrollView?.panGestureRecognizer.addTarget(self, action: #selector(trackPan(_:)))
            addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(trackPan(_:))))
        }
        Self.attached.add(self)
        if phone {
            // Keep the title metadata for Back and VoiceOver, never a large title row.
            host.navigationItem.largeTitleDisplayMode = .never
        }
        // UIVisualEffectView has no implicit outline. Supply the actual glass shape to UIKit
        // so it draws curved highlights as well as clipping the material.
        menuGlass.cornerConfiguration = .capsule()
        menuGlass.isUserInteractionEnabled = false
        addSubview(menuGlass)
        addSubview(menuButton)
        toolsGlass.cornerConfiguration = .capsule()
        addSubview(toolsGlass)
        configure(menuButton, symbol: "line.3.horizontal", label: String(localized: "Show Sidebar"), id: "inkbot.navigation")
        // Close before the window's outside-tap recognizer can start a spring during snapshot capture.
        menuButton.addAction(UIAction { _ in SpringRowPan.dismissAll(animated: false) }, for: .touchDown)
        menuButton.addAction(UIAction { [weak host] _ in
            (host?.tabBarController as? MainTabController)?.openInkBotNavigation()
        }, for: .primaryActionTriggered)
        let searchID = PageBarCapsule.on(host)?.searchItem?.accessibilityIdentifier ?? "inkbot.search"
        searchButton.addAction(UIAction { [weak self] _ in self?.openSearch() }, for: .primaryActionTriggered)
        if phone {
            heading.accessibilityIdentifier = phoneTitleID
            heading.accessibilityTraits = .header
            heading.text = title
            heading.textColor = InkBotPalette.label
            heading.textAlignment = .center
            heading.adjustsFontSizeToFitWidth = true
            heading.minimumScaleFactor = 0.8
            addSubview(heading)
            searchButton.accessibilityIdentifier = searchID
            searchButton.accessibilityLabel = String(localized: "Search")
            searchButton.isPointerInteractionEnabled = true
            addSubview(searchButton)
            stylePhoneHeader()
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self,
                                     UITraitLegibilityWeight.self]) { (header: InkBotHeader, _) in
                header.stylePhoneHeader()
            }
        } else {
            configure(searchButton, symbol: "magnifyingglass", label: String(localized: "Search"), id: searchID)
            toolsGlass.contentView.addSubview(searchButton)
            identity.addAction(UIAction { _ in SpringRowPan.dismissAll() }, for: .touchDown)
            addSubview(identity)
        }
        update(add: add, secondary: secondary)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// At rest the whole search surface is a single target. On activation
    /// the page's own UISearchController takes over, including its scopes.
    private func stylePhoneHeader() {
        let category = traitCollection.preferredContentSizeCategory
        let title = InkBotFont.scaled(18, weight: .semibold, like: .headline, category: category)
        heading.font = title.withSize(min(23, title.pointSize))
        let font = InkBotFont.scaled(16, weight: .regular, like: .body, category: category)
        let label = font.withSize(min(22, font.pointSize))
        var style = UIButton.Configuration.plain()
        style.cornerStyle = .capsule
        style.background.backgroundColor = InkBotPalette.searchFill
        style.baseForegroundColor = InkBotPalette.label2
        style.image = InkGlyph.image("magnifyingglass", size: label.pointSize + 2) ?? UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(
            pointSize: label.pointSize, weight: .regular))
        style.imagePadding = 6
        style.attributedTitle = AttributedString(String(localized: "Search"), attributes: AttributeContainer().font(label))
        style.contentInsets = .zero
        searchButton.configuration = style
    }

    /// Reuse the page's actual control and menu in the top action group.
    func installPageAction(_ button: UIButton) {
        guard phone, pageAction !== button else { return }
        pageAction?.removeFromSuperview()
        pageAction = button
        button.isPointerInteractionEnabled = true
        toolsGlass.contentView.addSubview(button)
        setNeedsLayout()
    }

    /// Keep the gateway menu reachable even when the native navigation bar is folded away.
    func bindGateways(_ switcher: GatewayTitleSwitcher?) {
        gatewaySwitcher = switcher
        refreshGatewayMenu()
    }

    private func refreshGatewayMenu() {
        guard !phone else { return }
        let available = gatewaySwitcher?.isActive == true || !identity.faceHidden
        identity.isEnabled = available
        guard available != (identity.menu != nil) else { return }
        identity.showsMenuAsPrimaryAction = available
        identity.menu = available ? UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] done in
                MainActor.assumeIsolated { done(self?.identityChoices() ?? []) }
            }
        ]) : nil
        identity.accessibilityHint = String(localized: "Choose the agent for new chats")
    }

    /// Resolve against the visible list when the drawer menu opens. The
    /// previous identity button no longer owns menu actions on iPhone.
    static func drawerChoices(in tabs: MainTabController) -> [UIMenuElement] {
        let root = (tabs.selectedViewController as? UINavigationController)?.viewControllers.first
        let headers = attached.allObjects.filter { $0.host?.tabBarController === tabs }
        guard let header = headers.first(where: { $0.host === root }) ?? headers.first(where: { $0.showing }) ?? headers.first
        else { return [] }
        let account = tabs.services.account?.id
        func inDrawer(_ item: UIMenuElement) -> UIMenuElement {
            if let menu = item as? UIMenu {
                return menu.replacingChildren(menu.children.map { inDrawer($0) })
            }
            guard let action = item as? UIAction else { return item }
            let wrapped = UIAction(title: action.title, image: action.image, identifier: action.identifier,
                                   attributes: action.attributes, state: action.state) { [weak tabs, weak header] _ in
                guard let tabs, tabs.services.account?.id == account else { return }
                tabs.inkBotDrawer.closeForMenuSelection()
                header?.menuButton.sendAction(action)
            }
            wrapped.subtitle = action.subtitle
            wrapped.accessibilityIdentifier = action.accessibilityIdentifier
            wrapped.accessibilityLabel = action.accessibilityLabel
            return wrapped
        }
        return header.identityChoices().map { inDrawer($0) }
    }

    private func identityChoices() -> [UIMenuElement] {
        let account = services.account?.id
        let current = activeBotID
        let choices = services.bots.filter { !$0.hidden }.map { bot in
            let action = UIAction(title: bot.name, state: bot.id == current ? .on : .off) { [weak self] _ in
                guard let self, self.services.account?.id == account,
                      self.services.bots.contains(where: { $0.id == bot.id && !$0.hidden }) else { return }
                Self.note(profile: bot.id, in: self.services)
                (self.host?.tabBarController as? MainTabController)?.botsViewController.setNeedsReload(animated: false)
            }
            action.subtitle = bot.role
            action.accessibilityIdentifier = "inkbot.choose." + bot.id
            return action
        }
        var rows: [UIMenuElement] = []
        if !choices.isEmpty {
            rows.append(UIMenu(title: String(localized: "Agent for New Chats"), options: [.singleSelection, .displayInline], children: choices))
        }
        if canShowBot {
            let infoTitle = phone ? String(localized: "inkbot.iphone.identity.details", defaultValue: "Bot Info") : String(localized: "Bot Info")
            let info = UIAction(title: infoTitle, image: UIImage(systemName: "info.circle")) { [weak self] _ in
                guard let self, let host = self.host, let bot = Self.currentBot(in: self.services) else { return }
                BotInfoSheet.present(bot: bot, from: host, services: self.services)
            }
            info.subtitle = phone ? Self.currentBot(in: services)?.name : identity.accessibilityValue
            let newTitle = phone ? String(localized: "inkbot.iphone.identity.new", defaultValue: "New Agent") : String(localized: "New Agent")
            let new = UIAction(title: newTitle, image: UIImage(systemName: "plus")) { [weak self] _ in
                guard let self, let host = self.host, self.services.account?.id == account else { return }
                NewBotFlow.present(from: host, services: self.services)
            }
            if phone {
                info.accessibilityLabel = String(localized: "Bot Info")
                new.accessibilityLabel = String(localized: "New Agent")
            }
            rows.append(UIMenu(options: .displayInline, children: [info, new]))
        }
        if let gatewaySwitcher, gatewaySwitcher.isActive { rows += gatewaySwitcher.menu([]).children }
        if let recovery = GatewayRecovery.action(for: services) { rows.append(recovery) }
        return rows
    }

    private var canShowBot: Bool {
        activeBotID != nil && (services as? SettingsServices)?.botEditing != nil
    }

    private func configure(_ button: UIButton, symbol: String, label: String?, id: String?) {
        button.setImage(InkGlyph.barImage(symbol), for: .normal)
        button.setPreferredSymbolConfiguration(.init(pointSize: 20, weight: .regular), forImageIn: .normal)
        button.tintColor = InkBotPalette.label
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.isPointerInteractionEnabled = true
    }

    /// Mirror the existing bar action or deferred menu. Do not reimplement compose, sort, filtering or permissions.
    private func button(for item: UIBarButtonItem?, adding: Bool) -> UIButton {
        let button = InkBotToolButton(type: .system)
        guard let item else { button.isHidden = true; return button }
        // Menu-backed buttons do not always send primaryActionTriggered.
        button.addAction(UIAction { _ in SpringRowPan.dismissAll() }, for: .touchDown)
        let custom = item.customView as? UIButton
        configure(button, symbol: adding ? "plus" : "ellipsis",
                  label: item.accessibilityLabel ?? custom?.accessibilityLabel ?? item.title,
                  id: item.accessibilityIdentifier ?? custom?.accessibilityIdentifier)
        if !adding, item.menu == nil, custom?.menu == nil, let image = item.primaryAction?.image ?? item.image {
            button.setImage(image, for: .normal)
        }
        if let menu = item.menu ?? custom?.menu {
            button.menu = menu
            button.showsMenuAsPrimaryAction = true
        } else if let action = item.primaryAction {
            button.addAction(action, for: .primaryActionTriggered)
        } else if let action = item.action {
            button.addAction(UIAction { [weak item] _ in
                guard let item else { return }
                UIApplication.shared.sendAction(action, to: item.target, from: item, for: nil)
            }, for: .primaryActionTriggered)
        } else if let custom {
            button.addAction(UIAction { [weak custom] _ in custom?.sendActions(for: .primaryActionTriggered) },
                             for: .primaryActionTriggered)
        }
        return button
    }

    func update(add: UIBarButtonItem?, secondary: UIBarButtonItem?) {
        if addItem !== add || addButton.superview == nil {
            addButton.removeFromSuperview()
            addItem = add
            addButton = button(for: add, adding: true)
            toolsGlass.contentView.addSubview(addButton)
        }
        if secondaryItem !== secondary || secondaryButton.superview == nil {
            secondaryButton.removeFromSuperview()
            sourceMenu = nil
            secondaryItem = secondary
            secondaryButton = button(for: secondary, adding: false)
            toolsGlass.contentView.addSubview(secondaryButton)
        }
        syncActions()
        setNeedsLayout()
    }

    private func syncActions() {
        if let item = addItem {
            addButton.accessibilityIdentifier = item.accessibilityIdentifier ?? (item.customView as? UIButton)?.accessibilityIdentifier
            addButton.isEnabled = item.isEnabled
            addButton.isHidden = item.isHidden
            addButton.accessibilityLabel = item.accessibilityLabel ?? item.title
            if host is SessionsViewController {
                let profile = activeBotID
                addButton.accessibilityValue = services.bots.first { $0.id == profile }?.name
            }
        }
        if let item = secondaryItem {
            let custom = item.customView as? UIButton
            secondaryButton.tintColor = InkBotPalette.label
            secondaryButton.accessibilityIdentifier = item.accessibilityIdentifier ?? custom?.accessibilityIdentifier
            secondaryButton.isEnabled = item.isEnabled
            secondaryButton.isHidden = item.isHidden
            let label = item.accessibilityLabel ?? custom?.accessibilityLabel ?? item.title
            let direct = item.primaryAction != nil && item.menu == nil && custom?.menu == nil
            secondaryButton.accessibilityLabel = direct ? label : titleText + " · " + String(localized: "More")
            secondaryButton.accessibilityHint = direct ? nil : label
            secondaryButton.accessibilityValue = custom?.accessibilityValue
            if let menu = item.menu ?? custom?.menu, sourceMenu !== menu {
                sourceMenu = menu
                secondaryButton.menu = menu
                secondaryButton.showsMenuAsPrimaryAction = true
            }
        }
        if phone && secondaryButton.menu == nil && secondaryItem?.primaryAction == nil { secondaryButton.isHidden = true }
    }

    private func refreshIdentity() {
        let wasTight = tight
        if !phone { identity.configure(bot: Self.currentBot(in: services), services: services) }
        syncActions()
        refreshGatewayMenu()
        if wasTight != tight { host?.viewIfLoaded?.setNeedsLayout() }
        setNeedsLayout()
    }

    func willAppear(_ animated: Bool) {
        showing = true
        returningToTop = false
        if let tabs = host?.tabBarController as? MainTabController {
            tabs.drawerInbox.attach(inboxDot)
            collapsed = tabs.inkBotHeaderCollapsed
        }
        refreshIdentity()
        layout(animated: animated)
    }

    func willDisappear(_ animated: Bool) {
        showing = false
        if let scroll {
            (host?.tabBarController as? MainTabController)?.clearBottomEdge(for: scroll)
        }
        if !phone, !isHidden, let navigation = host?.navigationController {
            navigation.setNavigationBarHidden(false, animated: animated)
        }
    }

    private var tight: Bool { phone || collapsed || identity.faceHidden || (host?.viewIfLoaded?.bounds.height ?? 0) < 520 }
    var height: CGFloat {
        guard !isHidden else { return 0 }
        return phone ? InkBotHeaderMetrics.phoneListHeight : InkBotHeaderMetrics.height(compact: tight)
    }
    func layout(animated: Bool = false) {
        guard showing, !layingOut, let host, let navigation = host.navigationController,
              navigation.topViewController === host else { return }
        layingOut = true
        defer { layingOut = false }
        let tabs = host.tabBarController as? MainTabController
        if let scroll, let tabs, !DeviceWord.isMac {
            tabs.updateBottomEdge(for: scroll)
        }
        let enabled = !DeviceWord.isMac && (phone || (tabs != nil && tabs?.split?.isDouble != true)) &&
            navigation.viewControllers.first === host && host.navigationItem.searchController == nil && !usesNativeBar
        // Only adaptive layouts switch between two sets of controls.
        if !phone { syncNativeChrome(enabled: enabled) }
        if navigation.isNavigationBarHidden != enabled {
            navigation.setNavigationBarHidden(enabled, animated: animated)
        }
        isHidden = !enabled
        let insets = host.view.safeAreaInsets
        let systemTop = max(0, insets.top - host.additionalSafeAreaInsets.top)
        if reservesInset, abs(reserved - height) > 0.5 {
            let delta = height - reserved
            reserved = height
            host.additionalSafeAreaInsets.top += delta
        }
        guard enabled else { return }
        frame = CGRect(x: insets.left, y: systemTop,
                       width: max(0, host.view.bounds.width - insets.left - insets.right), height: height)
        syncActions()
        refreshGatewayMenu()
    }

    /// A pull on the header itself is also supported. Keep an upward flick latched
    /// until a deliberate downward gesture, even if UIKit springs back after release.
    @objc private func trackPan(_ pan: UIPanGestureRecognizer) {
        guard showing, !isHidden, !layingOut, !adjustingScroll, let host else { return }
        let delta = pan.translation(in: host.view)
        if pan.state == .began {
            returningToTop = false
            startTranslation = 0
        }
        guard pan.state == .changed || pan.state == .ended,
              abs(delta.y) > abs(delta.x) else { return }
        let dy = delta.y - startTranslation
        let onHeader = pan.view === self
        let distance = scroll.map { $0.contentOffset.y + $0.adjustedContentInset.top } ?? 0
        if dy <= -48 {
            returningToTop = false
            setCollapsed(true)
            startTranslation = delta.y
        } else if dy >= 16 {
            returningToTop = true
            if onHeader || distance <= 5 { setCollapsed(false) }
            startTranslation = delta.y
        }
    }

    func didScroll() {
        guard !phone, !layingOut, !adjustingScroll, showing, !isHidden, let scroll, scroll.window != nil,
              scroll.isDragging || scroll.isTracking || scroll.isDecelerating else { return }
        let distance = scroll.contentOffset.y + scroll.adjustedContentInset.top
        if !collapsed, !returningToTop, distance >= 48 {
            setCollapsed(true)
        } else if collapsed, returningToTop, distance <= 5 {
            setCollapsed(false)
        }
    }

    private func setCollapsed(_ next: Bool) {
        guard collapsed != next, let host else { return }
        let scroll = self.scroll
        let distance = scroll.map { $0.contentOffset.y + $0.adjustedContentInset.top } ?? 0
        adjustingScroll = true
        defer { adjustingScroll = false }
        collapsed = next
        (host.tabBarController as? MainTabController)?.inkBotHeaderCollapsed = next
        host.view.setNeedsLayout()
        setNeedsLayout()
        // Changing the safe area must not itself cross the opposite threshold while a finger is down.
        let place = {
            host.view.layoutIfNeeded()
            guard let scroll else { return }
            let offset = min(distance - scroll.adjustedContentInset.top,
                             scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            if distance > 0, abs(offset - scroll.contentOffset.y) > 0.5 {
                scroll.contentOffset.y = max(-scroll.adjustedContentInset.top, offset)
            }
        }
        if InkBotMotion.reduced { place() }
        else {
            UIView.animate(withDuration: 0.19, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: place)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let inset = InkBotSpacing.inset(width)
        let side = InkBotHeaderMetrics.action
        let addWidth = addButton.isHidden ? 0 : side
        let moreWidth = secondaryButton.isHidden ? 0 : side
        let searchWidth = phone ? 0 : side
        let pageWidth = pageAction?.isHidden == false ? side : 0
        let toolsWidth = addWidth + searchWidth + pageWidth + moreWidth
        let rtl = phone && effectiveUserInterfaceLayoutDirection == .rightToLeft
        menuButton.frame = CGRect(x: rtl ? width - inset - side : inset, y: 0, width: side, height: side)
        menuGlass.frame = menuButton.frame
        toolsGlass.isHidden = toolsWidth == 0
        toolsGlass.frame = CGRect(x: rtl ? inset : width - inset - toolsWidth, y: 0, width: toolsWidth, height: side)
        func slot(leading: CGFloat, width: CGFloat) -> CGRect {
            CGRect(x: rtl ? toolsWidth - leading - width : leading, y: 0, width: width, height: side)
        }
        addButton.frame = slot(leading: 0, width: addWidth)
        pageAction?.frame = slot(leading: addWidth, width: pageWidth)
        secondaryButton.frame = slot(leading: addWidth + pageWidth + searchWidth, width: moreWidth)
        if phone {
            let titleInset = inset + max(side, toolsWidth) + InkBotSpacing.controlGap
            heading.frame = CGRect(x: titleInset, y: 0, width: max(0, width - 2 * titleInset), height: side)
            searchButton.frame = CGRect(x: inset, y: side + InkBotHeaderMetrics.searchGap,
                                        width: max(0, width - 2 * inset), height: side)
        } else {
            searchButton.frame = CGRect(x: addWidth, y: 0, width: searchWidth, height: side)
            identity.place(in: width, compact: tight)
        }
        // On phone every glyph stays centered in its own 44 pt target, including
        // page-supplied controls. Keep the tighter search pairing on iPad.
        let paired = !phone && toolsWidth == 2 * side && pageWidth == 0
        for button in [addButton, searchButton, secondaryButton] where !button.isHidden {
            let shift: CGFloat = paired ? (button.frame.minX == 0 ? 4 : -4) : 0
            (button as? InkBotToolButton)?.symbolOffset = shift
        }
    }
}

/// A phone picker only needs the disclosure glyph. Keep the gateway indicator on iPad.
@MainActor final class InkBotListIdentityAccessories {
    private let dot: UIView? = UIDevice.current.userInterfaceIdiom == .phone ? nil : UIView()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)))

    func install(in content: UIView) {
        if let dot { content.addSubview(dot) }
        chevron.tintColor = InkBotPalette.label2
        content.addSubview(chevron)
    }

    func update(_ connection: ConnectionState) {
        guard let dot else { return }
        switch connection.forDisplay {
        case .ready: dot.backgroundColor = InkBotPalette.green
        case .connecting, .reconnecting, .offline, .signedOut: dot.backgroundColor = InkBotPalette.label3
        }
    }

    static func trailing(available: CGFloat) -> CGFloat {
        available < 78 ? 24 : 42
    }

    func place(in plate: CGRect, after name: CGRect, enabled: Bool) {
        chevron.isHidden = !enabled || plate.width - name.maxX < (dot == nil ? InkBotHeaderMetrics.phonePickerTrailing : 40)
        chevron.frame = CGRect(x: plate.width - 21, y: plate.midY - 5, width: 11, height: 10)
        guard let dot else { return }
        dot.isHidden = name.width < 20
        dot.frame = CGRect(x: name.maxX + 6, y: plate.midY - 3.5, width: 7, height: 7)
        dot.layer.cornerRadius = dot.bounds.height / 2
    }
}

/// Keep the scope at the caller. A busy sibling conversation can animate the
/// agent picker, but must never make an idle conversation appear to be working.
enum InkBotIdentityActivity: Equatable {
    case thinking
    case work(ListWork)

    var label: String {
        switch self {
        case .thinking: String(localized: "Thinking…")
        case .work(let state): state.label
        }
    }

    @MainActor static func agent(_ bot: Bot, in services: any AppServices) -> Self? {
        guard services.connection == .ready else { return nil }
        let store = (services as? SessionsServices)?.sessionStore
        let focus = ListWork.byProfile(services.sessions) { $0.profile == bot.id && store?.turnFailure(for: $0) != nil }
        return ListWork.agent(bot, focus: focus[bot.id]).map(Self.work)
    }
}

/// A badge is a sibling of the face, so a circular profile photo never clips it.
/// Native chat titles with their own subtitle use this same badge and glass.
@MainActor final class InkBotIdentityMark: UIView {
    private let symbol = UIImageView()
    private var orb: WorkProgressOrb?
    private(set) var activity: InkBotIdentityActivity?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        isHidden = true
        backgroundColor = InkBotPalette.page
        symbol.contentMode = .scaleAspectFit
        addSubview(symbol)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ next: InkBotIdentityActivity?) {
        guard activity != next else { return }
        layer.removeAnimation(forKey: "opacity")
        alpha = 1
        activity = next
        if case .work(let work) = next, !work.moving {
            orb?.isHidden = true
            symbol.image = UIImage(systemName: work.symbol, withConfiguration: UIImage.SymbolConfiguration(weight: .bold))
            symbol.tintColor = work == .failure ? InkBotPalette.red : InkBotPalette.orange
            symbol.isHidden = false
        } else if let next {
            symbol.isHidden = true
            if orb == nil {
                let indicator = WorkProgressOrb(frame: .zero)
                indicator.isHidden = true
                addSubview(indicator)
                orb = indicator
            }
            orb?.pulses = next == .thinking
            orb?.isHidden = false
        } else {
            orb?.isHidden = true
        }
        isHidden = next == nil
        setNeedsLayout()
    }

    /// Only a confirmed, successful terminal event may briefly show a check.
    /// Reuse and a new turn cancel the fade without changing the capsule's size.
    func finish() {
        guard window != nil, activity == .thinking || activity == .work(.running) else { return }
        activity = nil
        orb?.isHidden = true
        symbol.image = UIImage(systemName: "checkmark.circle.fill")
        symbol.tintColor = InkBotPalette.green
        symbol.isHidden = false
        UIView.animate(withDuration: InkBotMotion.fade, delay: InkBotMotion.activityExitDelay,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.alpha = 0
        } completion: { [weak self] finished in
            guard let self, finished, self.activity == nil else { return }
            self.isHidden = true
            self.alpha = 1
        }
    }

    func place(on avatar: CGRect) {
        let side: CGFloat = avatar.height > InkBotHeaderMetrics.compactAvatar ? 18 : 14
        frame = CGRect(x: avatar.maxX - side + 2, y: avatar.maxY - side + (side == 18 ? -2 : 2),
                       width: side, height: side)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
        symbol.frame = bounds.insetBy(dx: 1, dy: 1)
        orb?.frame = bounds.insetBy(dx: 2, dy: 2)
        orb?.lineWidth = bounds.width > 14 ? 1.75 : 1.5
    }
}

/// The same account-aware bot identity is used on the list and in its conversation.
@MainActor final class InkBotIdentityButton: UIButton {
    private let face = HeadView(frame: .zero)
    let avatar = UIView()
    private let feather = FeatherImage()
    let mark = InkBotIdentityMark(frame: .zero)

    static func makePlate() -> UIVisualEffectView {
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        let plate = UIVisualEffectView(effect: glass)
        plate.cornerConfiguration = .capsule()
        return plate
    }
    private let namePlate = InkBotIdentityButton.makePlate()
    private let botName = UILabel()
    private var phaseLabel: UILabel?

    private func setPhase(_ phase: String?) {
        guard let phase, listAccessories == nil else {
            phaseLabel?.removeFromSuperview()
            phaseLabel = nil
            return
        }
        if phaseLabel == nil {
            let label = UILabel()
            label.textAlignment = .center
            label.textColor = InkBotPalette.label2
            label.lineBreakMode = .byTruncatingTail
            label.adjustsFontForContentSizeCategory = true
            label.isAccessibilityElement = false
            namePlate.contentView.addSubview(label)
            phaseLabel = label
        }
        phaseLabel?.text = phase
    }
    private let listAccessories: InkBotListIdentityAccessories?
    private var faceStamp: FaceStamp?

    private struct FaceStamp: Equatable {
        let account: String?
        let profile: String
        let head: JSONValue?
        let working: Bool
    }

    fileprivate var faceHidden: Bool { face.isHidden }

    init(listAccessories: InkBotListIdentityAccessories?) {
        self.listAccessories = listAccessories
        super.init(frame: .zero)
        accessibilityIdentifier = "inkbot.identity"
        showsLargeContentViewer = true
        addInteraction(UILargeContentViewerInteraction())
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self,
                                 UITraitLegibilityWeight.self]) { (button: InkBotIdentityButton, _) in
            button.superview?.setNeedsLayout()
        }
        namePlate.cornerConfiguration = .uniformCorners(radius: .fixed(12))
        face.isUserInteractionEnabled = false
        face.accessibilityElementsHidden = true
        namePlate.isUserInteractionEnabled = false
        addSubview(namePlate)
        avatar.isUserInteractionEnabled = false
        addSubview(avatar)
        addSubview(mark)
        avatar.addSubview(face)
        avatar.addSubview(feather)
        face.onPhotoVisibilityChanged = { [weak self] in self?.refreshAvatar() }
        namePlate.contentView.addSubview(botName)
        if let listAccessories {
            listAccessories.install(in: namePlate.contentView)
        } else {
            botName.textAlignment = .center
        }
        botName.textColor = InkBotPalette.label
        botName.lineBreakMode = .byTruncatingTail
        botName.adjustsFontForContentSizeCategory = true
        botName.font = InkBotFont.scaled(15, weight: .semibold, like: .subheadline, cap: 24)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(bot: Bot?, services: any AppServices, phase: String? = nil, activity: InkBotIdentityActivity? = nil) {
        setPhase(phase)
        let work = listAccessories == nil ? activity : bot.flatMap { InkBotIdentityActivity.agent($0, in: services) }
        mark.show(bot == nil ? nil : work)
        let name = bot?.name ?? String(localized: "Bots")
        botName.text = name
        largeContentTitle = name
        face.isHidden = bot == nil
        avatar.isHidden = bot == nil
        if let bot {
            let stamp = FaceStamp(account: services.account?.id, profile: bot.id, head: bot.head,
                                  working: listAccessories != nil && work == .work(.running))
            if stamp != faceStamp {
                let previous = faceStamp
                faceStamp = stamp
                face.configure(raw: bot.head, profile: bot.id, accountId: stamp.account, working: stamp.working, follows: listAccessories != nil)
                if previous?.head != stamp.head || previous?.profile != stamp.profile || previous?.account != stamp.account {
                    refreshAvatar()
                }
            }
        } else {
            faceStamp = nil
        }
        listAccessories?.update(services.connection)
        let state: String?
        switch services.connection.forDisplay {
        case .ready: state = String(localized: "Connected")
        case .connecting, .reconnecting, .offline: state = nil
        case .signedOut: state = String(localized: "Offline")
        }
        accessibilityLabel = name
        let gateway = state.map { String(localized: "Gateway") + " " + $0 }
        let words = [phaseLabel?.text ?? work?.label, gateway].compactMap { $0 }
        accessibilityValue = words.isEmpty ? nil : words.joined(separator: ", ")
    }

    private func refreshAvatar() {
        superview?.setNeedsLayout()
        let custom = face.showsPhoto || Head.parse(faceStamp?.head) != nil
        let update = {
            self.feather.alpha = custom ? 0 : 1
            self.face.alpha = custom ? 1 : 0
        }
        if window == nil || InkBotMotion.reduced { update() }
        else { UIView.animate(withDuration: 0.38, delay: 0, options: [.beginFromCurrentState], animations: update) }
    }

    // Keep the transparent area beside the avatar clear for the toolbar.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        return point.y >= namePlate.frame.minY - 4 || avatar.frame.contains(point)
    }

    func place(in width: CGFloat, compact: Bool, extraChatAction: Bool = false) {
        let inset = InkBotSpacing.inset(width)
        let action = InkBotHeaderMetrics.action
        let expanded = !compact && !face.isHidden
        let photo = expanded && face.showsPhoto
        let bird = expanded && !photo && face.head.companion == .pixel && face.alpha > 0
        let standard = compact ? InkBotHeaderMetrics.compactAvatar : InkBotHeaderMetrics.avatar
        let side: CGFloat = face.isHidden ? 0 : (bird ? InkBotHeaderMetrics.bird.width : standard)
        let overlap: CGFloat = expanded && !bird ? InkBotHeaderMetrics.overlap : 0
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let phoneRow = phone && compact
        // In a regular chat, reserve room for Back (including its unread badge)
        // and More. A second action on either side needs the full list margin.
        // A narrow Mac chat pane has the same one or two controls per side
        // as a phone chat. Reserving all three list buttons hides its labels.
        let chatRow = compact && listAccessories == nil && (phone || DeviceWord.isMac)
        let sideMargin = chatRow ? inset + (extraChatAction ? 92 : 60) : inset + action * (phone ? 2 : 3) + 4
        let centered = width - 2 * sideMargin
        let available = compact ? max(action, min(phoneRow ? 200 : 220, centered)) : min(160, max(action, width - 2 * inset))
        let active = phaseLabel != nil
        let category = traitCollection.preferredContentSizeCategory
        botName.font = InkBotFont.scaled(phoneRow ? 16 : 15, weight: .semibold, like: .subheadline,
                                        cap: active ? (compact ? 17 : 19) : 23, category: category)
        phaseLabel?.font = InkBotFont.scaled(13, like: .footnote, cap: compact ? 14 : 16, category: category)
        let textWidth = ceil(max(botName.intrinsicContentSize.width, phaseLabel?.intrinsicContentSize.width ?? 0))
        let nameGap = phoneRow ? InkBotHeaderMetrics.phoneNameGap : InkBotHeaderMetrics.compactInset
        let leading = compact && side > 0 ? side + InkBotHeaderMetrics.compactInset + nameGap : InkBotHeaderMetrics.platePadding
        // Fit the phone plate to its actual contents. Chat has no disclosure.
        let pickerSpace = phoneRow ? (isEnabled ? InkBotHeaderMetrics.phonePickerTrailing : InkBotHeaderMetrics.platePadding)
            : InkBotListIdentityAccessories.trailing(available: available - leading)
        let trailing = listAccessories == nil ? InkBotHeaderMetrics.platePadding : pickerSpace
        let pillWidth = min(available, max(action, textWidth + leading + (phoneRow ? trailing : pickerSpace)))
        let identityWidth = max(pillWidth, side)
        let plateY = compact ? 0 : InkBotHeaderMetrics.expandedIdentity - InkBotHeaderMetrics.plate
        let plateHeight = compact ? action : (active ? InkBotHeaderMetrics.activePlate : InkBotHeaderMetrics.plate)
        frame = CGRect(x: (width - identityWidth) / 2, y: 0, width: identityWidth, height: plateY + plateHeight)
        // Keep the capsule fixed when a photo loads or is removed. The bird sits just above it.
        let avatarHeight = bird ? InkBotHeaderMetrics.bird.height : side
        let avatarY = compact ? (action - side) / 2 : (bird ? plateY - 2 - avatarHeight : 0)
        avatar.frame = CGRect(x: compact ? InkBotHeaderMetrics.compactInset : (identityWidth - side) / 2, y: avatarY,
                              width: side, height: avatarHeight)
        mark.place(on: avatar.frame)
        let roundPhoto = photo || (phoneRow && face.showsPhoto)
        avatar.clipsToBounds = roundPhoto
        avatar.layer.cornerRadius = roundPhoto ? side / 2 : 0
        if bird {
            // InkPixel bodies occupy 369 × 276 pixels of a transparent 384-square canvas.
            // Scale the square uniformly, snapping to device pixels for nearest-neighbour drawing.
            let scale = max(1, traitCollection.displayScale)
            let canvas = (side * 384 / 369 * scale).rounded() / scale
            face.frame = avatar.bounds.insetBy(dx: (side - canvas) / 2, dy: (avatar.bounds.height - canvas) / 2)
        } else {
            face.frame = avatar.bounds
        }
        feather.frame = avatar.bounds
        namePlate.cornerConfiguration = compact ? .capsule() : .uniformCorners(radius: .fixed(12))
        namePlate.frame = CGRect(x: (identityWidth - pillWidth) / 2, y: plateY, width: pillWidth, height: plateHeight)
        let room = max(0, pillWidth - leading - trailing)
        if let phaseLabel {
            let titleHeight = ceil(botName.font.lineHeight)
            let phaseHeight = ceil(phaseLabel.font.lineHeight)
            let gap: CGFloat = compact ? 0 : 1
            let y = max(overlap, (namePlate.bounds.height - titleHeight - phaseHeight - gap) / 2)
            botName.frame = CGRect(x: leading, y: y, width: room, height: titleHeight)
            phaseLabel.frame = CGRect(x: leading, y: botName.frame.maxY + gap, width: room, height: phaseHeight)
        } else {
            botName.frame = CGRect(x: leading, y: overlap, width: room, height: namePlate.bounds.height - overlap)
        }
        listAccessories?.place(in: namePlate.bounds, after: botName.frame, enabled: isEnabled)
    }
}

/// One stable tap target. The agent's picture identifies the speaker, while
/// the title names the object the person opened. Activity never resizes it.
@MainActor final class InkBotPhoneChatTitle: UIButton {
    let face = HeadView(side: Metrics.face)
    let mark = InkBotIdentityMark(frame: .zero)
    let ring = WorkProgressOrb(frame: .zero)
    private let content = InkBotIdentityButton.makePlate()
    private let topicLabel = UILabel()
    private let contextLabel = UILabel()
    private var displayTopic = ""
    private(set) var fullTitle = ""
    var visibleTitle: String { topicLabel.text ?? "" }
    var peerTitles: (() -> [String])? {
        didSet { updateTitle() }
    }
    private var preferredText = ""
    private var preferredWidth: CGFloat = 44
    private var lastLayoutWidth: CGFloat?
    private var stamp: FaceStamp?
    private struct FaceStamp: Equatable {
        let account: String?
        let profile: String
        let head: JSONValue?
    }

    private enum Metrics {
        static let visualHeight: CGFloat = DeviceWord.isMac ? 38 : InkBotHeaderMetrics.action
        static let face: CGFloat = DeviceWord.isMac ? 28 : InkBotHeaderMetrics.compactAvatar
        static let leading: CGFloat = DeviceWord.isMac ? 7 : 10
        static let gap: CGFloat = DeviceWord.isMac ? 6 : InkBotHeaderMetrics.phoneNameGap
        static let trailing: CGFloat = DeviceWord.isMac ? 15 : 14
        static let chrome = leading + face + gap + trailing
        static let titleInset = leading + face + gap
        static let phoneMaximum: CGFloat = 244
    }

    /// The two sides of the phone bar are independent: a counted Back replaces
    /// the chevron, whereas a second trailing action adds another button.
    static func phoneSlot(in width: CGFloat, item: UINavigationItem?, extraChatAction: Bool = false,
                          rtl: Bool) -> CGRect {
        let action = InkBotHeaderMetrics.action
        let inset: CGFloat = 16 + 10 // bar margin + clearance to each action group
        let left = item?.leftBarButtonItems ?? []
        let right = item?.rightBarButtonItems ?? []
        let back = left.first?.customView as? CountBackButton
        let backWidth = back.map { max(60, $0.intrinsicContentSize.width) } ?? action
        let supplements = item?.leftItemsSupplementBackButton == true && back == nil
        let extraLeading = supplements ? left.count : max(0, left.count - 1)
        let leading = inset + backWidth + CGFloat(extraLeading) * (action + 8)
        // The call and More buttons can have an explicit fixed-space item between them.
        let extra = right.count > 1 || (extraChatAction && left.isEmpty && right.isEmpty)
        let trailing = inset + action + (extra ? action + 8 : 0)
        return CGRect(x: rtl ? trailing : leading, y: 0, width: max(0, width - leading - trailing), height: action)
    }

    fileprivate static func enclosingBar(of view: UIView) -> UINavigationBar? {
        var parent = view.superview
        while let current = parent {
            if let bar = current as? UINavigationBar { return bar }
            parent = current.superview
        }
        return nil
    }

    // Before insertion the controller supplies a provisional width. Once in
    // UIKit's bar, measure the actual items (including the fitted unread Back).
    private var nativeSlot: (bar: UINavigationBar, rect: CGRect)? {
        guard !DeviceWord.isMac, let bar = Self.enclosingBar(of: self),
              let item = bar.topItem, item.titleView === self else { return nil }
        let safe = bar.bounds.inset(by: bar.safeAreaInsets)
        guard safe.width > 0 else { return nil }
        let slot = Self.phoneSlot(in: safe.width, item: item, rtl: effectiveUserInterfaceLayoutDirection == .rightToLeft)
        return (bar, slot.offsetBy(dx: safe.minX, dy: 0))
    }

    var available: CGFloat = DeviceWord.isMac ? InkTitleFit.maximum : Metrics.phoneMaximum {
        didSet { if available != oldValue { updateTitle() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if targetEnvironment(macCatalyst)
        inkBotPad()
        #endif
        accessibilityIdentifier = "inkbot.chat.title"
        accessibilityHint = String(localized: "inkbot.space.open", defaultValue: "Open agent space")
        isAccessibilityElement = true
        content.isUserInteractionEnabled = false
        content.accessibilityElementsHidden = true
        addSubview(content)
        contextLabel.accessibilityIdentifier = "inkbot.chat.visibleSubtitle"
        contextLabel.textColor = InkBotPalette.label2
        contextLabel.lineBreakMode = .byTruncatingTail
        topicLabel.accessibilityIdentifier = "inkbot.chat.visibleTitle"
        topicLabel.textColor = InkBotPalette.label
        topicLabel.numberOfLines = 1
        topicLabel.lineBreakMode = .byTruncatingTail
        topicLabel.textAlignment = .natural
        face.isUserInteractionEnabled = false
        ring.showsCenter = false
        ring.lineWidth = 1.5
        ring.isHidden = true
        let host = content.contentView
        for part in [face, topicLabel, ring, mark] as [UIView] { host.addSubview(part) }
        if !DeviceWord.isMac { host.addSubview(contextLabel) }
        updateFont()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self,
                                 UITraitLegibilityWeight.self]) { (button: InkBotPhoneChatTitle, _) in
            button.updateFont()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateFont() {
        let category = traitCollection.preferredContentSizeCategory
        topicLabel.font = InkBotFont.scaled(DeviceWord.isMac ? 15 : 16, weight: .semibold, like: .headline,
                                           cap: DeviceWord.isMac ? 22 : 20, category: category)
        contextLabel.font = InkBotFont.scaled(13, like: .footnote, cap: 16, category: category)
        updateTitle()
    }

    private func fitted(to width: CGFloat) -> String {
        if !DeviceWord.isMac { return displayTopic }
        return InkTitleFit.display(displayTopic, width: width - Metrics.chrome, font: topicLabel.font,
                            peers: self.peerTitles?() ?? [])
    }

    func setWelcomeFaceVisible(_ visible: Bool) {
        guard face.isHidden != visible else { return }
        face.isHidden = visible
        if !DeviceWord.isMac { updateTitle() }
    }

    private func updateTitle() {
        let limit = DeviceWord.isMac ? min(InkTitleFit.desktopMaximum, available) : available
        preferredText = fitted(to: limit)
        let measured = (preferredText as NSString).size(withAttributes: [.font: topicLabel.font as UIFont]).width
        let longest = max(measured, contextLabel.intrinsicContentSize.width)
        let textOnly = !DeviceWord.isMac && face.isHidden && mark.isHidden && ring.isHidden
        let padding = DeviceWord.isMac ? Metrics.chrome : 2 * (textOnly ? Metrics.trailing : Metrics.titleInset)
        let natural = ceil(longest) + padding
        preferredWidth = max(InkBotHeaderMetrics.action, min(natural, DeviceWord.isMac ? limit : Metrics.phoneMaximum))
        topicLabel.text = preferredText
        lastLayoutWidth = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func configure(topic: String, agent: String, botChat: Bool, profile: String, account: String?, head: JSONValue?,
                   phase: String?, activity: InkBotIdentityActivity?, connection: ConnectionState,
                   project: ChatProjectBadge? = nil, manual: Bool = false) {
        let next = FaceStamp(account: account, profile: profile, head: head)
        if stamp != next {
            stamp = next
            face.configure(raw: head, profile: profile, accountId: account)
        }
        let subject = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let owner = agent.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = subject.isEmpty || subject == "New Chat" || subject == "Untitled Chat"
            || subject == String(localized: "New Chat") || subject == String(localized: "Untitled Chat")
        let showOwner = !owner.isEmpty && (botChat || subject.isEmpty || (!manual && draft)
            || (!manual && subject.caseInsensitiveCompare(owner) == .orderedSame))
        let title = showOwner ? owner : (subject.isEmpty ? String(localized: "New Chat") : subject)
        let name = DeviceWord.isMac ? nil : project?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let topicText = DeviceWord.isMac || showOwner ? title
            : InkTitleFit.phoneTopic(title, project: name, manual: manual)
        let agentLine = showOwner || owner.isEmpty || owner == topicText ? nil : owner
        var context: String?
        if !DeviceWord.isMac {
            if let name, !name.isEmpty, name != topicText {
                if project?.sharedByAgents == true, let agentLine, agentLine != name {
                    context = name + " · " + agentLine
                } else { context = name }
            } else { context = agentLine }
        }
        if title != fullTitle || displayTopic != topicText || contextLabel.text != context {
            fullTitle = title
            displayTopic = topicText
            contextLabel.text = context
            contextLabel.isHidden = context == nil
            #if targetEnvironment(macCatalyst)
            toolTip = title
            #endif
            largeContentTitle = title
            accessibilityLabel = title
            updateTitle()
        }
        let hadOverlay = !ring.isHidden || !mark.isHidden
        if case .work(let work) = activity, !work.moving {
            ring.isHidden = true
            mark.show(activity)
        } else {
            mark.show(nil)
            ring.isHidden = activity == nil
        }
        if face.isHidden, hadOverlay != (activity != nil) { updateTitle() }
        let offline: String? = if case .signedOut = connection { String(localized: "Offline") } else { nil }
        // Include the agent for VoiceOver even when the project occupies line two.
        let extraOwner = (context == nil || (context == name && agentLine != name)) ? agentLine : nil
        let parts = [context, extraOwner, phase ?? activity?.label, offline].compactMap { $0 }
        let value = parts.isEmpty ? nil : parts.joined(separator: ", ")
        if accessibilityValue != value { accessibilityValue = value }
    }

    override var intrinsicContentSize: CGSize {
        let height = InkBotHeaderMetrics.action
        if DeviceWord.isMac { return CGSize(width: preferredWidth, height: height) }
        // Ask UIKit for enough space on both sides of its centre to move a
        // short plate toward the free side, never past the available slot.
        guard let slot = nativeSlot else { return CGSize(width: min(preferredWidth, available), height: height) }
        let offset = abs(slot.rect.midX - slot.bar.bounds.midX)
        return CGSize(width: min(preferredWidth + 2 * offset, slot.rect.width), height: height)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && (DeviceWord.isMac || content.frame.contains(point))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let natural = intrinsicContentSize
        return CGSize(width: size.width > 0 ? min(natural.width, size.width) : natural.width,
                      height: natural.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = min(Metrics.visualHeight, bounds.height)
        let slot = nativeSlot
        let width = min(preferredWidth, bounds.width, slot?.rect.width ?? bounds.width)
        // A navigation item can temporarily receive less than its requested
        // width. Refit from the original text without shrinking the next layout.
        if lastLayoutWidth != width {
            lastLayoutWidth = width
            topicLabel.text = width < preferredWidth ? fitted(to: width) : preferredText
        }
        // UIKit may already have shifted the title view to clear a wider Back.
        let center = slot.map { convert($0.rect, from: $0.bar).midX } ?? bounds.midX
        let x = min(bounds.maxX - width, max(bounds.minX, center - width / 2))
        content.frame = CGRect(x: x, y: bounds.midY - height / 2, width: width, height: height)
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        // The Mac capsule has a wider horizontal gutter. Reserve five points
        // above and below the face independently of the leading margin.
        let side = max(0, min(Metrics.face, height - (DeviceWord.isMac ? 10 : 4), width - 2 * Metrics.leading))
        let leading = rtl ? width - Metrics.leading - side : Metrics.leading
        face.frame = CGRect(x: leading, y: (height - side) / 2, width: side, height: side)
        ring.frame = face.frame.insetBy(dx: -2, dy: -2)
        mark.place(on: face.frame)
        if DeviceWord.isMac {
            let start = rtl ? Metrics.trailing : face.frame.maxX + Metrics.gap
            topicLabel.textAlignment = face.isHidden ? .center : .natural
            topicLabel.frame = face.isHidden ? content.bounds.insetBy(dx: Metrics.trailing, dy: 0)
                : CGRect(x: min(start, width), y: 0, width: max(0, width - Metrics.chrome), height: height)
            return
        }
        // Keep each line centred until it needs the space opposite the avatar.
        // Only the topic can use that entire gutter; the subtitle relaxes its
        // centre just enough to remain readable in a narrow navigation slot.
        let textOnly = face.isHidden && mark.isHidden && ring.isHidden
        let inset = min(width, textOnly ? Metrics.trailing : Metrics.titleInset)
        let centered = max(0, width - 2 * inset)
        let availableWidth = max(0, width - inset - Metrics.trailing)
        func lineFrame(needed: CGFloat, y: CGFloat, height: CGFloat) -> CGRect {
            let lineWidth = min(availableWidth, max(centered, ceil(needed)))
            return CGRect(x: rtl ? width - inset - lineWidth : inset, y: y, width: lineWidth, height: height)
        }
        topicLabel.textAlignment = .center
        contextLabel.textAlignment = .center
        let first = max(20, ceil(topicLabel.font.lineHeight))
        let second = max(16, ceil(contextLabel.font.lineHeight))
        contextLabel.isHidden = contextLabel.text == nil || first + second > height
        let top = contextLabel.isHidden ? 0 : (height - first - second) / 2
        topicLabel.frame = lineFrame(needed: topicLabel.intrinsicContentSize.width, y: top,
                                     height: contextLabel.isHidden ? height : first)
        if !contextLabel.isHidden {
            let minimum = min(InkBotHeaderMetrics.action, contextLabel.intrinsicContentSize.width)
            contextLabel.frame = lineFrame(needed: minimum, y: top + first, height: second)
        }
    }
}

/// UIKit keeps ownership of back gestures and trailing actions. The adaptive
/// header can still expand on iPad.
@MainActor final class InkBotChatIdentity: UIView {
    private(set) lazy var identity = InkBotIdentityButton(listAccessories: nil)
    let phoneTitle: InkBotPhoneChatTitle?
    private var button: UIButton {
        if let phoneTitle { return phoneTitle }
        return identity
    }
    var mark: InkBotIdentityMark { phoneTitle?.mark ?? identity.mark }
    // Forward touches intercepted by the native bar to the same title action.
    let barTarget = UIButton(type: .custom)
    private var lastCompact: Bool?
    private var lastWidth: CGFloat = 0
    private var lastName: String?
    private var lastPhase: String?
    private var lastType: UIContentSizeCategory?
    private var extraChatAction = false

    init(phone: Bool, onTap: @escaping () -> Void) {
        phoneTitle = phone ? InkBotPhoneChatTitle(frame: .zero) : nil
        super.init(frame: .zero)
        backgroundColor = .clear
        accessibilityIdentifier = "inkbot.chat.header"
        button.accessibilityHint = String(localized: "Chat Info")
        barTarget.isAccessibilityElement = false
        barTarget.frame.size = CGSize(width: 80, height: 44)
        for target in [button, barTarget] {
            target.addAction(UIAction { _ in onTap() }, for: .primaryActionTriggered)
        }
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let compact = lastCompact else { return }
        placeIdentity(compact: compact)
    }

    private func placeIdentity(compact: Bool) {
        if let phoneTitle {
            if !DeviceWord.isMac {
                let item = InkBotPhoneChatTitle.enclosingBar(of: barTarget)?.topItem
                let slot = InkBotPhoneChatTitle.phoneSlot(in: bounds.width, item: item, extraChatAction: extraChatAction,
                                                         rtl: effectiveUserInterfaceLayoutDirection == .rightToLeft)
                phoneTitle.available = slot.width
                let width = phoneTitle.intrinsicContentSize.width
                phoneTitle.frame = CGRect(x: slot.midX - width / 2, y: bounds.midY - slot.height / 2,
                                          width: width, height: slot.height)
                barTarget.frame.size = phoneTitle.bounds.size
                return
            }
            let margin = InkBotSpacing.inset(bounds.width) + InkBotHeaderMetrics.action + InkBotHeaderMetrics.phoneNameGap
            phoneTitle.available = max(44, bounds.width - 2 * margin - (extraChatAction ? InkBotHeaderMetrics.action : 0))
            let width = phoneTitle.intrinsicContentSize.width
            let x = effectiveUserInterfaceLayoutDirection == .rightToLeft ? bounds.width - margin - width : margin
            phoneTitle.frame = CGRect(x: x, y: 0, width: width, height: InkBotHeaderMetrics.action)
            barTarget.frame.size = phoneTitle.bounds.size
            return
        }
        identity.place(in: bounds.width, compact: compact, extraChatAction: extraChatAction)
        barTarget.frame.size = CGSize(width: compact ? identity.bounds.width : min(80, identity.bounds.width), height: 44)
    }

    func update(bot: Bot, services: any AppServices, compact: Bool, menu: UIMenu?, phase: String? = nil,
                activity: InkBotIdentityActivity? = nil, extraChatAction: Bool = false,
                topic: String = "", botChat: Bool = false, project: ChatProjectBadge? = nil, manual: Bool = false) {
        if let phoneTitle {
            phoneTitle.configure(topic: topic, agent: bot.name, botChat: botChat, profile: bot.id,
                                 account: services.account?.id, head: bot.head, phase: phase,
                                 activity: activity, connection: services.connection, project: project, manual: manual)
        } else {
            identity.configure(bot: bot, services: services, phase: phase, activity: activity)
        }
        button.accessibilityHint = menu == nil ? String(localized: "Chat Info") : String(localized: "Shows a menu")
        for target in [button, barTarget] where target.menu !== menu {
            target.menu = menu
            target.showsMenuAsPrimaryAction = menu != nil
        }
        let category = traitCollection.preferredContentSizeCategory
        if phoneTitle != nil || lastWidth != bounds.width || lastCompact != compact || lastName != bot.name || lastType != category ||
            lastPhase != phase || self.extraChatAction != extraChatAction {
            self.extraChatAction = extraChatAction
            lastPhase = phase
            lastWidth = bounds.width
            lastCompact = compact
            lastName = bot.name
            lastType = category
            placeIdentity(compact: compact)
        }
    }
}

// The bar stays transparent. Its bounds tell UIKit where to sample the scrolling
// content, including the gaps between separate glass buttons.
@MainActor enum InkBotScrollEdges {
    static func prepare(_ scroll: UIScrollView) {
        DesktopEdges.leaveAlone(scroll)
        DesktopEdges.apply(scroll, desktop: false)
        // [glass-system] Bars take the system's soft scroll edge effect (content passing under the bar): the fade is
        // the system's own, no hand-drawn frost band. The bottom edge stays enabled for the tab bar's host binding.
        scroll.topEdgeEffect.style = .soft
        scroll.bottomEdgeEffect.style = .soft
        scroll.bottomEdgeEffect.isHidden = false
    }

    static func attach(_ edge: UIRectEdge, to container: UIView, scrolling scroll: UIScrollView) {
        let extent = UIView(frame: container.bounds)
        extent.isUserInteractionEnabled = false
        extent.backgroundColor = .clear
        extent.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.insertSubview(extent, at: 0)
        let registration = UIScrollEdgeElementContainerInteraction()
        registration.edge = edge
        registration.scrollView = scroll
        container.addInteraction(registration)
    }
}
