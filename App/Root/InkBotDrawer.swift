import GameController
import Observation
import UIKit

// Re-resolve on selection so a connection change cannot open another account's page.
@MainActor enum InkBotToolLink {
    static func row(_ id: String, account: String?) -> MoreRow? {
        guard let account, MorePages.context?.account.id == account,
              let page = MorePages.pages.first(where: { $0.id == id }),
              let row = MorePages.row(page), !row.dimmed else { return nil }
        return row
    }

    static func actions(_ ids: [String], account: String?, from host: UIViewController) -> [UIAction] {
        guard !DeviceWord.isMac else { return [] }
        return ids.compactMap { id in
            guard let row = row(id, account: account) else { return nil }
            let title = id == "spawn-tree" ? String(localized: "Subagents") : row.title
            let action = UIAction(title: title, image: row.symbol.flatMap { UIImage(systemName: $0) }) { [weak host] _ in
                guard let nav = host?.navigationController, let row = Self.row(id, account: account) else { return }
                if ["tasks", "jobs", "goals", "kanban", "artifacts"].contains(id) {
                    (nav.tabBarController as? MainTabController)?.openDrawerTool(id)
                    return
                }
                guard let page = row.make() else { return }
                page.hidesBottomBarWhenPushed = true
                nav.pushViewController(page, animated: true)
            }
            action.accessibilityIdentifier = "inkbot.tool." + id
            return action
        }
    }
}

extension MainTabController {
    func openInkBotNavigation() {
        if let split { split.toggleInkBotNavigation() } else { toggleInkBotDrawer() }
    }

    func openGlobalSearch(query: String = "") {
        guard let navigation = selectedViewController as? UINavigationController, !isReturningOnPhone else { return }
        if let search = navigation.topViewController as? InkBotGlobalSearch {
            search.focusSearch()
            return
        }
        navigation.pushViewController(InkBotGlobalSearch(tabs: self, query: query), animated: !inkBotDrawer.routing && !InkBotMotion.reduced)
    }

    func toggleInkBotDrawer() { inkBotDrawer.toggle() }

    func inkBotPick(_ controller: UIViewController) {
        if let split { split.switchPlace(to: controller) { self.pick(controller) } }
        else { pick(controller) }
    }

    #if !targetEnvironment(macCatalyst)
    /// A hidden dashboard belongs to the current stack and gateway. Never move the tab's root.
    func taskOverview() -> InkBotTasksController? {
        guard let pages, let store = pages.jobsStore, pages.account?.id == services.account?.id else { return nil }
        if let nav = controller(for: .jobs) as? UINavigationController,
           let dashboard = nav.viewControllers.first as? InkBotTasksController {
            if let split { split.switchPlace(to: nav) { self.show(nav) } } else { show(nav) }
            nav.popToRootViewController(animated: false)
            return dashboard
        }
        guard let nav = selectedViewController as? UINavigationController else { return nil }
        if let dashboard = nav.viewControllers.compactMap({ $0 as? InkBotTasksController }).last(where: { $0.jobs.store === store }) {
            nav.popToViewController(dashboard, animated: false)
            return dashboard
        }
        guard let dashboard = pages.makeTaskOverview() else { return nil }
        dashboard.hidesBottomBarWhenPushed = true
        nav.pushViewController(dashboard, animated: false)
        return dashboard
    }
    #endif

    /// Drawer selections are list requests. TasksHub still needs a concrete editor host.
    @discardableResult
    func openDrawerTool(_ id: String) -> UIViewController? {
        if inkBotDrawer.routing,
           let dashboard = (selectedViewController as? UINavigationController)?.topViewController as? InkBotTasksController,
           dashboard.isShowingSection(id) { return dashboard }
        if id == "tasks" || id == "goals" { return openInkBotWorkPage(id) }
        return openInkBotTool(id)
    }

    /// Keep registry actions, availability and permission checks in their original owners.
    @discardableResult
    func openInkBotTool(_ id: String) -> UIViewController? {
        if let destination = openInkBotWorkPage(id) {
            if let dashboard = destination as? InkBotTasksController {
                if id == "tasks" { return dashboard.todoActionHost(nil) }
                if id == "goals" { return dashboard.todoActionHost(.goals) }
            }
            return destination
        }
        #if !targetEnvironment(macCatalyst)
        // An unavailable task section must not fall through to a legacy standalone page.
        if ["tasks", "jobs", "goals", "kanban"].contains(id) { return nil }
        #endif
        if TabChoice.pageIDs.contains(id), let tab = placedTab(tagged: TabChoice.page(id).tag) {
            if !inkBotDrawer.routing || selectedViewController !== tab { inkBotPick(tab) }
            return (tab as? UINavigationController)?.topViewController
        }
        guard let nav = selectedViewController as? UINavigationController,
              let row = pages?.moreSections().lazy.flatMap({ $0.rows() }).first(where: { $0.id == id }),
              !row.dimmed, let page = row.make() else { return nil }
        page.hidesBottomBarWhenPushed = true
        nav.pushViewController(page, animated: !inkBotDrawer.routing && !InkBotMotion.reduced)
        return page
    }
}

/// Track the user's committed destination independently of the pan's continuous
/// progress. A cancelled drag settles back to the same side without a cue.
@MainActor struct InkBotDrawerFeedback {
    private var open = false

    mutating func commit(open target: Bool, phone: Bool) {
        guard phone, open != target else { return }
        open = target
        Haptics.play(.light)
    }
}

