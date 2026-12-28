import UIKit

/// This table remains available to the account-bound source and its delegate. Header movement
/// follows the actual viewport, including programmatic scrolling, without polling or taking over the delegate.
private final class AgentSpaceTable: UITableView {
    var moved: (() -> Void)?
    private var lastY: CGFloat?

    override func layoutSubviews() {
        super.layoutSubviews()
        // UIKit can update the underlying scroll layer without calling a subclass' bounds setter.
        if lastY != contentOffset.y {
            lastY = contentOffset.y
            moved?()
        }
    }
}

enum InkSpaceTab {
    case activity, chats, files, profile

    static var available: [Self] {
        #if targetEnvironment(macCatalyst)
        [.activity, .chats, .files, .profile]
        #else
        [.chats, .files, .profile]
        #endif
    }

    var title: String {
        switch self {
        case .activity: String(localized: "inkbot.space.activity", defaultValue: "Activity")
        case .chats: String(localized: "inkbot.space.chats", defaultValue: "Chats")
        case .files: String(localized: "inkbot.space.files", defaultValue: "Files")
        case .profile:
            #if targetEnvironment(macCatalyst)
            String(localized: "inkbot.space.profile", defaultValue: "Profile")
            #else
            String(localized: "inkbot.space.capabilities", defaultValue: "Capabilities")
            #endif
        }
    }
}

/// A single surface for the current agent, presented above the conversation that owns the draft.
@MainActor final class InkAgentSpaceController: UIViewController {
    static var surface: UIColor {
        #if targetEnvironment(macCatalyst)
        InkBotPalette.workspaceBase
        #else
        InkBotPalette.page
        #endif
    }
    var owner: AnyObject?
    var onTab: ((InkSpaceTab) -> Void)?
    var onPhoto: (() -> Void)?
    var onName: (() -> Void)?
    var menuItems: (() -> [UIMenuElement])?
    var onModel: (() -> Void)?
    var onActivity: (() -> Void)?
    var onClose: (() -> Void)?
    var onAppear: (() -> Void)?
    private var selectedIndex = 0
    var selectedTab: InkSpaceTab { InkSpaceTab.available[selectedIndex] }

    private let list = AgentSpaceTable(frame: .zero, style: .grouped)
    var tableView: UITableView { list }
    private let banner = UIView()
    private let rule = UIView()
    private let closeButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let photoButton = UIButton(type: .custom)
    private let face = HeadView(side: 104)
    #if targetEnvironment(macCatalyst)
    private let expandedSide: CGFloat = 72
    private let arc: CGFloat = 10
    #else
    private let expandedSide: CGFloat = 104
    private let arc: CGFloat = 17
    #endif
    private let nameButton = UIButton(type: .custom)
    private let namePlate = InkBotIdentityButton.makePlate()
    private let nameLabel = UILabel()
    private let activityButton = UIButton(type: .custom)
    private let modelButton = UIButton(type: .system)
    private let dotPlate = UIView()
    private let wave = WorkingDotsLayerView(dot: 5, gap: 3, ink: InkBotPalette.tint)
    private let titles = InkSpaceTab.available.map(\.title)
    private lazy var tabs = InkBotSegmentedControl(items: titles)
    private let tabMenu = UIButton(type: .system)
    private var adjustingList = false
    private var dismissing = false
    private(set) var switchingChat = false

    func leaveSpace(animated: Bool, completion: (() -> Void)? = nil) {
        #if targetEnvironment(macCatalyst)
        if let inspector = navigationController?.parent as? MacInspector {
            inspector.closeAgentPage()
            completion?()
            return
        }
        #endif
        dismiss(animated: animated, completion: completion)
    }

