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
        guard let navigation = selectedViewController as? UINavigationController else { return }
        if let search = navigation.topViewController as? InkBotGlobalSearch {
            PageBarCapsule.on(search)?.openSearch()
            return
        }
        navigation.pushViewController(InkBotGlobalSearch(tabs: self, query: query), animated: true)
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
            inkBotPick(tab)
            return (tab as? UINavigationController)?.topViewController
        }
        guard let nav = selectedViewController as? UINavigationController,
              let row = pages?.moreSections().lazy.flatMap({ $0.rows() }).first(where: { $0.id == id }),
              !row.dimmed, let page = row.make() else { return nil }
        page.hidesBottomBarWhenPushed = true
        nav.pushViewController(page, animated: true)
        return page
    }
}

/// A window-local drawer. The moving front is a snapshot, never another navigation or session store.
final class InkBotDrawerPresentation: NSObject, UIGestureRecognizerDelegate {
    private weak var tabs: MainTabController?
    private weak var current: InkBotDrawerController?
    private var animator: UIViewPropertyAnimator?
    private var start: CGFloat = 0
    private weak var originalStack: UINavigationController?
    private weak var originalPage: UIViewController?
    private var held: InkBotDrawerController?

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
        guard tabs.split?.isDouble != true, stack.viewControllers.count == 1, velocity.x > 0,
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
        #if !targetEnvironment(macCatalyst)
        tabs?.split?.refreshPinnedDrawer()
        #endif
    }
    func toggle() {
        guard animator == nil else { return }
        if current != nil { close() } else { present(); animate(to: true) }
    }
    func focusSearch() {
        #if !targetEnvironment(macCatalyst)
        if tabs?.split?.focusPinnedDrawerSearch() == true { return }
        #endif
        if current == nil { toggle() }
        current?.search.becomeFirstResponder()
    }
    private func present() {
        guard let tabs, current == nil else { return }
        let parent: UIViewController = tabs.split ?? tabs
        guard let surface = parent.viewIfLoaded, surface.window != nil else { return }
        // Both the menu button and interactive pan capture the page as a moving snapshot.
        // Use the last committed frame without waiting for the render server.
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
        } else { animate(to: false) }
    }
    private func detach(_ drawer: InkBotDrawerController) {
        if let pan = drawer.pan { drawer.view.removeGestureRecognizer(pan) }
        drawer.willMove(toParent: nil)
        drawer.view.removeFromSuperview()
        drawer.removeFromParent()
        drawer.snapshot = nil
        current = nil
    }
    func perform(returnToTools: Bool, _ action: @escaping () -> Void) {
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
    private func animate(to open: Bool, then: (() -> Void)? = nil) {
        guard let drawer = current else { then?(); return }
        animator?.stopAnimation(true)
        if !open { drawer.view.endEditing(true) } else if !drawer.search.isFirstResponder { drawer.becomeFirstResponder() }
        let transition = UIViewPropertyAnimator(duration: InkBotMotion.reduced ? 0 : 0.27, dampingRatio: 0.9) {
            drawer.move(to: open ? 1 : 0)
        }
        animator = transition
        transition.addCompletion { [weak self, weak drawer] _ in
            guard let self, let drawer else { return }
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
        titleLabel.textColor = InkBotPalette.label2
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 1
        chevron.tintColor = InkBotPalette.label2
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
    private let list = DrawerList(frame: .zero, style: .plain)
    private lazy var inboxRow = DrawerInboxRow { [weak self] in self?.openInbox() }

    private func openInbox() {
        guard let source = inboxRow.inbox, source.isCurrent,
              let origin = tabs?.selectedViewController as? UINavigationController,
              let page = origin.topViewController, !(page is CronInboxViewController) else { return }
        // The floating drawer must detach before the push. Back belongs to the original stack, not Tools.
        choose { [weak origin, weak page] tabs in
            guard let origin, let page, tabs.selectedViewController === origin, origin.topViewController === page,
                  tabs.drawerInbox.inbox === source, source.isCurrent else { return }
            // A list push would replace an open iPad detail instead of preserving it for Back.
            if let split = tabs.split, split.isDouble, !split.detailIsEmpty {
                guard !(split.detail.topViewController is CronInboxViewController) else { return }
                split.dismissInkBotPanels()
                source.open(from: split.detail, makeChat: tabs.makeChat)
            } else {
                source.open(from: origin, makeChat: tabs.makeChat)
            }
        }
    }

    private func placeInbox() {
        let header = inboxRow.inbox == nil || !matchesInbox ? nil : inboxRow
        let size = CGSize(width: list.bounds.width, height: list.rowHeight)
        guard list.tableHeaderView !== header || (header != nil && inboxRow.frame.size != size) else { return }
        inboxRow.frame.size = size
        list.tableHeaderView = header
    }

    private var matchesInbox = true
    let heading = UILabel()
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
    var width: CGFloat { max(1, pinned ? view.bounds.width : view.bounds.width < 600 ? view.bounds.width * 0.79 : min(355, view.bounds.width * 0.76)) }
    private var folded: Set<String> = ["workspace"]
    private var isFiltering = false
    private struct Entry {
        let id: String
        let name: String
        let icon: UIImage?
        var selected = false
        var status: String?
        var enabled = true
        let run: (MainTabController) -> Void
    }
    private struct Section {
        let id: String
        let title: String
        let entries: [Entry]
    }
    private var groups: [Section] = []
    init(tabs: MainTabController, pinned: Bool, onClose: @escaping () -> Void) {
        self.tabs = tabs
        self.pinned = pinned
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ChatPalette.sidebar
        view.accessibilityViewIsModal = !pinned
        view.accessibilityIdentifier = "inkbot.drawer"
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = InkBotPalette.label
        heading.accessibilityTraits = .header
        list.accessibilityIdentifier = "inkbot.drawer.list"
        heading.accessibilityIdentifier = "inkbot.drawer.title"
        list.delegate = self
        list.dataSource = self
        list.backgroundColor = .clear
        list.keyboardDismissMode = .onDrag
        list.separatorStyle = .none
        list.sectionHeaderTopPadding = 0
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
        list.estimatedRowHeight = 44
        list.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        search.placeholder = String(localized: "Search Chats")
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
            b.tintColor = InkBotPalette.label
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
        InkBotScrollEdges.prepare(list)
        list.automaticallyAdjustsScrollIndicatorInsets = false
        // A solid, fixed identity row. Only the footer floats over scrolling content.
        list.topEdgeEffect.isHidden = true
        // UIKit computes the soft edge from controls inside the registered view.
        // A transparent sibling has no controls and leaves the last rows unblurred.
        let bottomEdge = UIScrollEdgeElementContainerInteraction()
        bottomEdge.edge = .bottom
        bottomEdge.scrollView = list
        footer.addInteraction(bottomEdge)
        for child in [list, heading, footer] as [UIView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(child)
        }
        view.addSubview(panel)
        // The panel begins off-screen. Its own safe area can be zero for the entire
        // transition. Anchor to the stationary container and account for the window insets.
        headingTop = heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 12)
        footerBottom = footer.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8)
        let resting = footer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        resting.priority = .defaultHigh
        NSLayoutConstraint.activate([
            headingTop,
            heading.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),
            list.topAnchor.constraint(equalTo: heading.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: pinned ? 10 : 20),
            footer.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: pinned ? -10 : -20),
            resting, footerBottom,
            footer.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -6),
            footer.heightAnchor.constraint(equalToConstant: 45)
        ])
        if !pinned {
            front.isAccessibilityElement = true
            front.accessibilityIdentifier = "inkbot.drawer.front"
            front.accessibilityLabel = String(localized: "Close")
            front.accessibilityTraits = .button
            front.backgroundColor = InkBotPalette.page
            front.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .touchUpInside)
            edgeShadow.isUserInteractionEnabled = false
            edgeShadow.layer.shadowColor = UIColor.black.cgColor
            edgeShadow.layer.shadowOffset = CGSize(width: -12, height: 0)
            edgeShadow.layer.shadowRadius = 32
            edgeShadow.layer.cornerCurve = .continuous
            view.addSubview(edgeShadow)
            front.layer.cornerCurve = .continuous
            snapshotClip.clipsToBounds = true
            snapshotClip.isUserInteractionEnabled = false
            front.addSubview(snapshotClip)
            contentWash.isUserInteractionEnabled = false
            contentWash.backgroundColor = .white
            front.addSubview(contentWash)
            view.addSubview(front)
            installSnapshot()
        }
        refresh()
    }

    private func updateFonts() {
        heading.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: InkBotFont.system(ofSize: pinned ? 20 : 24, weight: .bold))
        search.font = InkBotFont.preferred(.body)
        list.rowHeight = max(44, InkBotFont.preferred(.body).lineHeight + InkBotSpace.s16)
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
        panel.frame = CGRect(x: (progress - 1) * w, y: 0, width: w, height: height)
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
        // White over dark raises the card's luminance. Fading a snapshot over
        // the same dark page colour used to erase the boundary entirely.
        contentWash.alpha = (traitCollection.userInterfaceStyle == .dark ? 0.10 : 0.48) * progress
        edgeShadow.layer.shadowOpacity = Float(progress * 0.28)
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
        let bottom = max(0, panel.bounds.height - footer.frame.minY) + 40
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
        heading.text = pinned ? "InkBot" : (bot?.name ?? "InkBot")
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
        var sections = [Section(id: "tabs", title: String(localized: "Navigation Tabs"), entries: primary)]
        var seen = Set(["settings", "discord-invite", "search", "searchAll", "tools"])
        let toolGroups = tabs.pages?.moreSections() ?? []
        var tools: [Entry] = []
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
                if SettingsDirectory.isSetupPage(id) || (TabChoice.pageIDs.contains(id) && tabs.placedTab(tagged: TabChoice.page(id).tag) != nil) { continue }
                // Keep the full registry searchable, including tools added by plugins.
                if !isFiltering && ![QuickTileStore.rowID, "files", "jobs", "artifacts"].contains(id) { continue }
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
        sections.append(Section(id: "workspace", title: isFiltering ? String(localized: "Tools") : String(localized: "Common Tools"), entries: tools))
        groups = sections.filter { !$0.entries.isEmpty }
        list.reloadData()
    }
    private static func remoteActions(for bot: Bot, in tabs: MainTabController) -> [BotMenuNode] {
        guard tabs.services.account?.isOpenClaw != true else { return [] }
        return [BotMenuHooks.Slot.screen, .watchBrowser].compactMap { BotMenuHooks.item($0, bot, tabs) }.filter { !$0.disabled }
    }

    private static func showRemoteActions(in tabs: MainTabController) {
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
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        let group = groups[section]
        return folded.contains(group.id) && !isFiltering ? 0 : group.entries.count
    }
    /// Vertical insets of a group heading. The first group sits under the bot name, so its title is
    /// pushed down to clear the heading and pulled closer to its first row; the rest keep the section gap.
    private func groupHeaderInsets(_ section: Int) -> (top: CGFloat, bottom: CGFloat) {
        section == 0
            ? (InkBotSpace.s32 + InkBotSpace.s1, InkBotSpace.s8)
            : (InkBotSpacing.sectionGap, InkBotSpacing.fieldGap)
    }
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let inset = groupHeaderInsets(section)
        return max(44, ceil(InkBotFont.preferred(.subheadline).lineHeight) + inset.top + inset.bottom)
    }
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let group = groups[section]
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
            line.backgroundColor = InkBotPalette.separator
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
        content.imageProperties.tintColor = InkBotPalette.label
        content.prefersSideBySideTextAndSecondaryText = true
        content.imageToTextPadding = InkBotSpacing.itemGap
        content.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: InkBotFont.system(ofSize: 17, weight: item.selected ? .semibold : (item.icon == nil ? .regular : .medium)))
        content.secondaryTextProperties.font = InkBotFont.preferred(.footnote)
        content.secondaryTextProperties.color = InkBotPalette.label2
        content.secondaryTextProperties.numberOfLines = 1
        content.textProperties.color = InkBotPalette.label
        content.textProperties.numberOfLines = 1
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        cell.preservesSuperviewLayoutMargins = false
        cell.directionalLayoutMargins = .zero
        cell.contentConfiguration = content
        var bg = UIBackgroundConfiguration.clear()
        bg.backgroundColor = item.selected ? InkBotPalette.label.withAlphaComponent(InkBotAlpha.selected) : .clear
        bg.cornerRadius = list.rowHeight / 2
        cell.backgroundConfiguration = bg
        cell.accessibilityIdentifier = "inkbot.drawer." + item.id
        cell.accessibilityTraits = item.selected ? [.selected, .button] : .button
        cell.isUserInteractionEnabled = item.enabled
        cell.alpha = item.enabled ? 1 : 0.45
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: false)
        let section = groups[path.section]
        choose(returnToTools: section.id == "workspace", section.entries[path.row].run)
    }
}

/// Full search remains reachable from the drawer, including settings, commands and other agents.
/// Results route through the original search implementation and the active gateway's registry.
private final class InkBotGlobalSearch: UIViewController {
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
        engine = MoreSearchUI(host: self, menu: nil) { [weak tabs] in tabs?.pages?.moreSections() ?? [] }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let initial {
            self.initial = nil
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