/// A window-local drawer. The moving front is a snapshot, never another navigation or session store.
final class InkBotDrawerPresentation: NSObject, UIGestureRecognizerDelegate {
    private weak var tabs: MainTabController?
    private weak var current: InkBotDrawerController?
    private var animator: UIViewPropertyAnimator?
    private static let revealDuration: TimeInterval = 0.25
    private static let revealKey = "inkbot.drawer.reveal"
    private weak var slidingLayer: CALayer?
    private var start: CGFloat = 0
    private var feedback = InkBotDrawerFeedback()
    private weak var originalStack: UINavigationController?
    private weak var originalPage: UIViewController?
    // Floating iPad tools can restore their directory. Phone destinations
    // belong to the live navigation stack and never retain a drawer.
    private var held: InkBotDrawerController?
    private(set) var routing = false
    var isOpen: Bool { current?.progress == 1 && animator == nil && !routing }
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone && tabs?.split?.isDouble != true }

    func install(on host: MainTabController) {
        tabs = host
        #if !targetEnvironment(macCatalyst)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.delegate = self
        host.view.addGestureRecognizer(pan)
        #endif
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let tabs,
              let stack = tabs.selectedViewController as? UINavigationController,
              animator == nil, tabs.presentedViewController == nil else { return false }
        let velocity = pan.velocity(in: pan.view)
        guard abs(velocity.x) > 1.5 * abs(velocity.y) else { return false }
        if let current { return pan === current.pan && velocity.x < 0 }
        guard tabs.split?.isDouble != true, stack.viewControllers.count == 1, velocity.x > 0, !tabs.isReturningOnPhone,
              tabs.view.bounds.width < 600, stack.topViewController?.navigationItem.searchController?.isActive != true else { return false }
        if let library = stack.topViewController as? ArtifactsViewController, library.reservesLayoutSwipe(pan) { return false }
        // Use the touch-down point. A fast drag can already be over a neighbouring row at recognition.
        guard let surface = pan.view else { return false }
        let point = pan.location(in: surface)
        let delta = pan.translation(in: surface)
        let origin = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
        let fromEdge = origin.x - surface.bounds.minX <= 20
        var hit = surface.hitTest(origin, with: nil)
        while let view = hit {
            if view is UITextField || view is UISlider || view is UITextView { return false }
            // An in-row drag opens or closes the row. Keep the outer strip for the drawer.
            if !fromEdge && (view is UITableViewCell || view is UICollectionViewCell) { return false }
            if let scroll = view as? UIScrollView, scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width + 1 { return false }
            hit = view.superview
        }
        return true
    }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            start = current == nil ? 0 : 1
            if start == 0 { present() }
            if phone, current != nil { Haptics.prepare(.light) }
        case .changed:
            guard let drawer = current else { return }
            drawer.move(to: start + pan.translation(in: drawer.view).x / drawer.width)
        case .ended:
            guard let drawer = current else { return }
            let v = pan.velocity(in: drawer.view).x
            animate(to: abs(v) > 800 ? v > 0 : drawer.progress + v * 0.06 / drawer.width > 0.5)
        case .cancelled, .failed: animate(to: start == 1)
        default: break
        }
    }

    func refresh() {
        current?.refresh()
        if let tabs { InkBotDrawerTools.refreshVisible(in: tabs) }
        #if !targetEnvironment(macCatalyst)
        tabs?.split?.refreshPinnedDrawer()
        #endif
    }
    func toggle() {
        guard animator == nil, !routing else { return }
        if current != nil { close() } else { present(); animate(to: true) }
    }
    func focusSearch() {
        if UIDevice.current.userInterfaceIdiom == .phone {
            if current == nil { tabs?.openGlobalSearch() }
            else { perform(returnToTools: false) { [weak self] in self?.tabs?.openGlobalSearch() } }
            return
        }
        #if !targetEnvironment(macCatalyst)
        if tabs?.split?.focusPinnedDrawerSearch() == true { return }
        #endif
        if current == nil { toggle() }
        current?.search.becomeFirstResponder()
    }
    private func present() {
        guard let tabs, current == nil, !tabs.isReturningOnPhone else { return }
        let parent: UIViewController = tabs.split ?? tabs
        guard let surface = parent.viewIfLoaded, surface.window != nil else { return }
        // Both the menu button and interactive pan capture the page as a moving snapshot.
        // Use the last committed frame without waiting for the render server.
        tabs.cancelPendingChatRestore()
        SpringRowPan.dismissAll(animated: false)
        surface.endEditing(true)
        let drawer = InkBotDrawerController(tabs: tabs, pinned: false) { [weak self] in self?.close() }
        held = nil
        originalStack = nil
        current = drawer
        drawer.snapshot = surface.snapshotView(afterScreenUpdates: false)
        parent.addChild(drawer)
        drawer.view.frame = surface.bounds
        drawer.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        surface.addSubview(drawer.view)
        drawer.didMove(toParent: parent)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.delegate = self
        drawer.view.addGestureRecognizer(pan)
        drawer.pan = pan
        drawer.refresh()
        drawer.move(to: 0)
        drawer.view.layoutIfNeeded()
    }
    func close(animated: Bool = true) {
        if !animated {
            animator?.stopAnimation(true)
            animator = nil
            held = nil
            originalStack = nil
            if let current { detach(current) }
        } else if !routing && animator == nil { animate(to: false) }
    }

    /// Explicit menu selection. Background teardown and account resets use
    /// close(animated: false) directly and remain silent.
    func closeForMenuSelection() {
        guard current != nil else { return }
        feedback.commit(open: false, phone: phone)
        close(animated: false)
    }

    // The first settings screen can take longer to build than a fade.
    // Keep the current drawer intact until the system sheet covers it.
    func prepareForSheet() -> (() -> Void)? {
        guard let drawer = current, phone else {
            close(animated: false)
            return nil
        }
        feedback.commit(open: false, phone: phone)
        drawer.lockControls()
        return { [weak self, weak drawer] in
            guard let self, let drawer, self.current === drawer else { return }
            self.close(animated: false)
        }
    }

    // A compact action sheet leaves its background visible throughout.
    func closeForPresentation() {
        guard let drawer = current else { return }
        feedback.commit(open: false, phone: phone)
        guard phone, !InkBotMotion.reduced else { close(animated: false); return }
        animator?.stopAnimation(true)
        drawer.lockControls()
        let fade = UIViewPropertyAnimator(duration: 0.18, curve: .easeOut) {
            drawer.view.alpha = 0
        }
        animator = fade
        fade.addCompletion { [weak self, weak drawer] _ in
            guard let self, let drawer, self.current === drawer else { return }
            self.animator = nil
            self.detach(drawer)
        }
        fade.startAnimation()
    }

    private func detach(_ drawer: InkBotDrawerController) {
        feedback = InkBotDrawerFeedback()
        slidingLayer?.removeAnimation(forKey: Self.revealKey)
        slidingLayer = nil
        if let pan = drawer.pan { drawer.view.removeGestureRecognizer(pan) }
        drawer.willMove(toParent: nil)
        drawer.view.removeFromSuperview()
        drawer.removeFromParent()
        drawer.snapshot = nil
        current = nil
    }
    func perform(returnToTools: Bool, _ action: @escaping () -> Void) {
        if phone {
            guard let drawer = current, isOpen, let tabs, tabs.presentedViewController == nil, !tabs.isReturningOnPhone else { return }
            revealDestination(in: tabs, drawer: drawer, action)
            return
        }
        let drawer = current
        let origin = tabs?.selectedViewController as? UINavigationController
        let last = origin?.topViewController
        animate(to: false) { [weak self] in
            guard let self else { return }
            if returnToTools, self.tabs?.split?.isDouble != true {
                self.originalPage = last
                self.originalStack = origin
                self.held = drawer
            }
            action()
            if origin?.topViewController === last || self.tabs?.selectedViewController !== origin {
                self.held = nil
                self.originalStack = nil
            }
        }
    }

    /// A single animation owns the move. Push while covered, then slide the
    /// live destination with the panel. No second screenshot or deferred push.
    private func revealDestination(in tabs: MainTabController, drawer: InkBotDrawerController, _ action: () -> Void) {
        // Confirm the choice before building the destination. The following
        // reveal, fade or immediate close shares this same committed state.
        feedback.commit(open: false, phone: phone)
        drawer.lockControls()
        drawer.view.endEditing(true)
        routing = true
        UIView.performWithoutAnimation { action() }
        routing = false
        guard current === drawer else { return }
        // A remote action can present its own sheet instead of navigating.
        guard tabs.presentedViewController == nil else { closeForPresentation(); return }
        // The task dashboard can switch sections without replacing its controller.
        if !InkBotMotion.reduced, let page = tabs.selectedViewController?.viewIfLoaded {
            drawer.view.superview?.bringSubviewToFront(drawer.view)
            drawer.revealContent()
            // Move only the presentation layer. Keyboard and safe-area layout
            // always see the destination at its final size and position.
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.isAdditive = true
            slide.fromValue = drawer.width
            slide.toValue = 0
            slide.duration = Self.revealDuration
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            slidingLayer = page.layer
            page.layer.add(slide, forKey: Self.revealKey)
            animate(to: false, revealing: true)
        } else {
            close(animated: false)
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    func didShow(_ page: UIViewController, in nav: UINavigationController) {
        guard let saved = held, nav === originalStack, page === originalPage else { return }
        held = nil
        originalStack = nil
        guard tabs?.selectedViewController === nav, nav.viewIfLoaded?.window != nil,
              tabs?.presentedViewController == nil, tabs?.split?.isDouble != true else { return }
        present()
        current?.restore(from: saved)
        animate(to: true)
    }
    private func animate(to open: Bool, revealing: Bool = false, then: (() -> Void)? = nil) {
        guard let drawer = current else { then?(); return }
        feedback.commit(open: open, phone: phone)
        animator?.stopAnimation(true)
        if !open {
            drawer.view.endEditing(true)
        } else if !drawer.search.isFirstResponder, GCKeyboard.coalesced != nil {
            // Route Escape to the drawer without requesting text input on a touch-only device.
            drawer.becomeFirstResponder()
        }
        let duration = InkBotMotion.reduced ? 0 : (revealing ? Self.revealDuration : 0.27)
        let transition = revealing
            ? UIViewPropertyAnimator(duration: duration, curve: .easeOut)
            : UIViewPropertyAnimator(duration: duration, dampingRatio: 0.9)
        transition.addAnimations { drawer.move(to: open ? 1 : 0) }
        animator = transition
        transition.addCompletion { [weak self, weak drawer] _ in
            guard let self, let drawer, self.current === drawer else { return }
            self.animator = nil
            if !open { self.detach(drawer) }
            UIAccessibility.post(notification: .screenChanged, argument: open ? drawer.heading : nil)
            then?()
        }
        transition.startAnimation()
    }
}

/// A group heading is only words and a chevron on the sidebar's own colour. A plain `UIControl` rather than a
/// `UIButton.Configuration` button keeps iOS 26 from drawing a capsule or glass behind it, while a tap still folds the group.
private final class DrawerGroupHeader: UIControl {
    let titleLabel = UILabel()
    let chevron = UIImageView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        titleLabel.font = InkBotFont.preferred(.subheadline).pagesWeight(.semibold)
        titleLabel.textColor = InkBotPalette.settingsHint
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 1
        chevron.tintColor = InkBotPalette.settingsChevron
        chevron.contentMode = .center
        for child in [titleLabel, chevron] as [UIView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            chevron.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: InkBotSpace.s8),
            chevron.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            chevron.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityActivate() -> Bool {
        sendActions(for: .touchUpInside)
        return true
    }
}

final class InkBotDrawerController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    private weak var tabs: MainTabController?
    private let pinned: Bool
    private let onClose: () -> Void
    private let panel = UIView()
    private let contentWash = UIView()
    private let footer = UIStackView()
    private let front = UIControl()
    private let edgeShadow = UIView()
    // A section button can start tracking before a slow drag reaches the pan threshold.
    // Cancel its tap when scrolling starts, just as UIKit does for an ordinary row.
    private final class DrawerList: UITableView {
        override func touchesShouldCancel(in view: UIView) -> Bool {
            view is UIControl || super.touchesShouldCancel(in: view)
        }
    }
    // Transparent section headings must scroll with their rows, never float over them.
    private let list = DrawerList(frame: .zero, style: .grouped)
    private lazy var inboxRow = DrawerInboxRow(phoneWorkspace: usesAgentMenu) { [weak self] in self?.openInbox() }

    private func openInbox() {
        guard let source = inboxRow.inbox, source.isCurrent,
              let origin = tabs?.selectedViewController as? UINavigationController,
              let page = origin.topViewController, !(page is CronInboxViewController) else { return }
        // Back belongs to the original stack, not the tools directory.
        choose { [weak origin, weak page] tabs in
            guard let origin, let page, tabs.selectedViewController === origin, origin.topViewController === page,
                  tabs.drawerInbox.inbox === source, source.isCurrent else { return }
            // A list push would replace an open iPad detail instead of preserving it for Back.
            if let split = tabs.split, split.isDouble, !split.detailIsEmpty {
                guard !(split.detail.topViewController is CronInboxViewController) else { return }
                split.dismissInkBotPanels()
                source.open(from: split.detail, makeChat: tabs.makeChat)
            } else {
                source.open(from: origin, animated: !tabs.inkBotDrawer.routing, makeChat: tabs.makeChat)
            }
        }
    }

    private func placeInbox() {
        if usesAgentMenu {
            let h = list.rowHeight
            let w = list.bounds.width
            let sectionHeight = DrawerPhoneSection.height(in: traitCollection)
            workspaceTitle.frame = CGRect(x: 0, y: 0, width: w, height: sectionHeight)
            phoneSearch.frame = CGRect(x: 0, y: sectionHeight, width: w, height: h)
            inboxRow.frame = CGRect(x: 0, y: phoneSearch.frame.maxY, width: w, height: h)
            let bottom = inboxRow.inbox == nil ? phoneSearch.frame.maxY : inboxRow.frame.maxY
            let size = CGSize(width: w, height: bottom + InkBotSpacing.itemGap)
            guard list.tableHeaderView !== phoneActions || phoneActions.frame.size != size else { return }
            phoneActions.frame.size = size
            list.tableHeaderView = phoneActions
            return
        }
        let header = inboxRow.inbox == nil || !matchesInbox ? nil : inboxRow
        let size = CGSize(width: list.bounds.width, height: list.rowHeight)
        guard list.tableHeaderView !== header || (header != nil && inboxRow.frame.size != size) else { return }
        inboxRow.frame.size = size
        list.tableHeaderView = header
    }

    private var matchesInbox = true
    private let headingLabel = UILabel()
    private let agentButton = DrawerAgentButton(frame: .zero)
    private let phoneActions = UIView()
    private lazy var workspaceTitle = DrawerPhoneSection("workspace",
        title: String(localized: "inkbot.drawer.workspace", defaultValue: "Workspace"))
    private lazy var manageTitle = DrawerPhoneSection("management", title: String(localized: "Manage"))
    private lazy var phoneSearch = DrawerPhoneAction("search", symbol: "magnifyingglass",
                                                     title: String(localized: "Search Everywhere")) { [weak self] in
        self?.choose { $0.openGlobalSearch() }
    }
    private var subscriptions: SubscriptionStore?
    private weak var subscriptionClient: (any GatewayClient)?
    private var subscriptionProfile: String?
    private lazy var phoneUsage = DrawerPhoneAction("usage", symbol: "chart.bar",
        title: String(localized: "inkbot.drawer.usage", defaultValue: "Usage Statistics")) { [weak self] in
        self?.openPhoneUsage()
    }
    // Only unread releases get a shortcut. Stage the final page before presentation so no
    // intermediate Settings or Capabilities screen flashes during the drawer transition.
    private lazy var phoneUpdates = DrawerPhoneAction("plugin-updates", symbol: "arrow.down.circle",
                                                      title: String(localized: "Plugin Update Available")) { [weak self] in
        guard let tabs = self?.tabs, CapabilitiesHubView.canUpdatePlugins(tabs.services as? AppModel),
              !AddOnUpdate.shared.busy else { return }
        let presenter: UIViewController = tabs.split ?? tabs
        guard presenter.presentedViewController == nil, !presenter.isBeingDismissed, !presenter.isBeingPresented else { return }
        let finish = tabs.inkBotDrawer.prepareForSheet()
        let nav = SettingsScreens.makeSheet(from: presenter, services: tabs.services) { navigation in
            guard let root = navigation.viewControllers.first as? SettingsRootController else { return }
            SettingsNavigator.openRoot("row:inkbot-deployment", router: root.router)
        }
        presenter.present(nav, animated: !InkBotMotion.reduced, completion: finish)
    }
    private lazy var phoneSettings = DrawerPhoneAction("settings", symbol: "gearshape",
                                                      title: String(localized: "Settings")) { [weak self] in
        self?.tabs?.showSettings()
    }
    private var usesAgentMenu: Bool { !pinned && UIDevice.current.userInterfaceIdiom == .phone }
    var heading: UIView { usesAgentMenu ? agentButton : headingLabel }
    let search = UITextField()
    private let searchSurface = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private var headingTop: NSLayoutConstraint!
    private var footerBottom: NSLayoutConstraint!
    private let snapshotClip = UIView()
    weak var pan: UIPanGestureRecognizer?
    var snapshot: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if isViewLoaded { installSnapshot() }
        }
    }
    private(set) var progress: CGFloat = 0
    /// Shared by the panel frame, pan progress and destination reveal.
    static func phoneWidth(_ available: CGFloat) -> CGFloat {
        max(1, min(320, (available * 0.80).rounded()))
    }

    var width: CGFloat {
        let w = view.bounds.width
        if usesAgentMenu { return Self.phoneWidth(w) }
        return max(1, pinned ? w : w < 600 ? w * 0.79 : min(355, w * 0.76))
    }
    private var folded: Set<String> = ["workspace"]
    private var isFiltering = false
    private var showsAllTools = false
    private struct Entry {
        let id: String
        let name: String
        let icon: UIImage?
        var selected = false
        var status: String?
        var enabled = true
        var keepsDrawerOpen = false
        let run: (MainTabController) -> Void
    }
    private struct Section {
        let id: String
        let title: String
        let entries: [Entry]
    }
    private var groups: [Section] = []
    private var phoneTools: InkBotDrawerTools?
    init(tabs: MainTabController, pinned: Bool, onClose: @escaping () -> Void) {
        self.tabs = tabs
        self.pinned = pinned
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.drawer
        view.accessibilityViewIsModal = !pinned
        view.accessibilityIdentifier = "inkbot.drawer"
        if usesAgentMenu {
            agentButton.accessibilityIdentifier = "inkbot.drawer.agent"
            agentButton.accessibilityHint = String(localized: "Choose the agent for new chats")
            agentButton.accessibilityTraits.insert(.header)
            agentButton.showsMenuAsPrimaryAction = true
            agentButton.setContentCompressionResistancePriority(.required, for: .vertical)
            phoneActions.addSubview(workspaceTitle)
            phoneActions.addSubview(phoneSearch)
            phoneActions.addSubview(inboxRow)
            footer.axis = .vertical
            [manageTitle, phoneUsage, phoneUpdates, phoneSettings].forEach { footer.addArrangedSubview($0) }
            // Resolve the roster and recovery action on demand. A reconnect can
            // finish while this drawer is visible.
            agentButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] complete in
                MainActor.assumeIsolated {
                    guard let tabs = self?.tabs else { complete([]); return }
                    complete(InkBotHeader.drawerChoices(in: tabs))
                }
            }])
        } else {
            headingLabel.adjustsFontForContentSizeCategory = true
            headingLabel.textColor = InkBotPalette.label
            headingLabel.accessibilityTraits = .header
            headingLabel.accessibilityIdentifier = "inkbot.drawer.title"
        }
        list.accessibilityIdentifier = "inkbot.drawer.list"
        list.delegate = self
        list.dataSource = self
        list.backgroundColor = .clear
        list.keyboardDismissMode = .onDrag
        list.separatorStyle = .none
        list.sectionHeaderTopPadding = 0
        list.sectionFooterHeight = .leastNormalMagnitude
        list.estimatedSectionFooterHeight = 0
        list.contentInsetAdjustmentBehavior = .never
        list.contentInset.bottom = 12
        updateFonts()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self, UITraitUserInterfaceStyle.self]) {
            (owner: InkBotDrawerController, previous: UITraitCollection) in
            owner.updateFonts()
            owner.placeInbox()
            if previous.preferredContentSizeCategory != owner.traitCollection.preferredContentSizeCategory {
                owner.list.reloadData()
            }
            owner.move(to: owner.progress)
        }
        list.estimatedRowHeight = usesAgentMenu ? DrawerPhoneStyle.rowHeight(traitCollection) : 44
        list.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        if !usesAgentMenu { installAdaptiveFooter() }
        InkBotScrollEdges.prepare(list)
        list.automaticallyAdjustsScrollIndicatorInsets = false
        // A solid, fixed identity row. Only the footer floats over scrolling content.
        list.topEdgeEffect.isHidden = true
        list.clipsToBounds = true
        if usesAgentMenu {
            list.bottomEdgeEffect.isHidden = true
            list.alwaysBounceVertical = false
            list.insetsContentViewsToSafeArea = false
        }
        for child in [list, heading, footer] as [UIView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(child)
        }
        view.addSubview(panel)
        // The panel begins off-screen. Its own safe area can be zero for the entire
        // transition. Anchor to the stationary container and account for the window insets.
        headingTop = heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 12)
        footerBottom = footer.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8)
        let footerInset: CGFloat = usesAgentMenu ? 0 : pinned ? 10 : 20
        let bottom = usesAgentMenu ? footer.topAnchor : panel.bottomAnchor
        let resting = footer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        resting.priority = .defaultHigh
        NSLayoutConstraint.activate([
            headingTop,
            heading.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),
            list.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: usesAgentMenu ? InkBotSpacing.itemGap : InkBotSpace.s8),
            list.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: bottom, constant: usesAgentMenu ? -InkBotSpacing.controlGap : 0),
            footer.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: footerInset),
            footer.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -footerInset),
            resting, footerBottom
        ])
        if !usesAgentMenu {
            footer.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -6).isActive = true
            footer.heightAnchor.constraint(equalToConstant: 45).isActive = true
        }
        if !pinned {
            front.isAccessibilityElement = true
            front.accessibilityIdentifier = "inkbot.drawer.front"
            front.accessibilityLabel = String(localized: "Close")
            front.accessibilityTraits = .button
            front.backgroundColor = InkBotPalette.page
            front.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .touchUpInside)
            edgeShadow.isUserInteractionEnabled = false
            edgeShadow.layer.shadowColor = UIColor.black.cgColor
            edgeShadow.layer.shadowOffset = CGSize(width: -7, height: 0)
            edgeShadow.layer.shadowRadius = 21
            edgeShadow.layer.cornerCurve = .continuous
            view.addSubview(edgeShadow)
            front.layer.cornerCurve = .continuous
            snapshotClip.clipsToBounds = true
            snapshotClip.isUserInteractionEnabled = false
            front.addSubview(snapshotClip)
            contentWash.isUserInteractionEnabled = false
            contentWash.backgroundColor = DrawerPhoneStyle.scrim
            front.addSubview(contentWash)
            view.addSubview(front)
            installSnapshot()
        }
        refresh()
    }

    private func installAdaptiveFooter() {
        search.placeholder = String(localized: "Search Chats and Tools")
        search.accessibilityIdentifier = "inkbot.drawer.search"
        search.textColor = InkBotPalette.label
        search.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
        search.leftViewMode = .always
        searchSurface.cornerConfiguration = .capsule()
        searchSurface.contentView.addSubview(search)
        search.frame = searchSurface.contentView.bounds
        search.autoresizingMask = [.flexibleHeight, .flexibleWidth]
        search.adjustsFontForContentSizeCategory = true
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        search.accessibilityLabel = search.placeholder
        search.clearButtonMode = .whileEditing
        search.returnKeyType = .search
        search.delegate = self
        search.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
        func button(_ image: String, _ title: String, _ action: @escaping () -> Void) -> UIButton {
            var configuration = UIButton.Configuration.inkBotGlass()
            configuration.image = UIImage(systemName: image)
            configuration.preferredSymbolConfigurationForImage = .init(pointSize: 20, weight: .regular)
            configuration.contentInsets = .zero
            configuration.cornerStyle = .capsule
            let b = UIButton(configuration: configuration)
            b.tintColor = InkBotPalette.navIcon
            b.accessibilityLabel = title
            b.addAction(UIAction { _ in action() }, for: .touchUpInside)
            b.widthAnchor.constraint(equalToConstant: 45).isActive = true
            return b
        }
        let settings = button("gearshape", String(localized: "Settings")) { [weak self] in
            guard let self else { return }
            self.view.endEditing(true)
            self.tabs?.showSettings()
        }
        let compose = button("square.and.pencil", String(localized: "New Chat")) { [weak self] in
            self?.choose { tabs in
                tabs.select(.sessions)
                tabs.sessionsViewController.loadViewIfNeeded()
                tabs.sessionsViewController.organizer?.compose(profile: InkBotHeader.currentBot(in: tabs.services)?.id, asksProject: true)
            }
        }
        settings.accessibilityIdentifier = "inkbot.drawer.settings"
        compose.accessibilityIdentifier = "inkbot.drawer.compose"
        [settings, searchSurface, compose].forEach { footer.addArrangedSubview($0) }
        footer.spacing = 8
        // UIKit computes the soft edge from controls inside the registered view.
        // A transparent sibling has no controls and leaves the last rows unblurred.
        let bottomEdge = UIScrollEdgeElementContainerInteraction()
        bottomEdge.edge = .bottom
        bottomEdge.scrollView = list
        footer.addInteraction(bottomEdge)
    }

    private func updateFonts() {
        if usesAgentMenu {
            agentButton.updateFonts()
            list.rowHeight = DrawerPhoneStyle.rowHeight(traitCollection)
            for row in [phoneSearch, phoneUsage, phoneUpdates, phoneSettings] {
                row.invalidateIntrinsicContentSize()
                row.setNeedsLayout()
            }
            inboxRow.setNeedsLayout()
        } else {
            headingLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: InkBotFont.system(ofSize: pinned ? 20 : 24, weight: .bold))
            search.font = InkBotFont.preferred(.body)
            list.rowHeight = max(44, InkBotFont.preferred(.body).lineHeight + InkBotSpace.s16)
        }
    }

    func lockControls() {
        // Keep the full-screen view hit-testable until the transition ends.
        panel.isUserInteractionEnabled = false
        front.isUserInteractionEnabled = false
        pan?.isEnabled = false
    }

    func revealContent() {
        snapshot = nil
        view.backgroundColor = .clear
        panel.backgroundColor = InkBotPalette.drawer
        front.backgroundColor = .clear
        // The solid snapshot used to cover the inside of the shadow. Keep
        // only its leading edge now that the live page is visible underneath.
        let edge = CALayer()
        edge.frame = edgeShadow.bounds.offsetBy(dx: -edgeShadow.bounds.width, dy: 0)
        edge.backgroundColor = UIColor.black.cgColor
        edgeShadow.layer.mask = edge
    }

    private func installSnapshot() {
        guard let snapshot else { return }
        snapshot.isUserInteractionEnabled = false
        snapshot.isAccessibilityElement = false
        snapshot.accessibilityElementsHidden = true
        snapshot.frame = front.bounds
        snapshotClip.addSubview(snapshot)
    }

    func move(to fraction: CGFloat) {
        progress = pinned ? 1 : max(0, min(1, fraction))
        let w = width, height = view.bounds.height
        let left = usesAgentMenu ? max(view.safeAreaInsets.left, view.window?.safeAreaInsets.left ?? 0) : 0
        panel.frame = CGRect(x: (progress - 1) * w + left, y: 0, width: max(0, w - left), height: height)
        if pinned { return }
        // Keep a single full-window coordinate space. Never add the status-bar inset
        // to a snapshot that already contains it, or resize UIKit's snapshot view.
        let size = view.bounds.size
        let center = CGPoint(x: size.width / 2, y: height / 2)
        let shift = CGAffineTransform(translationX: w * progress, y: 0)
        let bounds = CGRect(origin: .zero, size: size)
        if front.bounds != bounds {
            front.bounds = bounds
            front.center = center
            edgeShadow.bounds = bounds
            edgeShadow.center = center
            snapshotClip.frame = bounds
            snapshot?.frame = bounds
            contentWash.frame = bounds
        }
        front.transform = shift
        edgeShadow.transform = shift
        let safe = view.window?.safeAreaInsets ?? view.safeAreaInsets
        let radius: CGFloat = progress > 0.001 ? max(34, safe.top, safe.bottom, safe.left, safe.right) : 0
        front.layer.cornerRadius = radius
        front.layer.masksToBounds = true
        // Attenuate the frozen page only. Keep the same scrim over the live
        // destination while it slides into place, without a second capture.
        snapshotClip.alpha = 1 - 0.32 * progress
        contentWash.alpha = progress
        edgeShadow.layer.shadowOpacity = Float(progress * 0.13)
        edgeShadow.layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
    }
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let safe = view.safeAreaInsets
        let window = pinned ? UIEdgeInsets.zero : (view.window?.safeAreaInsets ?? .zero)
        headingTop.constant = max(safe.top, window.top) + 12
        footerBottom.constant = -max(safe.bottom, window.bottom) - 8
        move(to: progress)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !list.bounds.isEmpty else { return }
        placeInbox()
        let top: CGFloat = 0
        let bottom = usesAgentMenu ? InkBotSpacing.controlGap : max(0, panel.bounds.height - footer.frame.minY) + 40
        let previous = list.contentInset
        guard abs(top - previous.top) > 0.5 || abs(bottom - previous.bottom) > 0.5 else { return }
        let y = list.contentOffset.y + previous.top
        list.contentInset = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        list.verticalScrollIndicatorInsets = list.contentInset
        if !list.isDragging, !list.isDecelerating {
            list.contentOffset.y = min(max(0, y) - top, max(-top, list.contentSize.height - list.bounds.height + bottom))
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        guard !pinned else { return false }
        onClose()
        return true
    }
    override var keyCommands: [UIKeyCommand]? {
        pinned ? nil : [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
    }
    override var canBecomeFirstResponder: Bool { !pinned }
    @objc private func escape() { onClose() }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let query = textField.text ?? ""
        textField.resignFirstResponder()
        choose(returnToTools: true) { $0.openGlobalSearch(query: query) }
        return true
    }
    @objc private func searchChanged() { refresh(); list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: false) }
    func restore(from old: InkBotDrawerController) {
        folded = old.folded
        showsAllTools = old.showsAllTools
        search.text = old.search.text
        refresh()
        list.layoutIfNeeded()
        list.contentOffset.y = old.list.contentOffset.y + old.list.adjustedContentInset.top - list.adjustedContentInset.top
    }

    private func choose(returnToTools: Bool = false, _ run: @escaping (MainTabController) -> Void) {
        guard let tabs else { return }
        if pinned { run(tabs) } else { tabs.inkBotDrawer.perform(returnToTools: returnToTools) { [weak tabs] in if let tabs { run(tabs) } } }
    }
    func refresh() {
        guard isViewLoaded, let tabs else { return }
        let services = tabs.services
        let bot = InkBotHeader.currentBot(in: services)
        let name = pinned ? "InkBot" : (bot?.name ?? "InkBot")
        if usesAgentMenu {
            agentButton.display(bot, account: services.account)
            let count = PluginUpdateReminder.shared.unreadCount(account: services.account?.id)
            phoneUpdates.isHidden = count == 0 || !CapabilitiesHubView.canUpdatePlugins(services as? AppModel)
            phoneUpdates.accessibilityValue = count > 1 ? String(localized: "\(count) Updates") : nil
            reloadWorkspace(tabs)
            return
        }
        headingLabel.text = name
        let query = (search.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isFiltering = !query.isEmpty
        func matches(_ title: String) -> Bool { query.isEmpty || title.localizedStandardContains(query) }
        let inbox = tabs.drawerInbox.inbox
        inboxRow.bind(inbox?.isCurrent == true ? inbox : nil)
        matchesInbox = matches(String(localized: "Inbox"))
        placeInbox()
        let current = tabs.selectedViewController?.tabBarItem.tag
        let archiveActive = current == InkBotTab.sessions.rawValue && tabs.sessionsViewController.store?.statusChip == .done
        var primary: [Entry] = tabs.placedTabs.compactMap { page in
            guard let item = page.tabBarItem, item.tag != InkBotTab.more.rawValue, let name = item.title, matches(name) else { return nil }
            let tag = item.tag
            let outline = InkBotTab(rawValue: tag).flatMap { TabIcons.primary($0, size: 24) } ?? TabIcons.lineSymbol(of: item.image, pointSize: 17) ?? item.image
            return Entry(id: "tab.\(tag)", name: name, icon: outline, selected: current == tag && !archiveActive, status: item.badgeValue) { tabs in
                if tag == InkBotTab.sessions.rawValue, tabs.sessionsViewController.store?.statusChip == .done {
                    tabs.sessionsViewController.pickArchivedSide(false)
                }
                if let target = tabs.placedTab(tagged: tag) { tabs.inkBotPick(target) }
            }
        }
        let archivedTitle = String(localized: "Archived Chats")
        if matches(archivedTitle), tabs.sessionsViewController.store != nil,
           tabs.controller(for: .sessions) != nil {
            primary.append(Entry(id: "archived-chats", name: archivedTitle,
                                 icon: UIImage(systemName: "archivebox"), selected: archiveActive) { tabs in
                tabs.select(.sessions)
                tabs.listStack(.sessions)?.popToRootViewController(animated: false)
                let list = tabs.sessionsViewController
                list.loadViewIfNeeded()
                list.navigationItem.searchController?.isActive = false
                if list.store?.view.pills == .projects { list.pickPills(.bots) }
                list.pickArchivedSide(true)
            })
        }
        if isFiltering {
            // Keep the wider search available even if the local list has no matches.
            primary.insert(Entry(id: "search-all", name: String(localized: "Search Everywhere"),
                                 icon: UIImage(systemName: "magnifyingglass")) { $0.openGlobalSearch(query: query) }, at: 0)
        }
        var sections = [Section(id: "tabs", title: String(localized: "Navigation Tabs"), entries: primary)]
        var seen = Set(["settings", "discord-invite", "search", "searchAll", "tools"])
        let toolGroups = tabs.pages?.moreSections() ?? []
        var tools: [Entry] = []
        var hasOtherTools = false
        let workspaceNames = [
            QuickTileStore.rowID: String(localized: "Quick Actions"),
            "spawn-tree": String(localized: "Subagents"),
            "files": String(localized: "Workspace Files"),
            "capabilities": String(localized: "Skills and Connectors")
        ]
        let symbols = ["gateway": "server.rack", "spawn-tree": "point.3.connected.trianglepath.dotted",
                       "files": "folder", "capabilities": "square.grid.2x2", "usage": "chart.bar", "command-center": "gauge.with.dots.needle.50percent"]
        for group in toolGroups {
            for row in group.rows() where seen.insert(row.id).inserted {
                let id = row.id
                if TabChoice.pageIDs.contains(id), tabs.placedTab(tagged: TabChoice.page(id).tag) != nil { continue }
                // Keep the full registry searchable, including tools added by plugins.
                if !isFiltering && ![QuickTileStore.rowID, "files", "jobs", "artifacts"].contains(id) {
                    hasOtherTools = true
                    guard showsAllTools else { continue }
                }
                let title = workspaceNames[id] ?? row.title
                guard matches(title) || matches(row.title) || (!query.isEmpty && (matches(id) || MorePages.keywords(for: id).contains(where: matches))) else { continue }
                let icon = symbols[id].flatMap { UIImage(systemName: $0) } ?? MoreViewController.glyph(row, configuration: UIImage.SymbolConfiguration(pointSize: 22)) ?? UIImage(systemName: id == "gateway" ? "server.rack" : "square.grid.2x2")
                let status = row.status?()?.text ?? row.badge?().map { String($0.count) }
                tools.append(Entry(id: id, name: title, icon: icon, status: id == "gateway" ? services.account?.label : status, enabled: !row.dimmed) { _ = $0.openDrawerTool(id) })
            }
        }
        let remote = String(localized: "Computer and Browser")
        if let bot, matches(remote), !Self.remoteActions(for: bot, in: tabs).isEmpty {
            tools.append(Entry(id: "computer", name: remote, icon: UIImage(systemName: "desktopcomputer")) { tabs in
                Self.showRemoteActions(in: tabs)
            })
        }
        let priority = [QuickTileStore.rowID, "files", "computer"]
        tools.sort { (priority.firstIndex(of: $0.id) ?? 100) < (priority.firstIndex(of: $1.id) ?? 100) }
        if hasOtherTools {
            let toggle = Entry(id: "tools-toggle",
                               name: showsAllTools ? String(localized: "Show Fewer") : String(localized: "Show All Tools"),
                               icon: UIImage(systemName: showsAllTools ? "chevron.up" : "square.grid.2x2"),
                               keepsDrawerOpen: true) { [weak self] _ in
                guard let self else { return }
                self.showsAllTools.toggle()
                self.refresh()
                self.list.layoutIfNeeded()
                if let section = self.groups.firstIndex(where: { $0.id == "workspace" }),
                   let row = self.groups[section].entries.firstIndex(where: { $0.id == "tools-toggle" }) {
                    let path = IndexPath(row: row, section: section)
                    self.list.scrollToRow(at: path, at: .middle, animated: false)
                    UIAccessibility.post(notification: .layoutChanged, argument: self.list.cellForRow(at: path))
                }
            }
            // Keep the disclosure in place above the extra rows, even when the list expands.
            let common = Set(priority + ["jobs", "artifacts"])
            tools = tools.filter { common.contains($0.id) } + [toggle] + tools.filter { !common.contains($0.id) }
        }
        let chats = services.sessions.filter { !$0.archived && $0.profile == bot?.id && matches($0.title) }
            .sorted { ($0.lastActive ?? .distantPast) > ($1.lastActive ?? .distantPast) }
            .prefix(query.isEmpty ? 6 : 80)
            .map { session in
                Entry(id: "chat." + session.id, name: session.title, icon: nil, status: session.unread ? "•" : nil) { tabs in
                    guard let live = tabs.services.sessions.first(where: { $0.id == session.id && $0.profile == session.profile }) else { return }
                    tabs.select(.sessions)
                    tabs.sessionsViewController.openChat(live)
                }
            }
        if !pinned || isFiltering {
            sections.append(Section(id: "recent", title: String(localized: "Recent Chats"), entries: chats))
        }
        sections.append(Section(id: "workspace", title: isFiltering || showsAllTools ? String(localized: "Tools") : String(localized: "Common Tools"), entries: tools))
        groups = sections.filter { !$0.entries.isEmpty }
        list.reloadData()
    }
    static func remoteActions(for bot: Bot, in tabs: MainTabController) -> [BotMenuNode] {
        return [BotMenuHooks.Slot.screen, .watchBrowser].compactMap { BotMenuHooks.item($0, bot, tabs) }.filter { !$0.disabled }
    }

    static func showRemoteActions(in tabs: MainTabController) {
        guard let bot = InkBotHeader.currentBot(in: tabs.services) else { return }
        let choices = remoteActions(for: bot, in: tabs)
        guard !choices.isEmpty else { return }
        if choices.count == 1, case .action(let run) = choices[0].kind { run(); return }
        let sheet = UIAlertController(title: bot.name, message: nil, preferredStyle: .actionSheet)
        for choice in choices {
            guard case .action(let run) = choice.kind else { continue }
            sheet.addAction(UIAlertAction(title: choice.title, style: .default) { _ in run() })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = tabs.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: tabs.view.bounds.midX, y: tabs.view.bounds.midY, width: 1, height: 1)
        tabs.present(sheet, animated: true)
    }

    func numberOfSections(in tableView: UITableView) -> Int { groups.count }

    override func willMove(toParent parent: UIViewController?) {
        if parent == nil {
            subscriptions?.stop()
            subscriptions = nil
        }
        super.willMove(toParent: parent)
    }

    /// The same drawer survives roster and inbox changes. Rebind only for a new
    /// gateway or agent, and ignore observations queued by a previous scope.
    private func bindPhoneUsage(_ tabs: MainTabController) {
        let services = tabs.services
        let account = services.account
        phoneUsage.isHidden = InkBotToolLink.row("usage", account: account?.id) == nil
        guard !phoneUsage.isHidden, let account,
              let client = (services as? PagesServices)?.gateway, client.account.id == account.id else {
            if let subscriptions {
                subscriptions.stop()
                self.subscriptions = nil
                phoneUsage.showSubscriptions([], stale: false)
            }
            return
        }
        let profile = InkBotHeader.currentBot(in: services)?.id
        if subscriptions != nil, subscriptionClient === client, subscriptionProfile == profile { return }
        subscriptions?.stop()
        let store = SubscriptionStore(services: services, profile: profile)
        subscriptions = store
        subscriptionClient = client
        subscriptionProfile = profile
        store.start()
        observeSubscriptions(store)
    }

    private func observeSubscriptions(_ store: SubscriptionStore) {
        let (accounts, stale) = withObservationTracking {
            (store.accounts, store.stale)
        } onChange: { [weak self, weak store] in
            Task { @MainActor in
                guard let self, let store, self.subscriptions === store else { return }
                self.observeSubscriptions(store)
            }
        }
        phoneUsage.showSubscriptions(accounts, stale: stale)
    }

    private func openPhoneUsage() {
        guard let tabs, tabs.inkBotDrawer.isOpen, !tabs.isReturningOnPhone,
              let account = tabs.services.account?.id else { return }
        bindPhoneUsage(tabs)
        guard !phoneUsage.isHidden else { return }
        let openStatistics: () -> Void = { [weak self] in
            guard let self, self.tabs?.services.account?.id == account,
                  InkBotToolLink.row("usage", account: account) != nil else { return }
            self.choose { _ = $0.openDrawerTool("usage") }
        }
        guard let store = subscriptions, !store.accounts.isEmpty else {
            openStatistics()
            return
        }
        // The half sheet belongs to this row. Dismissing it returns to the open
        // drawer; only an explicit trip to the history page consumes the drawer.
        let presenter: UIViewController = tabs.split ?? tabs
        guard presenter.presentedViewController == nil, !presenter.isBeingPresented, !presenter.isBeingDismissed else { return }
        let sheet = SubscriptionSheet.make(store: store, openUsage: openStatistics)
        presenter.present(sheet, animated: !InkBotMotion.reduced)
    }

    private func reloadWorkspace(_ tabs: MainTabController) {
        let inbox = tabs.drawerInbox.inbox
        inboxRow.bind(inbox?.isCurrent == true ? inbox : nil)
        placeInbox()
        bindPhoneUsage(tabs)
        let tools = InkBotDrawerTools(tabs: tabs)
        // Inbox counters and agent activity update independently. Keep the
        // workspace rows (and a press in progress) if their contents match.
        if let phoneTools, phoneTools.common == tools.common, phoneTools.all.isEmpty == tools.all.isEmpty { return }
        phoneTools = tools
        var entries = tools.common.map { tool in
            Entry(id: tool.id, name: tool.title, icon: tool.icon, status: tool.status, enabled: tool.enabled) {
                tool.open(in: $0)
            }
        }
        if !tools.all.isEmpty {
            entries.append(Entry(id: "tools", name: String(localized: "inkbot.tools.title", defaultValue: "All Tools"),
                                  icon: InkGlyph.barImage("square.grid.2x2", size: 23)) {
                InkBotDrawerTools.showAll(in: $0)
            })
        }
        groups = entries.isEmpty ? [] : [Section(id: "workspace", title: String(localized: "Common Tools"), entries: entries)]
        list.reloadData()
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt path: IndexPath,
                   point: CGPoint) -> UIContextMenuConfiguration? {
        guard usesAgentMenu, let tabs, groups.indices.contains(path.section),
              groups[path.section].entries.indices.contains(path.row) else { return nil }
        let id = groups[path.section].entries[path.row].id
        return id == "tools" ? nil : InkBotDrawerTools.contextMenu(for: id, in: tabs)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        let group = groups[section]
        return !usesAgentMenu && folded.contains(group.id) && !isFiltering ? 0 : group.entries.count
    }
    /// Vertical insets of a group heading. The first group sits under the bot name, so its title is
    /// pushed down to clear the heading and pulled closer to its first row; the rest keep the section gap.
    private func groupHeaderInsets(_ section: Int) -> (top: CGFloat, bottom: CGFloat) {
        section == 0
            ? (InkBotSpace.s12, InkBotSpace.s8)
            : (InkBotSpacing.sectionGap, InkBotSpacing.fieldGap)
    }
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if usesAgentMenu { return DrawerPhoneSection.height(in: traitCollection) }
        let inset = groupHeaderInsets(section)
        return max(44, ceil(InkBotFont.preferred(.subheadline).lineHeight) + inset.top + inset.bottom)
    }
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let group = groups[section]
        if usesAgentMenu { return DrawerPhoneSection("tools", title: group.title) }
        let inset = groupHeaderInsets(section)
        let header = DrawerGroupHeader()
        header.titleLabel.text = group.title
        header.titleLabel.topAnchor.constraint(equalTo: header.topAnchor, constant: inset.top).isActive = true
        header.chevron.isHidden = isFiltering
        header.chevron.image = isFiltering ? nil : UIImage(systemName: folded.contains(group.id) ? "chevron.right" : "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        header.isAccessibilityElement = true
        header.accessibilityLabel = group.title
        header.accessibilityIdentifier = "inkbot.drawer.group." + group.id
        header.accessibilityTraits = isFiltering ? .header : .button
        header.accessibilityValue = isFiltering ? nil : folded.contains(group.id) ? String(localized: "Collapsed") : String(localized: "Expanded")
        header.isUserInteractionEnabled = !isFiltering
        if section > 0 {
            let line = UIView()
            line.isUserInteractionEnabled = false
            line.backgroundColor = InkBotPalette.settingsHair
            line.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 20),
                line.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -20),
                line.topAnchor.constraint(equalTo: header.topAnchor),
                line.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale))
            ])
        }
        header.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if !self.folded.insert(group.id).inserted { self.folded.remove(group.id) }
            self.list.reloadData()
        }, for: .touchUpInside)
        return header
    }
    func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: path)
        let item = groups[path.section].entries[path.row]
        var content = UIListContentConfiguration.valueCell()
        content.text = item.name
        content.secondaryText = item.status
        content.image = item.icon
        content.imageProperties.maximumSize = CGSize(width: 27, height: 24)
        content.imageProperties.reservedLayoutSize = CGSize(width: item.icon == nil ? 0 : 30, height: 24)
        content.imageProperties.tintColor = item.selected ? InkBotPalette.tint : InkBotPalette.navIcon
        content.prefersSideBySideTextAndSecondaryText = true
        content.imageToTextPadding = InkBotSpacing.itemGap
        content.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: InkBotFont.system(ofSize: 17, weight: item.selected ? .semibold : (item.icon == nil ? .regular : .medium)))
        content.secondaryTextProperties.font = InkBotFont.preferred(.footnote)
        content.secondaryTextProperties.color = InkBotPalette.settingsHint
        content.secondaryTextProperties.numberOfLines = 1
        content.textProperties.color = InkBotPalette.label
        content.textProperties.numberOfLines = 1
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        if usesAgentMenu, let tabs {
            content.textProperties.font = DrawerPhoneStyle.rowFont(traitCollection)
            content.textProperties.adjustsFontSizeToFitWidth = true
            content.textProperties.minimumScaleFactor = 0.8
            content.imageProperties.reservedLayoutSize = CGSize(width: DrawerPhoneStyle.glyphWidth, height: 24)
            content.imageProperties.maximumSize = CGSize(width: 24, height: 24)
            content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
            content.imageToTextPadding = DrawerPhoneStyle.gap
            let directory = item.id == "tools"
            if directory {
                let mark = UIImageView(image: UIImage(systemName: "chevron.forward",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
                mark.tintColor = InkBotPalette.settingsChevron
                mark.isAccessibilityElement = false
                cell.accessoryView = mark
            } else {
                cell.accessoryView = nil
            }
            cell.accessibilityCustomActions = directory ? nil : phoneTools?.accessibilityActions(for: item.id, in: tabs)
        }
        cell.preservesSuperviewLayoutMargins = false
        cell.directionalLayoutMargins = .zero
        cell.contentConfiguration = content
        var bg = UIBackgroundConfiguration.clear()
        bg.backgroundColor = item.selected ? InkBotPalette.cellPressed : .clear
        bg.cornerRadius = usesAgentMenu ? DrawerPhoneStyle.highlightRadius : list.rowHeight / 2
        if usesAgentMenu {
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.clear()
                background.cornerRadius = DrawerPhoneStyle.highlightRadius
                background.backgroundInsets = DrawerPhoneStyle.highlightInset
                background.backgroundColor = state.isHighlighted || state.isSelected ? InkBotPalette.cellPressed : .clear
                cell.backgroundConfiguration = background
            }
        }
        cell.backgroundConfiguration = bg
        cell.accessibilityIdentifier = "inkbot.drawer." + item.id
        cell.accessibilityTraits = item.selected ? [.selected, .button] : .button
        cell.isUserInteractionEnabled = item.enabled
        cell.alpha = item.enabled ? 1 : 0.45
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        guard groups.indices.contains(path.section), groups[path.section].entries.indices.contains(path.row) else { return }
        tableView.deselectRow(at: path, animated: false)
        let section = groups[path.section]
        let item = section.entries[path.row]
        guard item.enabled else { return }
        if usesAgentMenu, item.id == "computer", let tabs {
            item.run(tabs)
            tabs.inkBotDrawer.closeForPresentation()
        } else if item.keepsDrawerOpen {
            if let tabs { item.run(tabs) }
        } else {
            choose(returnToTools: section.id == "workspace" || item.id == "search-all", item.run)
        }
    }
}