    /// Stage a different chat while this full-screen navigation still covers
    /// the old one. Zooming back to the old avatar would expose the wrong chat.
    func revealChat(_ prepare: () -> Bool) {
        guard let nav = navigationController, nav.topViewController === self,
              (nav.presentingViewController != nil || nav.parent != nil), nav.presentedViewController == nil,
              !nav.isBeingDismissed, !dismissing, !switchingChat else { return }
        switchingChat = true
        view.endEditing(true)
        guard prepare() else { switchingChat = false; return }
        #if targetEnvironment(macCatalyst)
        if nav.parent is MacInspector { leaveSpace(animated: false); return }
        #endif
        nav.preferredTransition = nil
        nav.modalTransitionStyle = .crossDissolve
        nav.dismiss(animated: !InkBotMotion.reduced)
    }
    private var expandedHeight: CGFloat = 0
    private var compactHeight: CGFloat = 0
    private var tabHeight: CGFloat = 44
    private var nameHeight: CGFloat = 44
    private var nameWidth: CGFloat = 0
    private var lastVisible: CGFloat?

    func show(from screen: UIViewController, source: UIView? = nil) {
        guard screen.presentedViewController == nil, presentingViewController == nil, parent == nil else { return }
        #if targetEnvironment(macCatalyst)
        if let chat = screen as? ChatViewController, let inspector = MacInspector.agentHost(for: chat) {
            inspector.installAgentPage(self, source: chat)
            return
        }
        #endif
        let nav = UINavigationController(rootViewController: self)
        NavigationFeedback.install(on: nav)
        nav.setNavigationBarHidden(true, animated: false)
        let chat = screen as? ChatViewController
        chat?.stowKeys()
        #if targetEnvironment(macCatalyst)
        nav.modalPresentationStyle = .formSheet
        if let window = screen.viewIfLoaded?.window {
            nav.preferredContentSize = CGSize(width: min(700, max(320, window.bounds.width - 64)),
                                               height: min(740, SheetStyle.macTallHeight(window)))
        }
        SheetStyle.prepareMacDismissal(nav)
        #else
        nav.modalPresentationStyle = .fullScreen
        if !InkBotMotion.reduced, (source ?? chat?.inkSpaceSourceView)?.window != nil {
            let options = UIViewController.Transition.ZoomOptions()
            options.alignmentRectProvider = { [weak self] context in
                guard let self, self.isViewLoaded, self.compactHeight > 0 else { return nil }
                return self.face.convert(self.face.bounds, to: context.zoomedViewController.view)
            }
            options.interactiveDismissShouldBegin = { [weak self] context in
                guard let self, !self.switchingChat, self.navigationController?.topViewController === self else { return false }
                if abs(context.velocity.dy) > abs(context.velocity.dx) {
                    return context.velocity.dy > 0 && self.list.contentOffset.y <= -self.list.adjustedContentInset.top + 1
                }
                return context.willBegin
            }
            nav.preferredTransition = .zoom(options: options) { [weak chat, weak source] _ in
                source ?? chat?.inkSpaceAvatarSource ?? chat?.inkSpaceSourceView
            }
        } else {
            nav.modalTransitionStyle = .crossDissolve
        }
        #endif
        screen.present(nav, animated: !InkBotMotion.reduced)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        dismissing = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppear?()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        dismissing = isBeingDismissed || navigationController?.isBeingDismissed == true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if dismissing {
            dismissing = false
            onClose?()
        }
    }

