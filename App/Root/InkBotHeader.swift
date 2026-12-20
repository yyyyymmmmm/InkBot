import UIKit

/// Measured from the top of the safe area, just like the native navigation bar.
/// The gap below a collapsed row keeps scrolling content clear of its glass.
enum InkBotHeaderMetrics {
    static let action: CGFloat = 44
    static let avatar: CGFloat = 68
    static let bird = CGSize(width: 72, height: 54)
    static let overlap: CGFloat = 2
    static let compactAvatar: CGFloat = 32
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

    static func refresh(in services: any AppServices) {
        for header in attached.allObjects where header.services === services {
            if header.showing { header.refreshIdentity() }
            // The source list is covered while its chat is on top. Refresh that destination too,
            // including when its capsule was absent while the roster loaded.
            for chat in header.host?.navigationController?.viewControllers.compactMap({ $0 as? ChatViewController }) ?? [] {
                chat.refreshInkIdentity()
            }
        }
    }

    static func searchChanged(on host: UIViewController) {
        attached.allObjects.first { $0.host === host }?.layout()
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
              source.navigationItem.searchController == nil, !header.usesNativeBar else { return nil }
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
    private let showsSearchAlongsideMore: Bool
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
    private let menuButton = UIButton(configuration: .glass())
    private(set) lazy var inboxDot = DrawerInboxDot(button: menuButton)
    private let searchButton = InkBotToolButton(type: .system)
    private let openSearch: () -> Void
    private weak var sourceMenu: UIMenu?
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private(set) var addButton = UIButton(type: .system)
    private(set) var secondaryButton = UIButton(type: .system)
    private let identity = InkBotIdentityButton(listAccessories: nil)
    var arrivalAvatar: UIView? { isHidden || identity.faceHidden ? nil : identity.avatar }
    private var gatewaySwitcher: GatewayTitleSwitcher?
    private let titleText: String
    init(host: UIViewController, services: any AppServices, scrollView: UIScrollView?,
         title: String, search: @escaping () -> Void, add: UIBarButtonItem?, secondary: UIBarButtonItem?,
         reservesInset: Bool = true, showsSearchAlongsideMore: Bool = false) {
        self.host = host
        self.services = services
        self.scroll = scrollView
        self.openSearch = {
            SpringRowPan.dismissAll()
            search()
        }
        self.reservesInset = reservesInset
        self.showsSearchAlongsideMore = showsSearchAlongsideMore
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
        // Observe UIKit's own vertical pan. On short lists the content offset rubber-bands
        // straight back to zero, but the finger still travels the full distance.
        scrollView?.alwaysBounceVertical = true
        scrollView?.panGestureRecognizer.addTarget(self, action: #selector(trackPan(_:)))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(trackPan(_:))))
        Self.attached.add(self)
        if phone {
            // Keep the title metadata for Back and VoiceOver, never a large title row.
            host.navigationItem.largeTitleDisplayMode = .never
        }
        // UIVisualEffectView has no implicit outline. Supply the actual glass shape to UIKit
        // so it draws curved highlights as well as clipping the material.
        menuButton.configuration?.cornerStyle = .capsule
        menuButton.configuration?.contentInsets = .zero
        addSubview(menuButton)
        toolsGlass.cornerConfiguration = .capsule()
        addSubview(toolsGlass)
        configure(menuButton, symbol: "line.3.horizontal", label: String(localized: "Show Sidebar"), id: "inkbot.navigation")
        // Close before the window's outside-tap recognizer can start a spring during snapshot capture.
        menuButton.addAction(UIAction { _ in SpringRowPan.dismissAll(animated: false) }, for: .touchDown)
        menuButton.addAction(UIAction { [weak host] _ in
            (host?.tabBarController as? MainTabController)?.openInkBotNavigation()
        }, for: .primaryActionTriggered)
        configure(searchButton, symbol: "magnifyingglass", label: String(localized: "Search"),
                  id: PageBarCapsule.on(host)?.searchItem?.accessibilityIdentifier ?? "inkbot.search")
        searchButton.addAction(UIAction { [weak self] _ in self?.openSearch() }, for: .primaryActionTriggered)
        identity.addAction(UIAction { _ in SpringRowPan.dismissAll() }, for: .touchDown)

        addSubview(identity)
        update(add: add, secondary: secondary)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Keep the gateway menu reachable even when the native navigation bar is folded away.
    func bindGateways(_ switcher: GatewayTitleSwitcher?) {
        gatewaySwitcher = switcher
        refreshGatewayMenu()
    }

    private func refreshGatewayMenu() {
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
            info.subtitle = identity.accessibilityValue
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
        return rows
    }

    private var canShowBot: Bool {
        !identity.faceHidden && (services as? SettingsServices)?.botEditing != nil
    }

    private func configure(_ button: UIButton, symbol: String, label: String?, id: String?) {
        button.setImage(UIImage(systemName: symbol), for: .normal)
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
                if phone && !showsSearchAlongsideMore {
                    let search = UIAction(title: String(localized: "Search"), image: UIImage(systemName: "magnifyingglass"),
                                          identifier: UIAction.Identifier("inkbot.search")) { [weak self] _ in
                        self?.openSearch()
                    }
                    search.accessibilityIdentifier = "inkbot.search." + (secondaryButton.accessibilityIdentifier ?? "more")
                    secondaryButton.menu = menu.replacingChildren([search] + menu.children)
                } else {
                    secondaryButton.menu = menu
                }
                secondaryButton.showsMenuAsPrimaryAction = true
            }
        }
        // Keep the two existing buttons in the same toolsGlass when the phone page opts in.
        // A page without an available menu (e.g. an unsupported library) keeps direct search.
        let phoneHasMore = phone && !secondaryButton.isHidden && secondaryButton.isEnabled && secondaryButton.menu != nil
        searchButton.isHidden = phoneHasMore && !showsSearchAlongsideMore
        if searchButton.isHidden {
            if searchButton.superview != nil { searchButton.removeFromSuperview() }
        } else if searchButton.superview == nil {
            toolsGlass.contentView.addSubview(searchButton)
        }
        if phone && !phoneHasMore && secondaryItem?.primaryAction == nil { secondaryButton.isHidden = true }
    }

    private func refreshIdentity() {
        let wasTight = tight
        let bot = Self.currentBot(in: services)
        identity.configure(bot: bot, services: services)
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

    private var tight: Bool { collapsed || identity.faceHidden || (host?.viewIfLoaded?.bounds.height ?? 0) < 520 }
    var height: CGFloat { isHidden ? 0 : InkBotHeaderMetrics.height(compact: tight) }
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

    // Only the expanded header owns this shortcut. The list keeps pull-to-refresh.
    private var canPullForSearch = false
    private var searchArmed = false

    /// A pull on the header itself is also supported. Keep an upward flick latched
    /// until a deliberate downward gesture, even if UIKit springs back after release.
    @objc private func trackPan(_ pan: UIPanGestureRecognizer) {
        guard showing, !isHidden, !layingOut, !adjustingScroll, let host else { return }
        let delta = pan.translation(in: host.view)
        if pan.view === self {
            if pan.state == .began {
                canPullForSearch = phone && !tight && searchButton.isHidden
            }
            let armed = canPullForSearch && !tight && delta.y >= 76 && delta.y > abs(delta.x)
            if armed && !searchArmed && pan.state == .changed {
                UISelectionFeedbackGenerator().selectionChanged()
            }
            searchArmed = armed
            if pan.state == .cancelled || pan.state == .failed || pan.state == .ended {
                canPullForSearch = false
                searchArmed = false
                if pan.state == .ended && armed {
                    openSearch()
                    return
                }
            }
        }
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
        guard !layingOut, !adjustingScroll, showing, !isHidden, let scroll, scroll.window != nil,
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
        let searchWidth = searchButton.isHidden ? 0 : side
        let toolsWidth = addWidth + searchWidth + moreWidth
        menuButton.frame = CGRect(x: inset, y: 0, width: side, height: side)
        toolsGlass.frame = CGRect(x: width - inset - toolsWidth, y: 0, width: toolsWidth, height: side)
        addButton.frame = CGRect(x: 0, y: 0, width: addWidth, height: side)
        searchButton.frame = CGRect(x: addWidth, y: 0, width: searchWidth, height: side)
        secondaryButton.frame = CGRect(x: addWidth + searchWidth, y: 0, width: moreWidth, height: side)
        // Move only the symbols inward, leaving each 44 pt button intact.
        let paired = toolsWidth == 2 * side
        for button in [addButton, searchButton, secondaryButton] where !button.isHidden {
            let shift: CGFloat = paired ? (button.frame.minX == 0 ? 4 : -4) : 0
            (button as? InkBotToolButton)?.symbolOffset = shift
        }
        // Reserve the same space even on read-only pages.
        identity.place(in: width, compact: tight)

    }
}

/// Only list headers display gateway and picker accessories.
@MainActor final class InkBotListIdentityAccessories {
    private let dot = UIView()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)))

    func install(in content: UIView) {
        content.addSubview(dot)
        chevron.tintColor = InkBotPalette.label2
        content.addSubview(chevron)
    }

    func update(_ connection: ConnectionState) {
        switch connection {
        case .ready: dot.backgroundColor = InkBotPalette.green
        case .connecting, .reconnecting: dot.backgroundColor = InkBotPalette.orange
        case .offline, .signedOut: dot.backgroundColor = InkBotPalette.label3
        }
    }

    func trailing(available: CGFloat) -> CGFloat {
        chevron.isHidden = available < 78
        return chevron.isHidden ? 24 : 42
    }

    func place(in plate: CGRect, after name: CGRect) {
        chevron.frame = CGRect(x: plate.width - 21, y: plate.midY - 5, width: 11, height: 10)
        dot.isHidden = name.width < 20
        dot.frame = CGRect(x: name.maxX + 6, y: plate.midY - 3.5, width: 7, height: 7)
        dot.layer.cornerRadius = dot.bounds.height / 2
    }
}