/// Full search remains reachable from the drawer, including settings, commands and other agents.
/// Results route through the original search implementation and the active gateway's registry.
private final class InkBotGlobalSearch: UIViewController, KeySearchable {
    private weak var tabs: MainTabController?
    private var engine: MoreSearchUI?
    private var initial: String?
    init(tabs: MainTabController, query: String) {
        self.tabs = tabs
        self.initial = query
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Search Everywhere")
        hidesBottomBarWhenPushed = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.groupedPage
        engine = MoreSearchUI(host: self, menu: nil, globalTabs: tabs) { [weak tabs] in tabs?.pages?.moreSections() ?? [] }
        guard let bar = engine?.globalSearchBar else { return }
        navigationItem.hidesBackButton = true
        navigationItem.titleView = bar
        let close = UIBarButtonItem.inkBotClose(action: UIAction { [weak self] _ in self?.closeSearch() })
        close.accessibilityIdentifier = "inkbot.search.close"
        navigationItem.rightBarButtonItem = close
        if let initial, !initial.isEmpty {
            bar.text = initial
            engine?.updateQuery(initial)
        }
    }

    func focusSearch() {
        if let bar = engine?.globalSearchBar {
            guard navigationController?.topViewController === self, bar.window != nil else { return }
            bar.searchTextField.becomeFirstResponder()
        } else {
            engine?.openSearch()
        }
    }

    func openSearchFromKeyboard() { focusSearch() }

    @objc private func closeSearch() {
        guard let nav = navigationController, nav.topViewController === self, !isMovingFromParent else { return }
        engine?.globalSearchBar?.searchTextField.resignFirstResponder()
        nav.popViewController(animated: !InkBotMotion.reduced)
    }

    override func accessibilityPerformEscape() -> Bool {
        guard engine?.globalSearchBar != nil else { return super.accessibilityPerformEscape() }
        closeSearch()
        return true
    }

    override var keyCommands: [UIKeyCommand]? {
        guard engine?.globalSearchBar != nil else { return super.keyCommands }
        return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeSearch))]
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if initial != nil, engine?.globalSearchBar != nil { focusSearch() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let initial {
            self.initial = nil
            // The title view can attach late during a regular animated push.
            if let bar = engine?.globalSearchBar {
                if !bar.searchTextField.isFirstResponder { focusSearch() }
                return
            }
            engine?.openSearch()
            if let search = navigationItem.searchController {
                search.searchBar.text = initial
                engine?.updateSearchResults(for: search)
            }
        } else {
            engine?.restore()
            engine?.refreshIfNeeded()
        }
    }
}