    #if targetEnvironment(macCatalyst)
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeSpace))]
    }

    @objc private func closeSpace() {
        guard presentedViewController == nil, navigationController?.topViewController === self,
              !switchingChat, !dismissing else { return }
        if list.tableHeaderView?.isFirstResponder == true { list.endEditing(true); return }
        leaveSpace(animated: !InkBotMotion.reduced)
    }
    #endif

    override func accessibilityPerformEscape() -> Bool {
        leaveSpace(animated: true)
        return true
    }

    func update(name: String, raw: JSONValue?, profile: String, accountId: String?, activity: String?) {
        face.configure(raw: raw, profile: profile, accountId: accountId, working: activity?.isEmpty == false)
        updateLabels(name, activity: activity)
    }

    func update(name: String, head: Head, activity: String?) {
        face.configure(head: head, working: activity?.isEmpty == false)
        updateLabels(name, activity: activity)
    }

    private func updateLabels(_ name: String, activity: String?) {
        let next = activity?.trimmingCharacters(in: .whitespacesAndNewlines)
        nameLabel.text = name
        nameButton.accessibilityLabel = name
        nameButton.largeContentTitle = name
        photoButton.accessibilityValue = name
        activityButton.accessibilityLabel = next
        activityButton.isHidden = next?.isEmpty != false
        // Detach the animated dots completely when idle, including while editing the profile.
        if activityButton.isHidden { wave.removeFromSuperview() }
        else if wave.superview == nil { dotPlate.addSubview(wave) }
        viewIfLoaded?.setNeedsLayout()
    }

    var collapsedModelTitle: String? {
        guard !modelButton.isHidden, modelButton.accessibilityElementsHidden else { return nil }
        return modelButton.accessibilityLabel
    }

    func setModel(_ name: String?, inChat: Bool) {
        defer { viewIfLoaded?.setNeedsLayout() }
        modelButton.isHidden = name == nil
        guard let name else { return }
        let scope = inChat ? String(localized: "inkbot.space.sessionModel", defaultValue: "Chat model") : String(localized: "Default Model")
        let title = scope + "  " + name + " "
        modelButton.accessibilityLabel = title
        modelButton.setTitle(title, for: .normal)
    }

    func selectTab(_ tab: InkSpaceTab) {
        guard let index = InkSpaceTab.available.firstIndex(of: tab) else { return }
        selectTab(index)
    }

    private func selectTab(_ index: Int) {
        guard titles.indices.contains(index), selectedIndex != index else { return }
        selectedIndex = index
        tabs.selectedSegmentIndex = index
        configureTabMenu()
        list.endEditing(true)
        onTab?(selectedTab)
        if list.window != nil && !InkBotMotion.reduced {
            list.alpha = 0.65
            UIView.animate(withDuration: InkBotMotion.quick, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.list.alpha = 1
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "inkbot.space"
        view.backgroundColor = Self.surface
        list.accessibilityIdentifier = "inkbot.space.list"
        list.backgroundColor = Self.surface
        list.contentInsetAdjustmentBehavior = .never
        list.automaticallyAdjustsScrollIndicatorInsets = false
        list.keyboardDismissMode = .onDrag
        list.sectionFooterHeight = .leastNormalMagnitude
        list.sectionHeaderTopPadding = 0
        list.moved = { [weak self] in self?.layoutBanner() }
        view.addSubview(list)

        banner.backgroundColor = Self.surface
        view.addSubview(banner)
        rule.backgroundColor = InkBotPalette.separator
        banner.addSubview(rule)
        for button in [closeButton, moreButton, nameButton, photoButton, modelButton, activityButton, tabMenu] {
            banner.addSubview(button)
            button.isAccessibilityElement = true
            button.tintColor = InkBotPalette.label
        }
        #if targetEnvironment(macCatalyst)
        for button in [closeButton, moreButton, photoButton, nameButton, activityButton, tabMenu] {
            button.isPointerInteractionEnabled = true
        }
        #endif
        closeButton.accessibilityIdentifier = "inkbot.space.close"
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.addAction(UIAction { [weak self] _ in self?.leaveSpace(animated: true) }, for: .primaryActionTriggered)
        moreButton.accessibilityIdentifier = "inkbot.space.more"
        moreButton.accessibilityLabel = String(localized: "More")
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.menuItems?() ?? [])
            }
        ])
        modelButton.accessibilityIdentifier = "inkbot.space.model"
        modelButton.isHidden = true
        modelButton.tintColor = InkBotPalette.label2
        modelButton.setTitleColor(InkBotPalette.label2, for: .normal)
        modelButton.setImage(UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)), for: .normal)
        modelButton.semanticContentAttribute = .forceRightToLeft
        modelButton.titleLabel?.lineBreakMode = .byTruncatingMiddle
        modelButton.addAction(UIAction { [weak self] _ in self?.onModel?() }, for: .primaryActionTriggered)

        photoButton.accessibilityIdentifier = "inkbot.space.photo"
        photoButton.accessibilityLabel = String(localized: "Edit Head")
        photoButton.addAction(UIAction { [weak self] _ in self?.onPhoto?() }, for: .primaryActionTriggered)
        face.isUserInteractionEnabled = false
        face.accessibilityElementsHidden = true
        photoButton.addSubview(face)
        nameButton.accessibilityIdentifier = "inkbot.space.name"
        nameButton.accessibilityHint = String(localized: "Rename")
        nameButton.showsLargeContentViewer = true
        nameButton.addInteraction(UILargeContentViewerInteraction())
        nameButton.addAction(UIAction { [weak self] _ in self?.onName?() }, for: .primaryActionTriggered)
        nameLabel.textColor = InkBotPalette.label
        nameLabel.textAlignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.isAccessibilityElement = false
        namePlate.isUserInteractionEnabled = false
        namePlate.accessibilityElementsHidden = true
        nameButton.addSubview(namePlate)
        namePlate.contentView.addSubview(nameLabel)
        activityButton.accessibilityIdentifier = "inkbot.space.activity"
        activityButton.addAction(UIAction { [weak self] _ in self?.onActivity?() }, for: .primaryActionTriggered)
        dotPlate.isUserInteractionEnabled = false
        dotPlate.backgroundColor = Self.surface
        dotPlate.layer.cornerRadius = 12
        activityButton.addSubview(dotPlate)
        activityButton.isHidden = activityButton.accessibilityLabel?.isEmpty != false

        tabs.accessibilityIdentifier = "inkbot.space.tabs"
        tabs.selectedSegmentIndex = selectedIndex
        tabs.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.play(.selection)
            self.selectTab(self.tabs.selectedSegmentIndex)
        }, for: .valueChanged)
        banner.addSubview(tabs)
        tabMenu.accessibilityIdentifier = "inkbot.space.tabs.menu"
        tabMenu.showsMenuAsPrimaryAction = true
        refreshStyle()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitDisplayScale.self,
                                 UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (page: InkAgentSpaceController, _) in
            page.refreshStyle()
        }
    }

    private func refreshStyle() {
        let category = traitCollection.preferredContentSizeCategory
        nameLabel.font = InkBotFont.scaled(18, weight: .semibold, like: .headline, cap: 26, category: category)
        modelButton.titleLabel?.font = InkBotFont.scaled(14, like: .subheadline, cap: 22, category: category)
        for (button, symbol) in [(closeButton, "xmark"), (moreButton, "ellipsis")] {
            var config = UIButton.Configuration.inkBot(.icon, glass: true)
            config.contentInsets = .zero
            config.cornerStyle = .capsule
            let custom = button === moreButton ? InkGlyph.image(symbol, size: InkGlyph.barSize) : nil
            config.image = custom ?? UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
            config.baseForegroundColor = InkBotPalette.label
            button.configuration = config
        }
        #if targetEnvironment(macCatalyst)
        var close = UIButton.Configuration.plain()
        close.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular))
        close.baseForegroundColor = InkBotPalette.label
        closeButton.configuration = close
        closeButton.toolTip = closeButton.accessibilityLabel
        #endif
        InkBotSegmentStyle.apply(tabs, desktop: Theme.isDesktop)
        if !Theme.isDesktop {
            tabs.backgroundColor = InkBotPalette.searchFill
            for state in [UIControl.State.normal, .selected] {
                tabs.setTitleTextAttributes([
                    .foregroundColor: state == .selected ? InkBotPalette.label : InkBotPalette.label2,
                    .font: InkBotFont.scaled(15, weight: state == .selected ? .semibold : .medium, like: .subheadline, cap: 18, category: category)
                ], for: state)
            }
        }
        configureTabMenu()
        view.setNeedsLayout()
    }

    private func configureTabMenu() {
        var config = UIButton.Configuration.inkBot(.secondary, glass: true)
        config.title = titles[selectedIndex]
        config.image = UIImage(systemName: "chevron.up.chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 8
        config.titleLineBreakMode = .byTruncatingTail
        tabMenu.configuration = config
        tabMenu.menu = UIMenu(options: .singleSelection, children: titles.enumerated().map { index, title in
            UIAction(title: title, state: index == selectedIndex ? .on : .off) { [weak self] _ in self?.selectTab(index) }
        })
    }

    // A Catalyst form sheet can receive its first size before the safe-area guide has a frame.
    // Use the current bounds and insets for both the list and the collapsing header.
    private var availableArea: CGRect { view.bounds.inset(by: view.safeAreaInsets) }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = availableArea
        guard area.width > 0, area.height > 0, !adjustingList else { return }
        adjustingList = true
        let tabWidth = max(0, area.width - 2 * InkBotSpacing.inset(area.width))
        let labelWidth = titles.reduce(CGFloat(0)) { $0 + ceil(($1 as NSString).size(withAttributes: [.font: tabs.drawnFont]).width) + 24 }
        tabs.isHidden = traitCollection.preferredContentSizeCategory.isAccessibilityCategory || labelWidth > tabWidth
        tabMenu.isHidden = !tabs.isHidden
        tabHeight = max(44, ceil(tabs.drawnFont.lineHeight) + 20)
        nameHeight = max(44, ceil(nameLabel.font.lineHeight) + 8)
        nameWidth = ceil(nameLabel.intrinsicContentSize.width)
        compactHeight = area.minY + 76 + tabHeight
        // Landscape keeps the navigation row accessible and leaves the list enough space to read.
        let short = area.height < 440
        let extra: CGFloat = modelButton.isHidden ? 0 : 44
        expandedHeight = short ? compactHeight : area.minY + expandedSide + 28 + nameHeight + extra + tabHeight
        let top = expandedHeight - compactHeight
        let keyboardY = view.keyboardLayoutGuide.layoutFrame.minY
        let maxY = keyboardY > compactHeight ? min(view.bounds.height, keyboardY) : view.bounds.height
        let listHeight = max(0, maxY - compactHeight)
        let previousTop = list.contentInset.top
        let previousY = list.contentOffset.y
        let frame = CGRect(x: area.minX, y: compactHeight, width: area.width, height: listHeight)
        if list.frame != frame { list.frame = frame }
        let bottom = max(0, maxY - area.maxY)
        if previousTop != top || list.contentInset.bottom != bottom {
            list.contentInset = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
            // Keep a collapsed list on its current row if live work appears or disappears.
            if previousY < 0 || previousTop == 0 {
                let fraction = previousTop > 0 ? min(1, -previousY / previousTop) : 1
                list.contentOffset.y = -top * fraction
            }
        }
        adjustingList = false
        lastVisible = nil
        layoutBanner()
    }

    private func layoutBanner() {
        guard !adjustingList, compactHeight > 0, isViewLoaded else { return }
        let area = availableArea
        let range = expandedHeight - compactHeight
        let visible = min(range, max(0, -list.contentOffset.y))
        guard visible != lastVisible else { return }
        lastVisible = visible
        let fraction = range > 0 ? 1 - visible / range : 1
        let height = compactHeight + visible
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let middle = area.midX
        let inset = InkBotSpacing.inset(area.width)
        let rowY = area.minY + 6
        let edge = area.minX + inset
        banner.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: height)
        #if targetEnvironment(macCatalyst)
        closeButton.frame = CGRect(x: area.maxX - 48, y: area.minY + 12, width: 36, height: 36)
        moreButton.frame = CGRect(x: area.minX + 8, y: rowY, width: 44, height: 44)
        #else
        let farEdge = area.maxX - inset - 44
        closeButton.frame = CGRect(x: rtl ? farEdge : edge, y: rowY, width: 44, height: 44)
        moreButton.frame = CGRect(x: rtl ? edge : farEdge, y: rowY, width: 44, height: 44)
        #endif
        tabs.frame = CGRect(x: edge, y: height - tabHeight - 10, width: area.width - 2 * inset, height: tabHeight)
        tabMenu.frame = tabs.frame
        let line = 1 / max(1, traitCollection.displayScale)
        rule.frame = CGRect(x: 0, y: height - line, width: view.bounds.width, height: line)
        rule.alpha = max(0, 1 - visible / 12)
        if list.verticalScrollIndicatorInsets.top != visible { list.verticalScrollIndicatorInsets.top = visible }

        // Drive one avatar from the scroll position. Keep its raster at full resolution, so
        // collapsing the header never creates a new face image for each intermediate size.
        let p = fraction
        let textScale = 1 - p / 6
        let maxWidth = InkTitleFit.maxWidth(in: area.width, available: area.width - 2 * (inset + 52))
        // The centered name starts with 14 pt on each side. At rest in the
        // navigation row, the inset, avatar, gap and trailing space total 46.
        let padding = 28 + 18 * p
        let plateWidth = min(maxWidth, max(44, ceil(nameWidth * textScale) + padding))
        let plateY = (area.minY + expandedSide + 8) * (1 - p) + rowY * p
        nameButton.frame = CGRect(x: middle - plateWidth / 2, y: plateY, width: plateWidth, height: nameHeight)
        let plateHeight = max(36 - 2 * p, ceil(nameLabel.font.lineHeight * textScale) + 4)
        namePlate.frame = CGRect(x: 0, y: (nameHeight - plateHeight) / 2, width: plateWidth, height: plateHeight)
        let textRoom = max(0, plateWidth - padding)
        nameLabel.bounds.size = CGSize(width: ceil(textRoom / textScale), height: ceil(plateHeight / textScale))
        nameLabel.center = CGPoint(x: plateWidth / 2 + (rtl ? -1 : 1) * 12 * p, y: plateHeight / 2)
        nameLabel.transform = CGAffineTransform(scaleX: textScale, y: textScale)

        let shrink = 1 - (1 - p) * (1 - p)
        let side = expandedSide - (expandedSide - 24) * shrink
        let displacement = (plateWidth / 2 - 17) * shrink
        let centerY = area.minY + 28 + (expandedSide - 48) / 2 * (1 - p) - arc * sin(p * .pi)
        let hit = max(44, side)
        // Once the face rests inside the plate, it is a single control.
        photoButton.isUserInteractionEnabled = p < 0.89
        photoButton.isAccessibilityElement = p < 0.89
        photoButton.bounds.size = CGSize(width: hit, height: hit)
        photoButton.center = CGPoint(x: middle + (rtl ? displacement : -displacement), y: centerY)
        face.center = CGPoint(x: hit / 2, y: hit / 2)
        face.transform = CGAffineTransform(scaleX: side / 104, y: side / 104)

        let w = max(44, min(area.width - 2 * inset, modelButton.intrinsicContentSize.width + 20))
        modelButton.frame = CGRect(x: middle - w / 2, y: nameButton.frame.maxY, width: w, height: 44)
        modelButton.alpha = max(0, 1 - 3 * p)
        modelButton.accessibilityElementsHidden = p > 0.25
        activityButton.bounds.size = CGSize(width: 44, height: 44)
        activityButton.center = CGPoint(x: photoButton.center.x + (rtl ? -1 : 1) * side * 0.31,
                                        y: photoButton.center.y + side * 0.31)
        activityButton.alpha = modelButton.alpha
        activityButton.accessibilityElementsHidden = p > 0.25
        dotPlate.frame = CGRect(x: 4, y: 11, width: 36, height: 22)
        wave.frame = CGRect(x: 7, y: 1, width: 22, height: 20)
    }
}