/// The same account-aware bot identity is used on the list and in its conversation.
@MainActor final class InkBotIdentityButton: UIButton {
    private let face = HeadView(frame: .zero)
    let avatar = UIView()
    private let feather = FeatherImage()
    private let namePlate: UIVisualEffectView = {
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        return UIVisualEffectView(effect: glass)
    }()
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
        namePlate.cornerConfiguration = .uniformCorners(radius: .fixed(12))
        face.isUserInteractionEnabled = false
        face.accessibilityElementsHidden = true
        namePlate.isUserInteractionEnabled = false
        addSubview(namePlate)
        avatar.isUserInteractionEnabled = false
        addSubview(avatar)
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

    func configure(bot: Bot?, services: any AppServices, phase: String? = nil) {
        setPhase(phase)
        let name = bot?.name ?? String(localized: "Bots")
        botName.text = name
        face.isHidden = bot == nil
        avatar.isHidden = bot == nil
        if let bot {
            let stamp = FaceStamp(account: services.account?.id, profile: bot.id, head: bot.head, working: bot.isWorking)
            if stamp != faceStamp {
                let previous = faceStamp
                faceStamp = stamp
                face.configure(raw: bot.head, profile: bot.id, accountId: stamp.account, working: bot.isWorking, follows: true)
                if previous?.head != stamp.head || previous?.profile != stamp.profile || previous?.account != stamp.account {
                    refreshAvatar()
                }
            }
        } else {
            faceStamp = nil
        }
        listAccessories?.update(services.connection)
        let state: String
        switch services.connection {
        case .ready: state = String(localized: "Connected")
        case .connecting: state = String(localized: "Connecting…")
        case .reconnecting: state = String(localized: "Reconnecting…")
        case .offline, .signedOut: state = String(localized: "Offline")
        }
        accessibilityLabel = name
        let gateway = String(localized: "Gateway") + " " + state
        accessibilityValue = phaseLabel?.text.map { $0 + ", " + gateway } ?? gateway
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

    func place(in width: CGFloat, compact: Bool) {
        let inset = InkBotSpacing.inset(width)
        let action = InkBotHeaderMetrics.action
        let expanded = !compact && !face.isHidden
        let photo = expanded && face.showsPhoto
        let bird = expanded && !photo && face.head.companion == .pixel && face.alpha > 0
        let standard = compact ? InkBotHeaderMetrics.compactAvatar : InkBotHeaderMetrics.avatar
        let side: CGFloat = face.isHidden ? 0 : (bird ? InkBotHeaderMetrics.bird.width : standard)
        let overlap: CGFloat = expanded && !bird ? InkBotHeaderMetrics.overlap : 0
        // Keep the capsule centred even when the list has one more button than
        // chat, including when a call is available.
        let slots: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 2 : 3
        let centered = width - 2 * (inset + action * slots + 4)
        let available = compact ? max(action, min(220, centered)) : min(160, max(action, width - 2 * inset))
        let active = phaseLabel != nil
        let category = traitCollection.preferredContentSizeCategory
        botName.font = InkBotFont.scaled(15, weight: .semibold, like: .subheadline,
                                        cap: active ? (compact ? 17 : 19) : 23, category: category)
        phaseLabel?.font = InkBotFont.scaled(13, like: .footnote, cap: compact ? 14 : 16, category: category)
        let textWidth = ceil(max(botName.intrinsicContentSize.width, phaseLabel?.intrinsicContentSize.width ?? 0))
        let leading = compact && side > 0 ? side + 12 : 12
        let trailing = listAccessories?.trailing(available: available - leading) ?? 12
        let pillWidth = min(available, max(action, textWidth + leading + trailing))
        let identityWidth = max(pillWidth, side)
        let plateY = compact ? 0 : InkBotHeaderMetrics.expandedIdentity - InkBotHeaderMetrics.plate
        let plateHeight = compact ? action : (active ? InkBotHeaderMetrics.activePlate : InkBotHeaderMetrics.plate)
        frame = CGRect(x: (width - identityWidth) / 2, y: 0, width: identityWidth, height: plateY + plateHeight)
        // Keep the capsule fixed when a photo loads or is removed. The bird sits just above it.
        let avatarHeight = bird ? InkBotHeaderMetrics.bird.height : side
        let avatarY = compact ? (action - side) / 2 : (bird ? plateY - 2 - avatarHeight : 0)
        avatar.frame = CGRect(x: compact ? 6 : (identityWidth - side) / 2, y: avatarY,
                              width: side, height: avatarHeight)
        avatar.clipsToBounds = photo
        avatar.layer.cornerRadius = photo ? side / 2 : 0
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
        listAccessories?.place(in: namePlate.bounds, after: botName.frame)
    }
}

/// Draw the list's identity at the same safe-area origin beneath the transparent
/// navigation bar. UIKit keeps ownership of back gestures and trailing actions.
@MainActor final class InkBotChatIdentity: UIView {
    let identity = InkBotIdentityButton(listAccessories: nil)
    // Forward touches intercepted by the native bar to the same title action.
    let barTarget = UIButton(type: .custom)
    private var lastCompact: Bool?
    private var lastWidth: CGFloat = 0
    private var lastName: String?
    private var lastPhase: String?
    private var lastType: UIContentSizeCategory?

    init(onTap: @escaping () -> Void) {
        super.init(frame: .zero)
        backgroundColor = .clear
        accessibilityIdentifier = "inkbot.chat.header"
        identity.accessibilityHint = String(localized: "Chat Info")
        barTarget.isAccessibilityElement = false
        barTarget.frame.size = CGSize(width: 80, height: 44)
        for button in [identity, barTarget] {
            button.addAction(UIAction { _ in onTap() }, for: .primaryActionTriggered)
        }
        addSubview(identity)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let compact = lastCompact else { return }
        placeIdentity(compact: compact)
    }

    private func placeIdentity(compact: Bool) {
        identity.place(in: bounds.width, compact: compact)
        barTarget.frame.size = CGSize(width: compact ? identity.bounds.width : min(80, identity.bounds.width), height: 44)
    }

    func update(bot: Bot, services: any AppServices, compact: Bool, menu: UIMenu?, phase: String? = nil) {
        identity.configure(bot: bot, services: services, phase: phase)
        identity.accessibilityHint = menu == nil ? String(localized: "Chat Info") : String(localized: "Shows a menu")
        for button in [identity, barTarget] where button.menu !== menu {
            button.menu = menu
            button.showsMenuAsPrimaryAction = menu != nil
        }
        let category = traitCollection.preferredContentSizeCategory
        if lastWidth != bounds.width || lastCompact != compact || lastName != bot.name || lastType != category || lastPhase != phase {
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
